//! The early errors TypeScript's own rules add, on top of the ECMAScript early errors
//! `checker.zig` reports: the checks on an object literal's names, the overload rules the
//! declarations of one container answer together, and the names a module's export table
//! cannot give to two declarations. A TypeScript source carries them; a JavaScript one
//! only when its caller asks for them, as tsc extends its own check to JavaScript that way.
//!
//! A container is the node whose children share one scope: a statement list, a class body,
//! or a switch, whose clauses hold the declarations of one scope. Its declarations are
//! grouped by name, the way tsc groups a symbol's declarations, and the groups answer the
//! TypeScript-only rules together.

const std = @import("std");
const ast = @import("../ast.zig");
const traverser = @import("../traverser/root.zig");
const binder = @import("binder.zig");
const scope = @import("scope.zig");
const spec = @import("spec");

const Allocator = std.mem.Allocator;
const Ctx = traverser.semantic.Ctx;
const NodeIndex = ast.NodeIndex;
const Symbol = binder.Symbol;

const Error = Allocator.Error;

/// The TypeScript diagnostic codes of these rules, as tsc 7.1.0-beta reports them.
/// The code belongs to the rule, not to the message, so each rule names its own.
const code = struct {
    const duplicate_property: u16 = 1117;
    const duplicate_accessor: u16 = 1118;
    const property_and_accessor: u16 = 1119;
    const duplicate_identifier: u16 = 2300;
    const redeclared_export: u16 = 2323;
    const implementation_name: u16 = 2389;
    const implementation_missing: u16 = 2391;
    const namespace_before_merge: u16 = 2434;
    const block_scoped_redeclaration: u16 = 2451;
    const static_block_variable: u16 = 2481;
    const export_conflict: u16 = 2484;
    const enum_merge: u16 = 2567;
};

/// The name a member contributes, as tsc's effective name: a number names its value, so
/// `1e3` and `1000` are one name, and a private name shares with no property name. A
/// computed name is named by the value of its expression, which this pass does not
/// resolve, so it names nothing.
const Name = union(enum) {
    text: []const u8,
    number: f64,
    private_name: []const u8,
};

const NameContext = struct {
    pub fn hash(_: NameContext, name: Name) u64 {
        var hasher = std.hash.Wyhash.init(0);
        switch (name) {
            .text => |text| {
                hasher.update("text");
                hasher.update(text);
            },
            .number => |number| {
                hasher.update("number");
                hasher.update(std.mem.asBytes(&number));
            },
            .private_name => |text| {
                hasher.update("private");
                hasher.update(text);
            },
        }
        return hasher.final();
    }

    pub fn eql(_: NameContext, a: Name, b: Name) bool {
        return switch (a) {
            .text => |a_text| switch (b) {
                .text => |b_text| std.mem.eql(u8, a_text, b_text),
                else => false,
            },
            .number => |a_number| switch (b) {
                .number => |b_number| a_number == b_number,
                else => false,
            },
            .private_name => |a_text| switch (b) {
                .private_name => |b_text| std.mem.eql(u8, a_text, b_text),
                else => false,
            },
        };
    }
};

/// The name a key contributes, which a class method shares with an object property.
fn nameOfKey(tree: *const ast.Tree, key: NodeIndex) ?Name {
    return switch (tree.data(key)) {
        .identifier_name => |id| .{ .text = tree.string(id.name) },
        .string_literal => |literal| {
            const text = tree.string(literal.value);
            if (canonicalNumber(text)) |number| return .{ .number = number };
            return .{ .text = text };
        },
        .numeric_literal => |literal| {
            const number = numericValue(tree, literal) orelse return null;
            return .{ .number = number };
        },
        .private_identifier => |id| .{ .private_name = tree.string(id.name) },
        else => return null,
    };
}

/// The name a property contributes: a computed key names nothing here.
fn propertyName(tree: *const ast.Tree, prop: ast.ObjectProperty) ?Name {
    if (prop.computed) return null;
    return nameOfKey(tree, prop.key);
}

/// A string key joins the number it spells only when that spelling is canonical,
/// so `"1"` is the name `1` while `"1e3"` is not the name `1000`.
fn canonicalNumber(text: []const u8) ?f64 {
    // the one number JavaScript spells without a digit
    if (std.mem.eql(u8, text, "Infinity")) return std.math.inf(f64);
    if (!spec.number.isCanonicalString(text)) return null;
    return std.fmt.parseFloat(f64, text) catch null;
}

/// A number key names its value, but a literal the lexer reported as malformed has
/// no value to compare.
fn numericValue(tree: *const ast.Tree, literal: ast.NumericLiteral) ?f64 {
    const raw = tree.string(literal.raw);
    if (literal.kind == .decimal) return std.fmt.parseFloat(f64, raw) catch null;
    const base: u8 = switch (literal.kind) {
        .hex => 16,
        .octal => 8,
        .binary => 2,
        else => unreachable,
    };
    const legacy_octal = literal.kind == .octal and raw[1] != 'o' and raw[1] != 'O';
    var index: usize = if (legacy_octal) 1 else 2;
    var digits: usize = 0;
    while (index < raw.len) : (index += 1) {
        if (raw[index] == '_') continue;
        _ = std.fmt.charToDigit(raw[index], base) catch return null;
        digits += 1;
    }
    if (digits == 0) return null;
    return literal.value(tree);
}

/// tsc's `checkGrammarObjectLiteralExpression`, and the duplicate identifiers its
/// binder reports for the same names.
pub fn checkDuplicateProperties(
    tree: *ast.Tree,
    allocator: Allocator,
    obj: ast.ObjectExpression,
) Error!void {
    const properties = tree.extra(obj.properties);
    if (properties.len < 2) return;
    var groups: std.HashMapUnmanaged(Name, Group, NameContext, std.hash_map.default_max_load_percentage) = .empty;
    defer groups.deinit(allocator);
    var pending: std.ArrayList(Pending) = .empty;
    defer pending.deinit(allocator);
    // one conflict can name a member an earlier conflict already named
    var named: std.AutoHashMapUnmanaged(NodeIndex, void) = .empty;
    defer named.deinit(allocator);
    // tsc stops the grammar check of the whole literal at its first accessor or
    // property-and-accessor conflict
    var stopped = false;
    for (properties, 0..) |node, index| {
        const data = tree.data(node);
        if (data != .object_property) continue;
        const prop = data.object_property;
        const name = propertyName(tree, prop) orelse continue;
        const kind = kindOf(prop);

        const entry = try groups.getOrPut(allocator, name);
        if (!entry.found_existing) entry.value_ptr.* = .{ .start = index };
        const group = entry.value_ptr;
        const bit = bitOf(kind);
        if (conflicts(group.bound, kind)) {
            // tsc names every declaration of the symbol it keeps for the name, then
            // this member. Walking the same name back to where it first appears
            // reaches the same set, once the ones already named stay out
            for (properties[group.start..index]) |earlier| {
                const earlier_data = tree.data(earlier);
                if (earlier_data != .object_property) continue;
                const earlier_prop = earlier_data.object_property;
                const earlier_name = propertyName(tree, earlier_prop) orelse continue;
                if (!NameContext.eql(.{}, earlier_name, name)) continue;
                try queueDuplicate(tree, allocator, &pending, &named, earlier_prop.key);
            }
            try queueDuplicate(tree, allocator, &pending, &named, prop.key);
            // an accessor that meets the other kind holds both, so the next accessor
            // conflicts too
            if ((group.bound & accessors) != 0 and (bit & accessors) != (group.bound & accessors)) {
                group.bound |= accessors;
            }
        } else {
            group.bound |= bit;
        }

        if (stopped) continue;
        if (group.seen == 0) {
            group.seen = bit;
        } else if (group.seen == bitOf(.method) and kind == .method) {
            // the duplicate identifier above already reports this name
        } else if (group.seen == bitOf(.property) and kind == .property) {
            try pending.append(allocator, .{
                .key = prop.key,
                .message = "An object literal cannot have multiple properties with the same name.",
                .code = code.duplicate_property,
                .grammar = true,
            });
        } else if (group.seen & accessors != 0 and bit & accessors != 0) {
            if (group.seen != accessors and group.seen != bit) {
                group.seen |= bit;
            } else {
                try pending.append(allocator, .{
                    .key = prop.key,
                    .message = "An object literal cannot have multiple get/set accessors with the same name.",
                    .code = code.duplicate_accessor,
                    .grammar = true,
                });
                stopped = true;
            }
        } else {
            try pending.append(allocator, .{
                .key = prop.key,
                .message = "An object literal cannot have property and accessor with the same name.",
                .code = code.property_and_accessor,
                .grammar = true,
            });
            stopped = true;
        }
    }

    std.mem.sort(Pending, pending.items, PendingOrder{ .tree = tree }, PendingOrder.lessThan);
    for (pending.items) |item| try report(tree, item.key, item.message, item.code);
}

/// Queues the duplicate identifier tsc reports at a member's name, once per name
/// however many conflicts reach it.
fn queueDuplicate(
    tree: *const ast.Tree,
    allocator: Allocator,
    pending: *std.ArrayList(Pending),
    named: *std.AutoHashMapUnmanaged(NodeIndex, void),
    key: NodeIndex,
) Error!void {
    const entry = try named.getOrPut(allocator, key);
    if (entry.found_existing) return;
    try pending.append(allocator, .{
        .key = key,
        .message = try duplicateIdentifier(tree, allocator, key),
        .code = code.duplicate_identifier,
        .grammar = false,
    });
}

const PendingOrder = struct {
    tree: *const ast.Tree,

    fn lessThan(self: PendingOrder, a: Pending, b: Pending) bool {
        const a_start = self.tree.span(a.key).start;
        const b_start = self.tree.span(b.key).start;
        if (a_start != b_start) return a_start < b_start;
        return a.grammar and !b.grammar;
    }
};

const Pending = struct {
    key: NodeIndex,
    message: []const u8,
    code: u16,
    /// A grammar message comes before a duplicate identifier at the same name,
    /// the order tsc sorts them in by code.
    grammar: bool,
};

/// The member kinds tsc tells apart while grouping the names of an object literal.
const Kind = enum { property, method, get, set };

fn bitOf(kind: Kind) u8 {
    return @as(u8, 1) << @backingInt(kind);
}

const accessors: u8 = bitOf(.get) | bitOf(.set);

const Group = struct {
    /// The flags of the symbol tsc keeps in the table for the name: a property and
    /// an accessor merge into it, the same accessor twice does not, and a method
    /// conflicts with all of them. A conflicting declaration gets a symbol of its
    /// own, which never takes the first one's place.
    bound: u8 = 0,
    /// The kind tsc's grammar check has seen under the name.
    seen: u8 = 0,
    /// Where in the property list the name first appears.
    start: usize = 0,
};

fn kindOf(prop: ast.ObjectProperty) Kind {
    return switch (prop.kind) {
        .init => if (prop.method) .method else .property,
        .get => .get,
        .set => .set,
    };
}

/// Whether the kinds bound under the name conflict, as tsc's symbol flags decide.
fn conflicts(bound: u8, kind: Kind) bool {
    return switch (kind) {
        .method => bound != 0,
        .property => bound & bitOf(.method) != 0,
        .get, .set => bound & (bitOf(.method) | bitOf(kind)) != 0,
    };
}

/// tsc names the member by the text of its name, quotes included.
fn duplicateIdentifier(
    tree: *const ast.Tree,
    allocator: Allocator,
    key: NodeIndex,
) Error![]const u8 {
    const span = tree.span(key);
    return allocator.print("Duplicate identifier '{s}'", .{tree.source[span.start..span.end]});
}

/// A function declaration or method tsc counts as one declaration of an overload set.
const Overload = struct {
    /// The name node a report points at: a function's `id` or a method's `key`.
    key: NodeIndex,
    /// The name tsc groups the declarations of a container by, or `null` when a
    /// computed key names nothing here.
    name: ?Name,
    has_body: bool,
    /// A `declare` declaration, or one in an ambient context, which tsc expects no
    /// implementation for unless a later declaration displaces it.
    ambient: bool,
    abstract: bool = false,
    optional: bool = false,
};

/// Where one declaration stands in the container, kept per name as tsc keeps it per
/// symbol.
const OverloadPosition = struct {
    list: u32,
    item: u32,
    declaration: Overload,
};

/// What the declarations of one name amount to, as tsc's `previousDeclaration`,
/// `bodyDeclaration`, and `lastSeenNonAmbientDeclaration`.
const OverloadGroup = struct {
    previous: ?OverloadPosition = null,
    body_seen: bool = false,
    last_non_ambient: ?OverloadPosition = null,
};

/// A report waiting for the container to be read, so the container's diagnostics stay
/// in source order.
const OverloadReport = struct {
    key: NodeIndex,
    start: u32,
    message: []const u8,
    code: u16,

    fn lessThan(_: void, a: OverloadReport, b: OverloadReport) bool {
        return a.start < b.start;
    }
};

/// The statement lists of one container: one list, or a switch's case clauses, which
/// hold the declarations of one scope.
const DeclarationList = struct {
    children: []const NodeIndex,
};

/// The overload rules of the children of one container: a statement list or a class body.
pub fn checkOverloads(
    tree: *ast.Tree,
    allocator: Allocator,
    ctx: *const Ctx,
    children: []const NodeIndex,
) Error!void {
    const lists = [_]DeclarationList{.{ .children = children }};
    try checkContainer(tree, allocator, ctx, &lists);
}

/// The overload rules of a switch, whose clauses hold the declarations of one scope.
pub fn checkSwitchOverloads(
    tree: *ast.Tree,
    allocator: Allocator,
    ctx: *const Ctx,
    stmt: ast.SwitchStatement,
) Error!void {
    const cases = ctx.tree.extra(stmt.cases);
    var declared = false;
    for (cases) |case_node| {
        for (ctx.tree.extra(ctx.tree.data(case_node).switch_case.consequent)) |child| {
            if (overloadOf(tree, child) == null) continue;
            declared = true;
            break;
        }
        if (declared) break;
    }
    if (!declared) return;

    var lists: std.ArrayList(DeclarationList) = .empty;
    defer lists.deinit(allocator);
    try lists.ensureTotalCapacity(allocator, cases.len);
    for (cases) |case_node| {
        const consequent = ctx.tree.data(case_node).switch_case.consequent;
        try lists.append(allocator, .{ .children = ctx.tree.extra(consequent) });
    }
    try checkContainer(tree, allocator, ctx, lists.items);
}

/// tsc's `checkFunctionOrConstructorSymbol` for the container a declaration stands in:
/// an overload signature must be immediately followed by the implementation it overloads
/// (TS2391), and that implementation must repeat the signature's name (TS2389). tsc reads
/// both from the declarations one symbol collects, so a container's declarations are
/// grouped by name; a program layer adds the declarations TS merges across files to the
/// same groups.
fn checkContainer(
    tree: *ast.Tree,
    allocator: Allocator,
    ctx: *const Ctx,
    lists: []const DeclarationList,
) Error!void {
    // tsc 的 binder 不进入 `with` 的 body，那里的重载规则（TS2391）不报
    if (insideWithBody(tree, ctx, lists)) return;
    // a container of no overload set, or of one implementation, reports nothing
    var declarations: u32 = 0;
    var bodyless = false;
    search: for (lists) |list| for (list.children) |child| {
        const declaration = overloadOf(tree, child) orelse continue;
        declarations += 1;
        bodyless = bodyless or !declaration.has_body;
        if (declarations > 1) break :search;
    };
    if (declarations == 0 or (declarations == 1 and !bodyless)) return;

    const ambient = ambientContext(ctx);
    var groups: std.HashMapUnmanaged(Name, OverloadGroup, NameContext, std.hash_map.default_max_load_percentage) = .empty;
    defer groups.deinit(allocator);
    var reports: std.ArrayList(OverloadReport) = .empty;
    defer reports.deinit(allocator);

    for (lists, 0..) |list, list_index| {
        for (list.children, 0..) |child, item_index| {
            var declaration = overloadOf(tree, child) orelse continue;
            declaration.ambient = declaration.ambient or ambient;
            const name = declaration.name orelse continue;

            const entry = try groups.getOrPut(allocator, name);
            if (!entry.found_existing) entry.value_ptr.* = .{};
            const group = entry.value_ptr;
            const position: OverloadPosition = .{
                .list = @intCast(list_index),
                .item = @intCast(item_index),
                .declaration = declaration,
            };

            // an ambient declaration leaves the overload list, so nothing has to follow it
            if (declaration.ambient) group.previous = null;
            if (declaration.has_body and group.body_seen) {
                // a duplicate implementation, which tsc reports with its own code
            } else if (group.previous) |previous| {
                if (previous.list == position.list and !consecutive(
                    tree,
                    list.children[previous.item],
                    child,
                )) {
                    try queueImplementationExpected(tree, allocator, &reports, lists, previous);
                }
            }
            if (declaration.has_body) group.body_seen = true;
            group.previous = position;
            if (!declaration.ambient) group.last_non_ambient = position;
        }
    }

    var groups_it = groups.iterator();
    while (groups_it.next()) |entry| {
        const last = entry.value_ptr.last_non_ambient orelse continue;
        if (last.declaration.has_body or last.declaration.abstract or last.declaration.optional) continue;
        try queueImplementationExpected(tree, allocator, &reports, lists, last);
    }

    std.mem.sort(OverloadReport, reports.items, {}, OverloadReport.lessThan);
    for (reports.items) |entry| try report(tree, entry.key, entry.message, entry.code);
}

/// The declaration a container child contributes to its overload sets, or `null`.
fn overloadOf(tree: *const ast.Tree, node: NodeIndex) ?Overload {
    return switch (tree.data(node)) {
        .function => |func| blk: {
            if (func.type == .function_expression) break :blk null;
            break :blk .{
                .key = if (func.id != .null) func.id else node,
                .name = if (func.id != .null)
                    .{ .text = tree.string(tree.data(func.id).binding_identifier.name) }
                else
                    null,
                .has_body = func.body != .null,
                .ambient = func.declare,
            };
        },
        .export_named_declaration => |decl| if (decl.declaration != .null)
            overloadOf(tree, decl.declaration)
        else
            null,
        .export_default_declaration => |decl| overloadOf(tree, decl.declaration),
        .method_definition => |method| blk: {
            if (method.kind != .method) break :blk null;
            const func = tree.data(method.value).function;
            break :blk .{
                .key = method.key,
                .name = if (method.computed) null else nameOfKey(tree, method.key),
                .has_body = func.body != .null,
                .ambient = method.declare,
                .abstract = method.abstract,
                .optional = method.optional,
            };
        },
        else => null,
    };
}

/// Queues what tsc reports for a declaration it expects an implementation after.
fn queueImplementationExpected(
    tree: *ast.Tree,
    allocator: Allocator,
    reports: *std.ArrayList(OverloadReport),
    lists: []const DeclarationList,
    position: OverloadPosition,
) Error!void {
    const declaration = position.declaration;
    const children = lists[position.list].children;
    // tsc looks at the node right after the declaration: a different name with a body
    // is the implementation this signature lost, and anything else is a missing one
    if (position.item + 1 < children.len) {
        const following_node = children[position.item + 1];
        if (overloadOf(tree, following_node)) |following| {
            if (consecutive(tree, children[position.item], following_node)) {
                if (following.name) |following_name| {
                    if (declaration.name) |name| {
                        if (NameContext.eql(.{}, name, following_name)) return;
                    }
                } else return;
                if (following.has_body) {
                    const message = try allocator.print(
                        "Function implementation name must be '{s}'.",
                        .{overloadNameText(tree, declaration.key)},
                    );
                    try reports.append(allocator, .{
                        .key = following.key,
                        .start = tree.span(following.key).start,
                        .message = message,
                        .code = code.implementation_name,
                    });
                    return;
                }
            }
        }
    }
    // a constructor (TS2390) and an abstract method (TS2516) carry their own message
    if (declaration.abstract) return;
    try reports.append(allocator, .{
        .key = declaration.key,
        .start = tree.span(declaration.key).start,
        .message = "Function implementation is missing or not immediately following the declaration.",
        .code = code.implementation_missing,
    });
}

/// 容器是否落在某个 `with` 语句的 body 里：路径上每个 with 的 body 范围都用来判定，
/// 这样 `with (o) { function f(): void; }` 的 TS2391 与 parser 侧一样被抑制。
fn insideWithBody(tree: *const ast.Tree, ctx: *const Ctx, lists: []const DeclarationList) bool {
    for (lists) |list| {
        if (list.children.len == 0) continue;
        const span = tree.span(list.children[0]);
        var depth: usize = 0;
        while (ctx.path.ancestor(depth)) |node| : (depth += 1) {
            const data = tree.data(node);
            if (data != .with_statement) continue;
            const body = tree.span(data.with_statement.body);
            if (span.start >= body.start and span.end <= body.end) return true;
        }
    }
    return false;
}

/// Whether only trivia stands between two declarations, as the positions tsc compares
/// decide adjacency: a comment or a line break joins them, a statement or `;` does not.
fn consecutive(tree: *const ast.Tree, previous: NodeIndex, next: NodeIndex) bool {
    const from = tree.span(previous).end;
    const to = tree.span(next).start;
    if (to < from) return false;
    if (to == from) return true;
    return isTriviaOnly(tree.source, from, to);
}

/// Whether only whitespace or a comment stands between two positions, as the `pos` and
/// `end` tsc compares decide that two declarations follow each other.
fn isTriviaOnly(source: []const u8, from: u32, to: u32) bool {
    if (to > source.len) return false;
    var index: usize = from;
    while (index < to) {
        const byte = source[index];
        if (std.ascii.isWhitespace(byte)) {
            index += 1;
            continue;
        }
        // nothing but trivia can stand between two declarations of one container, so
        // the bytes of a multi-byte character are part of a comment or a space
        if (byte >= 0x80) {
            index += 1;
            continue;
        }
        if (byte != '/' or index + 1 == to) return false;
        switch (source[index + 1]) {
            '/' => {
                index += 2;
                while (index < to and source[index] != '\n' and source[index] != '\r') index += 1;
            },
            '*' => {
                index += 2;
                while (index + 1 < to and !(source[index] == '*' and source[index + 1] == '/')) index += 1;
                index = @min(index + 2, to);
            },
            else => return false,
        }
    }
    return true;
}

/// The name tsc prints, which is the decoded text of an identifier and the source text
/// of a literal or private name.
fn overloadNameText(tree: *const ast.Tree, key: NodeIndex) []const u8 {
    return switch (tree.data(key)) {
        .identifier_name => |id| tree.string(id.name),
        else => blk: {
            const span = tree.span(key);
            break :blk tree.source[span.start..span.end];
        },
    };
}

/// Whether the container being entered stands in an ambient context, where tsc expects no
/// implementation after a signature.
fn ambientContext(ctx: *const Ctx) bool {
    if (ctx.tree.lang == .dts) return true;
    var iter = ctx.path.ancestors();
    _ = iter.next(); // the container itself
    while (iter.next()) |i| {
        switch (ctx.tree.data(i)) {
            .ts_global_declaration => return true,
            .ts_module_declaration => |decl| if (decl.declare) return true,
            .class => |cls| if (cls.declare) return true,
            .ts_enum_declaration => |decl| if (decl.declare) return true,
            else => {},
        }
    }
    return false;
}

/// 一次导出记录的形态，与 `checker.zig` 记录导出名的三种方式一一对应。
pub const ExportKind = enum { alias, default_expression, declaration };

/// 调用方导出表里的一行：一个导出名，和它已合并的声明 flags。
pub const Exported = struct { name: []const u8, flags: Symbol.Flags };

/// 模块导出表的 TS 侧记录：tsc 给每个导出名建一个符号，后到的同名声明只在不占它已占的面时
/// 并进去；`export { x }` 导出的名字再与这个第一个符号比较。
pub const Exports = struct {
    names: std.StringHashMapUnmanaged(Entry) = .empty,
    /// 无 from 子句的 `export { local as name }`，按源码顺序
    specifiers: std.ArrayList(Specifier) = .empty,

    /// 一个导出名在 tsc 导出表里的第一个符号。
    const Entry = struct {
        /// 第一个符号已合并的声明 flags
        flags: Symbol.Flags = .{},
        /// 第一个符号带着一个导出声明
        declared: bool = false,
        /// 第一个符号是一条别名导出
        alias: bool = false,
        /// 具名 `export default` 声明自己的名字，tsc 报冲突时打印它
        display: ?[]const u8 = null,
        /// 这个名字的首个说明符是否已判定过
        checked: bool = false,
        /// 已并进这个符号的声明，按源码顺序；撞上第一个符号的声明另立门户、不进表
        decls: std.ArrayList(Redeclaration) = .empty,
    };

    /// 导出表里的一条声明。2323 只数有值含义的声明，但报在每条非签名声明上。
    const Redeclaration = struct {
        node: NodeIndex,
        /// 计入 tsc 的 `exportedDeclarationsCount`
        counted: bool,
        /// 有源码声明位、能挂 2323；无体重载签名不算
        reportable: bool,
    };

    /// 一条用来说明符记下的导出声明附带的信息。
    pub const ExportDecl = struct { counted: bool = true, reportable: bool = true };

    const Specifier = struct { exported: []const u8, local: []const u8, node: NodeIndex };

    /// 记下一条导出。tsc 把同名的导出并进导出表的第一个符号，只有占同一个面的声明才另立门户。
    pub fn record(
        self: *Exports,
        allocator: Allocator,
        ctx: *const Ctx,
        name: []const u8,
        node: NodeIndex,
        kind: ExportKind,
        decl: ExportDecl,
    ) Error!void {
        const gop = try self.names.getOrPut(allocator, name);
        if (!gop.found_existing) gop.value_ptr.* = .{};
        const entry = gop.value_ptr;
        switch (kind) {
            .alias => {
                // 别名只与别名相撞，撞上时 tsc 报重复标识符，表里留的还是第一个符号
                if (entry.alias) return;
                entry.alias = true;
                try entry.decls.append(allocator, .{
                    .node = node,
                    .counted = decl.counted,
                    .reportable = decl.reportable,
                });
                try self.recordSpecifier(allocator, ctx, name, node);
            },
            .default_expression => {
                // `export =` 与 `export default <表达式>` 的值与任何符号都冲突
                if (!entry.declared and !entry.alias) {
                    entry.flags = entry.flags.merge(.{ .block_scoped_var = true });
                    entry.declared = true;
                    try entry.decls.append(allocator, .{
                        .node = node,
                        .counted = decl.counted,
                        .reportable = decl.reportable,
                    });
                }
            },
            .declaration => {
                const shape = declarationShape(ctx, node);
                if (!entry.flags.intersects(shape.excludes)) {
                    entry.flags = entry.flags.merge(shape.flags);
                    entry.declared = true;
                    try entry.decls.append(allocator, .{
                        .node = node,
                        .counted = decl.counted,
                        .reportable = decl.reportable,
                    });
                }
                if (shape.display) |display| entry.display = display;
            },
        }
    }

    /// TS2323：导出名在导出表里并进了不止一条值声明。
    ///
    /// tsc 在 `checkExternalModuleExports` 里数每个导出名的声明：重载签名、接口、访问器不算；
    /// type alias 与另一个值合并时容许两条；枚举与 namespace 导出的名字整个跳过。
    pub fn checkRedeclaredExports(
        self: *Exports,
        tree: *ast.Tree,
        allocator: Allocator,
    ) Error!void {
        var pending: std.ArrayList(Pending) = .empty;
        defer pending.deinit(allocator);
        var names = self.names.iterator();
        while (names.next()) |entry| {
            const value = entry.value_ptr;
            if (value.decls.items.len == 0) continue;
            const modules: Symbol.Flags = .{ .value_module = true, .namespace_module = true };
            const enumerations: Symbol.Flags = .{ .regular_enum = true, .const_enum = true };
            if (value.flags.intersects(modules) or value.flags.intersects(enumerations)) continue;
            var counted: u32 = 0;
            for (value.decls.items) |declaration| {
                counted += @intFromBool(declaration.counted);
            }
            if (value.flags.type_alias and counted <= 2) continue;
            if (counted <= 1) continue;
            for (value.decls.items) |declaration| {
                if (!declaration.reportable) continue;
                try pending.append(allocator, .{
                    .key = declaration.node,
                    .message = try allocator.print(
                        "Cannot redeclare exported variable '{s}'.",
                        .{entry.key_ptr.*},
                    ),
                    .code = code.redeclared_export,
                    .grammar = false,
                });
            }
        }
        std.mem.sort(Pending, pending.items, PendingOrder{ .tree = tree }, PendingOrder.lessThan);
        for (pending.items) |item| try reportName(tree, item.key, item.message, item.code);
    }

    /// 记下一条无 from 子句的 `export { local as name }`，判定要等整个模块的导出表都记完。
    fn recordSpecifier(
        self: *Exports,
        allocator: Allocator,
        ctx: *const Ctx,
        exported: []const u8,
        node: NodeIndex,
    ) Error!void {
        const tree = ctx.tree;
        const specifier = switch (tree.data(node)) {
            .export_specifier => |specifier| specifier,
            else => return,
        };
        // re-export 的说明符指向别的模块，跨模块那一半要看目标模块的导出表
        const declaration = tree.data(ctx.path.parent().?).export_named_declaration;
        if (declaration.source != .null) return;
        // 字符串字面量写出的导出名不是 tsc 比对的标识符
        if (!isIdentifierName(tree, specifier.exported)) return;
        const local = switch (tree.data(specifier.local)) {
            inline .identifier_name, .identifier_reference => |id| tree.string(id.name),
            else => return,
        };
        const entry: Specifier = .{ .exported = exported, .local = local, .node = node };
        try self.specifiers.append(allocator, entry);
    }

    /// TS2484：说明符导出的名字已经属于一个导出声明。
    /// tsc 比较两个符号占的类型面，所以导出 interface 只与 local 是类型的说明符冲突。
    pub fn checkSpecifiers(
        self: *Exports,
        tree: *ast.Tree,
        allocator: Allocator,
        symbols: *const binder.SymbolTracker,
        exported: []const Exported,
    ) Error!void {
        if (self.specifiers.items.len == 0) return;

        // 本地符号要扣掉导出符号占的面，按名字查调用方导出表里已合并的声明 flags
        var declared: std.StringHashMapUnmanaged(Symbol.Flags) = .empty;
        defer declared.deinit(allocator);
        for (exported) |entry| try declared.put(allocator, entry.name, entry.flags);

        for (self.specifiers.items) |specifier| {
            const entry = self.names.getPtr(specifier.exported) orelse continue;
            // tsc 让同名首个说明符并入导出表的第一个符号，之后每个说明符各自成符号，
            // 所以只有首个说明符可能冲突
            if (entry.checked) continue;
            entry.checked = true;
            if (!entry.declared) continue;

            const local = localMeaning(self, &declared, symbols, specifier.local);
            if (!meaningsIntersect(local, entry.flags)) continue;

            const name = entry.display orelse specifier.exported;
            const message = try allocator.print(
                "Export declaration conflicts with exported declaration of '{s}'.",
                .{name},
            );
            try report(tree, specifier.node, message, code.export_conflict);
        }
    }

    /// 有没有要判定的说明符导出；没有时调用方不必交出导出表。
    pub fn hasSpecifiers(self: *const Exports) bool {
        return self.specifiers.items.len != 0;
    }
};

/// 一个导出声明并入导出表时占的面，和 tsc 文案里打印的名字。
const Shape = struct {
    flags: Symbol.Flags,
    excludes: Symbol.Flags,
    display: ?[]const u8 = null,
};

/// `export default <声明>` 自己带着 flags 和占的面；`export <声明>` 的名字是它的绑定，
/// 判据来自 binder 为这次绑定算好的 pending。
fn declarationShape(ctx: *const Ctx, node: NodeIndex) Shape {
    const tree = ctx.tree;
    return switch (tree.data(node)) {
        .export_default_declaration => |decl| declarationShape(ctx, decl.declaration),
        .ts_interface_declaration => |decl| .{
            .flags = .{ .interface = true },
            .excludes = Symbol.Excludes.interface,
            .display = bindingName(tree, decl.id),
        },
        .function => |func| .{
            .flags = .{ .function = true },
            .excludes = Symbol.Excludes.function,
            .display = bindingName(tree, func.id),
        },
        .class => |class| .{
            .flags = .{ .class = true },
            .excludes = Symbol.Excludes.class,
            .display = bindingName(tree, class.id),
        },
        else => .{ .flags = ctx.symbols.pending.flags, .excludes = ctx.symbols.pending.excludes },
    };
}

/// 说明符 local 名解析到的本地符号所占的类型面。导出声明只把类型面留在导出符号上，
/// 它的本地符号只有 `ExportValue`，在这里不贡献类型面。本地符号没有类型面时，
/// 解析落到同名导出符号上。只有说明符导出的名字要看跨声明的别名解析，保持沉默。
fn localMeaning(
    self: *const Exports,
    declared: *const std.StringHashMapUnmanaged(Symbol.Flags),
    symbols: *const binder.SymbolTracker,
    name: []const u8,
) Symbol.Flags {
    var flags: Symbol.Flags = .{};
    if (symbols.binding(scope.module_scope, name)) |id| {
        const exported = declared.get(name) orelse Symbol.Flags{};
        flags = flagsAnd(flagsWithout(symbols.symbol(id).flags, exported), declaration_spaces);
    }
    if (@backingInt(flags) != 0) return flags;

    // `default` 不是本地名，tsc 不会把它解析到导出表
    if (std.mem.eql(u8, name, "default")) return .{};
    const entry = self.names.get(name) orelse return .{};
    if (!entry.declared) return .{};
    return flagsAnd(entry.flags, declaration_spaces);
}

/// tsc 在符号上记的三个面：值、类型、命名空间。
const declaration_spaces = Symbol.value_space.merge(Symbol.type_space).merge(Symbol.namespace_space);

fn flagsAnd(a: Symbol.Flags, b: Symbol.Flags) Symbol.Flags {
    return @fromBackingInt(@backingInt(a) & @backingInt(b));
}

fn flagsWithout(a: Symbol.Flags, b: Symbol.Flags) Symbol.Flags {
    return @fromBackingInt(@backingInt(a) & ~@backingInt(b));
}

/// 两组声明 flags 是否共享值面、类型面或命名空间面。tsc 比的是面而不是声明种类，
/// 所以任意两个纯类型种类互相冲突。
fn meaningsIntersect(a: Symbol.Flags, b: Symbol.Flags) bool {
    inline for (.{ Symbol.value_space, Symbol.type_space, Symbol.namespace_space }) |space| {
        if (a.intersects(space) and b.intersects(space)) return true;
    }
    return false;
}

/// 声明自己的名字；匿名声明返回 `null`。
fn bindingName(tree: *const ast.Tree, node: NodeIndex) ?[]const u8 {
    if (node == .null) return null;
    return switch (tree.data(node)) {
        .binding_identifier => |id| tree.string(id.name),
        else => null,
    };
}

/// 这个节点是否写出一个标识符名；re-export 的字符串字面量不算。
fn isIdentifierName(tree: *const ast.Tree, node: NodeIndex) bool {
    return switch (tree.data(node)) {
        .identifier_name, .identifier_reference => true,
        else => false,
    };
}

// ---------------------------------------------------------------------------
// 合并声明：class / enum 的成员与同名 namespace 的导出成员共处一张表
// ---------------------------------------------------------------------------

/// tsc 给合并符号的成员建的 flags，节选 tscgo 的 `SymbolFlags`。yuku 的 `Symbol.Flags` 记的是
/// 作用域绑定，class 成员在 yuku 里没有符号，所以成员表另建一套；两套 flags 不混用。
const MemberKind = enum {
    property,
    method,
    get,
    set,
    /// class 的内建静态成员，没有源码声明位
    prototype,
    enum_member,
    /// `var`
    variable,
    /// `let` / `const` / `using`
    block_variable,
    function,
    class,
    interface,
    regular_enum,
    const_enum,
    value_module,
    namespace_module,
    type_alias,
};

const member_flags = struct {
    const property: u16 = 1 << 0;
    const method: u16 = 1 << 1;
    const get: u16 = 1 << 2;
    const set: u16 = 1 << 3;
    const prototype: u16 = 1 << 4;
    const function_scoped_variable: u16 = 1 << 5;
    const block_scoped_variable: u16 = 1 << 6;
    const enum_member: u16 = 1 << 7;
    const function: u16 = 1 << 8;
    const class: u16 = 1 << 9;
    const interface: u16 = 1 << 10;
    const const_enum: u16 = 1 << 11;
    const regular_enum: u16 = 1 << 12;
    const value_module: u16 = 1 << 13;
    const namespace_module: u16 = 1 << 14;
    const type_alias: u16 = 1 << 15;

    const accessor = get | set;
    const value = function_scoped_variable | block_scoped_variable | property | enum_member |
        function | class | const_enum | regular_enum | value_module | method | get | set;
    const written = class | interface | const_enum | regular_enum | enum_member | type_alias;
    const enumeration = const_enum | regular_enum;

    fn includesOf(kind: MemberKind) u16 {
        return switch (kind) {
            .property => property,
            .method => method,
            .get => get,
            .set => set,
            .prototype => property | prototype,
            .enum_member => enum_member,
            .variable => function_scoped_variable,
            .block_variable => block_scoped_variable,
            .function => function,
            .class => class,
            .interface => interface,
            .regular_enum => regular_enum,
            .const_enum => const_enum,
            .value_module => value_module,
            .namespace_module => namespace_module,
            .type_alias => type_alias,
        };
    }

    /// tscgo 的 `SymbolFlags*Excludes`；导出成员另加的 `Alias` 只与别名相撞，这里用不到。
    fn excludesOf(kind: MemberKind) u16 {
        return switch (kind) {
            .property, .prototype => value & ~(property | accessor),
            .method => value & ~method,
            .get => value & ~(set | property),
            .set => value & ~(get | property),
            .enum_member => value | written,
            .variable => value & ~function_scoped_variable,
            .block_variable => value,
            .function => value & ~(function | value_module | class),
            .class => (value | written) & ~(value_module | interface | function),
            .interface => written & ~(interface | class),
            .regular_enum => (value | written) & ~(regular_enum | value_module),
            .const_enum => (value | written) & ~const_enum,
            .value_module => value & ~(function | class | regular_enum | value_module),
            .namespace_module => 0,
            .type_alias => written,
        };
    }
};

const Member = struct {
    name: Name,
    /// 报错锚点，文案取它的文本；`prototype` 没有源码声明位，`.null`
    node: NodeIndex,
    kind: MemberKind,
};

const DeclarationKind = enum { class, enumeration, namespace, function };

const Declaration = struct {
    kind: DeclarationKind,
    /// 声明节点本身，TS2434 比较先后顺序用
    node: NodeIndex,
    name_node: NodeIndex,
    ambient: bool,
    /// 声明带 `export` 修饰符：模块里本地符号与导出符号分属两张表，混着合并时 tsc 不查成员
    exported: bool,
    /// namespace 体有没有运行时含义；没有的（`namespace C {}`）不占值空间
    instantiated: bool,
    has_body: bool,
    members: std.ArrayList(Member) = .empty,
};

/// 成员表里的一项：一个成员名，和已并进表里的声明。
const MemberEntry = struct {
    flags: u16,
    decls: std.ArrayList(Member) = .empty,
};

/// 一条待发的诊断；整个文件排好序再发，保持源码顺序。
const MergedReport = struct {
    node: NodeIndex,
    start: u32,
    message: []const u8,
    diagnostic_code: u16,

    fn lessThan(_: void, a: MergedReport, b: MergedReport) bool {
        return a.start < b.start;
    }
};

/// 单文件里会合并成一个符号的声明：同容器、同名字的 class / enum / namespace / function。
/// 一条规则的判定要两处声明凑齐，所以悬着到 `check` 再按 tsc 的成员表逐条发。
pub const Merged = struct {
    groups: std.ArrayList(MergedGroup) = .empty,
    /// (节点, 码)，同一条不再报第二次：tsc 的输出本来也去重
    reported: std.AutoHashMapUnmanaged(u64, void) = .empty,
    /// 文件里有没有 namespace；没有时合并体不可能成立，整条规则跳过
    namespaced: ?bool = null,
    /// namespace 名节点 → 体有没有运行时含义。父体收集成员时子 namespace 还没被访问，
    /// 所以实例化在它自己的声明位记下，判定时再取。
    instantiated: std.AutoHashMapUnmanaged(NodeIndex, bool) = .empty,

    const MergedGroup = struct {
        key: Key,
        declarations: std.ArrayList(Declaration) = .empty,
    };

    /// tsc 的符号表按容器与名字索引；namespace 体的成员按名字链并到外层符号上，所以两个
    /// `namespace A { }` 体的成员算一处。
    const Key = struct {
        container: NodeIndex,
        path: []const []const u8,
        name: []const u8,
    };

    /// 记下一个可能参与合并的声明。文件里没有 namespace 时立刻返回。
    pub fn declare(
        self: *Merged,
        tree: *const ast.Tree,
        allocator: Allocator,
        ctx: *Ctx,
        node: NodeIndex,
        kind: DeclarationKind,
    ) Error!void {
        if (self.namespaced == null) self.namespaced = hasNamespace(tree);
        if (!self.namespaced.?) return;

        const pending = ctx.symbols.pending.flags;
        const ambient = pending.ambient;
        const exported = if (ctx.path.parent()) |parent| switch (tree.data(parent)) {
            .export_named_declaration, .export_default_declaration => true,
            else => false,
        } else false;
        var name_node: NodeIndex = .null;
        var name: []const u8 = "";
        var resolved: NamespaceName = .{ .node = .null, .name = "" };
        switch (kind) {
            .class => {
                const cls = tree.data(node).class;
                if (cls.type != .class_declaration or cls.id == .null) return;
                name_node = cls.id;
                name = bindingText(tree, cls.id);
            },
            .enumeration => {
                const decl = tree.data(node).ts_enum_declaration;
                name_node = decl.id;
                name = bindingText(tree, decl.id);
            },
            .function => {
                const func = tree.data(node).function;
                if (func.type == .function_expression or func.id == .null) return;
                name_node = func.id;
                name = bindingText(tree, func.id);
            },
            .namespace => {
                const decl = tree.data(node).ts_module_declaration;
                resolved = namespaceName(tree, decl.id) orelse return;
                name_node = resolved.node;
                name = resolved.name;
            },
        }
        if (name.len == 0) return;

        const found = try self.mergedGroup(tree, allocator, ctx, resolved, name);
        const group = found orelse return;
        var declaration: Declaration = .{
            .kind = kind,
            .node = node,
            .name_node = name_node,
            .ambient = ambient,
            .exported = exported,
            .instantiated = pending.value_module,
            .has_body = kind != .function or tree.data(node).function.body != .null,
        };
        switch (kind) {
            .class => try classMembers(tree, allocator, tree.data(node).class, &declaration.members),
            .enumeration => try enumMembers(tree, allocator, tree.data(node).ts_enum_declaration, &declaration.members),
            .namespace => try namespaceMembers(
                tree,
                allocator,
                tree.data(node).ts_module_declaration,
                ambient,
                &declaration.members,
            ),
            .function => {},
        }
        if (kind == .namespace) try self.instantiated.put(allocator, name_node, pending.value_module);
        try group.declarations.append(allocator, declaration);
    }

    fn mergedGroup(
        self: *Merged,
        tree: *const ast.Tree,
        allocator: Allocator,
        ctx: *const Ctx,
        resolved: NamespaceName,
        name: []const u8,
    ) Error!?*MergedGroup {
        var parts: std.ArrayList([]const u8) = .empty;
        defer parts.deinit(allocator);
        var iter = ctx.path.ancestors();
        _ = iter.next(); // 声明自己
        var container: NodeIndex = tree.root;
        while (iter.next()) |ancestor| {
            const data = tree.data(ancestor);
            if (data == .ts_module_block) continue;
            if (data == .ts_module_declaration) {
                const outer = namespaceName(tree, data.ts_module_declaration.id) orelse continue;
                // 祖先由内往外走，名字链整段前置
                var index: usize = outer.leading_len;
                while (index > 0) {
                    index -= 1;
                    try parts.insert(allocator, 0, outer.leading[index]);
                }
                try parts.insert(allocator, 0, outer.name);
                continue;
            }
            if (data == .ts_global_declaration) {
                try parts.insert(allocator, 0, "global");
                continue;
            }
            if (data == .export_named_declaration or data == .export_default_declaration) continue;
            container = ancestor;
            break;
        }
        // `namespace A.B {}` 的 A 段是外层名字
        var index: usize = resolved.leading_len;
        while (index > 0) {
            index -= 1;
            try parts.insert(allocator, 0, resolved.leading[index]);
        }
        // namespace 只能出现在文件或 namespace 体里，别的容器里 tsc 先报 1235、不再查合并
        if (container != tree.root) return null;
        const path = try allocator.dupe([]const u8, parts.items);
        for (self.groups.items) |*candidate| {
            if (candidate.key.container != container) continue;
            if (!std.mem.eql(u8, candidate.key.name, name)) continue;
            if (!samePath(candidate.key.path, path)) continue;
            return candidate;
        }
        try self.groups.append(allocator, .{
            .key = .{ .container = container, .path = path, .name = name },
        });
        return &self.groups.items[self.groups.items.len - 1];
    }

    fn samePath(a: []const []const u8, b: []const []const u8) bool {
        if (a.len != b.len) return false;
        for (a, b) |left, right| {
            if (!std.mem.eql(u8, left, right)) return false;
        }
        return true;
    }

    /// 按 tsc 的成员表逐条判冲突，最后把这一轮的诊断按位置排好发出去。
    pub fn check(self: *Merged, tree: *ast.Tree, allocator: Allocator) Error!void {
        if (self.groups.items.len == 0) return;
        var reports: std.ArrayList(MergedReport) = .empty;
        defer reports.deinit(allocator);
        for (self.groups.items) |*group| try self.checkGroup(tree, allocator, group, &reports);
        std.mem.sort(MergedReport, reports.items, {}, MergedReport.lessThan);
        for (reports.items) |entry| try reportName(tree, entry.node, entry.message, entry.diagnostic_code);
    }

    fn checkGroup(
        self: *Merged,
        tree: *ast.Tree,
        allocator: Allocator,
        group: *MergedGroup,
        reports: *std.ArrayList(MergedReport),
    ) Error!void {
        try self.checkPosition(tree, allocator, group, reports);

        // 成员表只在 class / enum 与 namespace 同时参与时才成立
        var has_members = false;
        var has_namespace = false;
        const exported = group.declarations.items[0].exported;
        var mixed = false;
        for (group.declarations.items) |declaration| switch (declaration.kind) {
            .namespace => has_namespace = true,
            .class, .enumeration => has_members = true,
            .function => {},
        };
        for (group.declarations.items) |declaration| {
            if (declaration.exported != exported) mixed = true;
        }
        if (!has_members or !has_namespace) return;
        // 导出的声明在模块里另有一个导出符号，与本地符号不共用成员表
        if (mixed) return;

        // class / enum 贡献的名字才是这条规则的靶子；namespace 自己内部的重名归别的规则
        var targets: std.HashMapUnmanaged(Name, void, NameContext, std.hash_map.default_max_load_percentage) = .empty;
        defer targets.deinit(allocator);
        for (group.declarations.items) |declaration| switch (declaration.kind) {
            .class, .enumeration => for (declaration.members.items) |item| try targets.put(allocator, item.name, {}),
            else => {},
        };
        if (targets.count() == 0) return;

        for (group.declarations.items) |*declaration| {
            for (declaration.members.items) |*item| {
                if (item.kind != .namespace_module) continue;
                const instantiated = self.instantiated.get(item.node) orelse continue;
                if (instantiated) item.kind = .value_module;
            }
        }

        var table: std.HashMapUnmanaged(Name, MemberEntry, NameContext, std.hash_map.default_max_load_percentage) = .empty;
        defer {
            var values = table.valueIterator();
            while (values.next()) |entry| entry.decls.deinit(allocator);
            table.deinit(allocator);
        }
        for (group.declarations.items) |declaration| {
            for (declaration.members.items) |item| {
                const gop = try table.getOrPut(allocator, item.name);
                if (!gop.found_existing) {
                    gop.value_ptr.* = .{ .flags = member_flags.includesOf(item.kind) };
                    try gop.value_ptr.decls.append(allocator, item);
                    continue;
                }
                const entry = gop.value_ptr;
                if (entry.flags & member_flags.excludesOf(item.kind) == 0) {
                    entry.flags |= member_flags.includesOf(item.kind);
                    try entry.decls.append(allocator, item);
                    continue;
                }
                // 冲突：报在表里每个声明和这一条上；新声明另立符号、不进表，所以后面的同名
                // 声明仍与表里的第一个符号相撞
                if (!targets.contains(item.name)) continue;
                const message = conflictMessage(entry.flags, item.kind);
                for (entry.decls.items) |previous| {
                    // 内建的 prototype 没有源码声明位，只让别的声明报
                    if (previous.node == .null) continue;
                    try self.queue(tree, allocator, reports, previous.node, message, memberText(tree, previous));
                }
                if (item.node == .null) continue;
                try self.queue(tree, allocator, reports, item.node, message, memberText(tree, item));
            }
        }
    }

    /// TS2434：namespace 排在与它合并的 class 或函数声明之前。
    fn checkPosition(
        self: *Merged,
        tree: *ast.Tree,
        allocator: Allocator,
        group: *MergedGroup,
        reports: *std.ArrayList(MergedReport),
    ) Error!void {
        // tsc 只查实例化、非 ambient 的 namespace，与第一个非 ambient 的 class / 函数比
        var earliest: ?Declaration = null;
        for (group.declarations.items) |declaration| {
            if (declaration.ambient) continue;
            if (declaration.kind == .class or
                (declaration.kind == .function and declaration.has_body))
            {
                earliest = declaration;
                break;
            }
        }
        const first = earliest orelse return;
        const first_start = tree.span(first.node).start;
        for (group.declarations.items) |declaration| {
            if (declaration.kind != .namespace) continue;
            if (!declaration.instantiated or declaration.ambient) continue;
            if (tree.span(declaration.node).start >= first_start) continue;
            try self.queue(
                tree,
                allocator,
                reports,
                declaration.name_node,
                .namespace_before_merge,
                "",
            );
        }
    }

    fn queue(
        self: *Merged,
        tree: *ast.Tree,
        allocator: Allocator,
        reports: *std.ArrayList(MergedReport),
        node: NodeIndex,
        message: ConflictMessage,
        text: []const u8,
    ) Error!void {
        const diagnostic_code: u16 = switch (message) {
            .duplicate_identifier => code.duplicate_identifier,
            .block_scoped => code.block_scoped_redeclaration,
            .enum_merge => code.enum_merge,
            .namespace_before_merge => code.namespace_before_merge,
        };
        const key = (@as(u64, @backingInt(node)) << 16) | @as(u64, diagnostic_code);
        const gop = try self.reported.getOrPut(allocator, key);
        if (gop.found_existing) return;
        const formatted = switch (message) {
            .duplicate_identifier => try allocator.print("Duplicate identifier '{s}'", .{text}),
            .block_scoped => try allocator.print(
                "Cannot redeclare block-scoped variable '{s}'",
                .{text},
            ),
            .enum_merge => "Enum declarations can only merge with namespace or other enum declarations.",
            .namespace_before_merge => "A namespace declaration cannot be located prior to a" ++
                " class or function with which it is merged.",
        };
        try reports.append(allocator, .{
            .node = node,
            .start = tree.span(node).start,
            .message = formatted,
            .diagnostic_code = diagnostic_code,
        });
    }
};

const ConflictMessage = enum { duplicate_identifier, block_scoped, enum_merge, namespace_before_merge };

/// tsc 按表里已占的 flags 选文案：枚举声明只与其同类合并，块级变量重名另有文案。
fn conflictMessage(entry_flags: u16, kind: MemberKind) ConflictMessage {
    const includes = member_flags.includesOf(kind);
    if (entry_flags & member_flags.enumeration != 0 or
        includes & member_flags.enumeration != 0) return .enum_merge;
    if (entry_flags & member_flags.block_scoped_variable != 0) return .block_scoped;
    return .duplicate_identifier;
}

/// 文件里有没有 namespace 声明；没有就没有合并体可查，整条规则跳过。
fn hasNamespace(tree: *const ast.Tree) bool {
    for (tree.nodes.items(.data)) |data| {
        if (std.meta.activeTag(data) == .ts_module_declaration) return true;
    }
    return false;
}

/// 成员打印的文本：`prototype` 没有源码声明位，写死它的名字。
fn memberText(tree: *const ast.Tree, item: Member) []const u8 {
    if (item.node == .null) return "prototype";
    return displayName(tree, item.node);
}

/// 名字的 span：绑定标识符节点带着 `: T` 类型标注，tsc 锚在名字本身。
fn nameSpan(tree: *const ast.Tree, node: NodeIndex) ast.Span {
    return switch (tree.data(node)) {
        .binding_identifier => |id| .{ .start = id.name.start, .end = id.name.end },
        else => tree.span(node),
    };
}

/// 报在名字上的诊断，锚点与文案都取名字本身。
fn reportName(tree: *ast.Tree, node: NodeIndex, message: []const u8, diagnostic_code: u16) Error!void {
    std.debug.assert(diagnostic_code != 0);
    try tree.addDiagnostic(.{
        .message = message,
        .span = nameSpan(tree, node),
        .layer = .semantic,
        .code = diagnostic_code,
    });
}

/// 报错锚点的文本：标识符用解码后的名字，字面量用源码原文。
fn displayName(tree: *const ast.Tree, node: NodeIndex) []const u8 {
    return switch (tree.data(node)) {
        inline .binding_identifier, .identifier_name, .identifier_reference => |id| tree.string(id.name),
        else => blk: {
            const span = tree.span(node);
            break :blk tree.source[span.start..span.end];
        },
    };
}

fn bindingText(tree: *const ast.Tree, node: NodeIndex) []const u8 {
    return switch (tree.data(node)) {
        .binding_identifier => |id| tree.string(id.name),
        else => "",
    };
}

/// `namespace A.B.C` 的名字：最后一段是声明名，前几段并入外层名字链。
const NamespaceName = struct {
    leading: [7][]const u8 = undefined,
    leading_len: usize = 0,
    /// 最后一段的标识符节点
    node: NodeIndex,
    name: []const u8 = "",
};

/// 带引号的模块名不参与类与命名空间的合并，返回 `null`。
fn namespaceName(tree: *const ast.Tree, id: NodeIndex) ?NamespaceName {
    var parts: [8][]const u8 = undefined;
    var nodes: [8]NodeIndex = undefined;
    var len: usize = 0;
    var current = id;
    while (tree.data(current) == .ts_qualified_name) {
        const qualified = tree.data(current).ts_qualified_name;
        if (len == parts.len) return null;
        parts[len] = bindingText(tree, qualified.right);
        nodes[len] = qualified.right;
        if (parts[len].len == 0) return null;
        len += 1;
        current = qualified.left;
    }
    const head = bindingText(tree, current);
    if (head.len == 0) return null;
    if (len == 0) return .{ .node = current, .name = head };
    // parts 由内往外，倒过来才是名字链
    var resolved: NamespaceName = .{ .node = nodes[0], .name = parts[0] };
    var index: usize = 1;
    while (index < len) : (index += 1) resolved.leading[resolved.leading_len] = parts[index];
    resolved.leading_len = len - 1;
    var left: usize = 0;
    var right: usize = resolved.leading_len;
    while (left < right) {
        right -= 1;
        const swap = resolved.leading[left];
        resolved.leading[left] = resolved.leading[right];
        resolved.leading[right] = swap;
        left += 1;
    }
    return resolved;
}

/// class 的静态成员。内建的 `prototype` 在 tsc 里先于成员建好，也先于它们占名字。
fn classMembers(
    tree: *const ast.Tree,
    allocator: Allocator,
    cls: ast.Class,
    out: *std.ArrayList(Member),
) Error!void {
    try out.append(allocator, .{
        .name = .{ .text = "prototype" },
        .node = .null,
        .kind = .prototype,
    });
    const members = tree.extra(tree.data(cls.body).class_body.body);
    for (members) |node| switch (tree.data(node)) {
        .property_definition => |prop| {
            if (!prop.static or prop.computed) continue;
            try addKeyMember(tree, allocator, out, prop.key, .property);
        },
        .method_definition => |method| {
            if (!method.static or method.computed) continue;
            const kind: MemberKind = switch (method.kind) {
                .method => .method,
                .get => .get,
                .set => .set,
                .constructor => continue,
            };
            try addKeyMember(tree, allocator, out, method.key, kind);
        },
        else => {},
    };
}

fn enumMembers(
    tree: *const ast.Tree,
    allocator: Allocator,
    decl: ast.TSEnumDeclaration,
    out: *std.ArrayList(Member),
) Error!void {
    const body = tree.data(decl.body).ts_enum_body;
    for (tree.extra(body.members)) |node| {
        const member = tree.data(node).ts_enum_member;
        if (member.computed) continue;
        try addKeyMember(tree, allocator, out, member.id, .enum_member);
    }
}

fn addKeyMember(
    tree: *const ast.Tree,
    allocator: Allocator,
    out: *std.ArrayList(Member),
    key: NodeIndex,
    kind: MemberKind,
) Error!void {
    const name = nameOfKey(tree, key) orelse return;
    // 私有名不进导出表，计算名按表达式命名，两者都不与别的声明同名
    if (name == .private_name) return;
    try out.append(allocator, .{ .name = name, .node = key, .kind = kind });
}

/// namespace 体的导出成员。非 ambient 的体里只有写了 `export` 的声明算导出。
fn namespaceMembers(
    tree: *const ast.Tree,
    allocator: Allocator,
    decl: ast.TSModuleDeclaration,
    ambient: bool,
    out: *std.ArrayList(Member),
) Error!void {
    if (decl.body == .null) return;
    const block = switch (tree.data(decl.body)) {
        .ts_module_block => |body| body,
        else => return,
    };
    for (tree.extra(block.body)) |statement| {
        var node = statement;
        var exported = ambient;
        if (tree.data(statement) == .export_named_declaration) {
            exported = true;
            node = tree.data(statement).export_named_declaration.declaration;
            if (node == .null) continue;
        }
        if (!exported) continue;
        switch (tree.data(node)) {
            .variable_declaration => |declaration| {
                const kind: MemberKind = switch (declaration.kind) {
                    .@"var" => .variable,
                    else => .block_variable,
                };
                for (tree.extra(declaration.declarators)) |declarator| {
                    try addNameMember(
                        tree,
                        allocator,
                        out,
                        tree.data(declarator).variable_declarator.id,
                        kind,
                    );
                }
            },
            .function => |func| if (func.type != .function_expression) {
                try addNameMember(tree, allocator, out, func.id, .function);
            },
            .class => |class| if (class.type == .class_declaration) {
                try addNameMember(tree, allocator, out, class.id, .class);
            },
            .ts_enum_declaration => |enumeration| try addNameMember(
                tree,
                allocator,
                out,
                enumeration.id,
                if (enumeration.is_const) .const_enum else .regular_enum,
            ),
            .ts_module_declaration => |module| {
                const resolved = namespaceName(tree, module.id) orelse continue;
                // 只有类型声明的 namespace 不占值空间，与 class 的静态成员不相撞；它占哪一边
                // 要等它自己的声明被访问时才知道（`instantiated`），这里先记下名字
                try out.append(allocator, .{
                    .name = .{ .text = resolved.name },
                    .node = resolved.node,
                    .kind = .namespace_module,
                });
            },
            .ts_interface_declaration => |declaration| try addNameMember(
                tree,
                allocator,
                out,
                declaration.id,
                .interface,
            ),
            .ts_type_alias_declaration => |declaration| try addNameMember(
                tree,
                allocator,
                out,
                declaration.id,
                .type_alias,
            ),
            else => {},
        }
    }
}

fn addNameMember(
    tree: *const ast.Tree,
    allocator: Allocator,
    out: *std.ArrayList(Member),
    node: NodeIndex,
    kind: MemberKind,
) Error!void {
    if (node == .null) return;
    const name = bindingText(tree, node);
    if (name.len == 0) return;
    try out.append(allocator, .{ .name = .{ .text = name }, .node = node, .kind = kind });
}

/// TS2481：`var` 与同一可见范围里的块级声明同名。
///
/// tsc 在 `checkVariableDeclaration` 里解析 `var` 的名字：解析到的符号不是 `var` 自己、是块级
/// 变量，且它的声明不在函数体、模块体、模块或源文件这一层时，`var` 逃不出这块词法声明，报在
/// `var` 的名字上。函数体里的 `let x; var x` 因此只有 2451。
pub fn checkHoistingVar(
    tree: *ast.Tree,
    ctx: *const Ctx,
    node: NodeIndex,
    name: []const u8,
    flags: Symbol.Flags,
) Error!void {
    if (!flags.isHoistingVar()) return;
    const symbols = &ctx.symbols;
    // 最近的变量绑定；类、函数、接口等不参与这条，继续往外找
    var iter = ctx.scope.ancestors(ctx.scope.current);
    while (iter.next()) |scope_id| {
        const kind = ctx.scope.get(scope_id).kind;
        const found = symbols.ownBinding(scope_id, name) orelse {
            // 函数体是名字解析的边界，笔直往外看会看穿一层函数
            if (kind == .function_body or kind == .function) return;
            continue;
        };
        const existing = symbols.symbol(found).flags;
        if (!existing.function_scoped_var and !existing.block_scoped_var) continue;
        if (!existing.block_scoped_var) return;
        const declared_in = ctx.scope.get(symbols.symbol(found).scope).kind;
        const shares_scope = switch (declared_in) {
            .global, .module, .function_body, .function, .ts_module => true,
            else => false,
        };
        if (shares_scope) return;
        const message = try tree.allocator().print(
            "Cannot initialize outer scoped variable '{s}' in the same scope as" ++
                " block scoped declaration '{s}'.",
            .{ name, name },
        );
        try report(tree, node, message, code.static_block_variable);
        return;
    }
}

fn report(tree: *ast.Tree, key: NodeIndex, message: []const u8, diagnostic_code: u16) Error!void {
    std.debug.assert(diagnostic_code != 0);
    try tree.addDiagnostic(.{
        .message = message,
        .span = tree.span(key),
        .layer = .semantic,
        .code = diagnostic_code,
    });
}
