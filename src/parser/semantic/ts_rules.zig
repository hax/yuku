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
    const implementation_name: u16 = 2389;
    const implementation_missing: u16 = 2391;
    const export_conflict: u16 = 2484;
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
                .message = "An object literal cannot have multiple properties with the same name",
                .code = code.duplicate_property,
                .grammar = true,
            });
        } else if (group.seen & accessors != 0 and bit & accessors != 0) {
            if (group.seen != accessors and group.seen != bit) {
                group.seen |= bit;
            } else {
                try pending.append(allocator, .{
                    .key = prop.key,
                    .message = "An object literal cannot have multiple get/set accessors with the same name",
                    .code = code.duplicate_accessor,
                    .grammar = true,
                });
                stopped = true;
            }
        } else {
            try pending.append(allocator, .{
                .key = prop.key,
                .message = "An object literal cannot have property and accessor with the same name",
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
                .ambient = declaredMember(tree, method, node),
                .abstract = method.abstract,
                .optional = method.optional,
            };
        },
        else => null,
    };
}

/// Whether the member was written with `declare`, which makes tsc read it as ambient and
/// expect no implementation after it. The parser reports the modifier as misplaced on a
/// method and keeps nothing else of it, so the member's own tokens are the record.
fn declaredMember(tree: *const ast.Tree, method: ast.MethodDefinition, node: NodeIndex) bool {
    const key_start: usize = tree.span(method.key).start;
    var from: usize = tree.span(node).start;
    const decorators = tree.extra(method.decorators);
    if (decorators.len > 0) from = tree.span(decorators[decorators.len - 1]).end;
    var cursor = from;
    const modifier_region = tree.source[0..key_start];
    while (std.mem.indexOfPos(u8, modifier_region, cursor, "declare")) |at| {
        cursor = at + 1;
        if (at > from and isIdentifierByte(modifier_region[at - 1])) continue;
        if (at + "declare".len < key_start and
            isIdentifierByte(modifier_region[at + "declare".len])) continue;
        return true;
    }
    return false;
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
                        "Function implementation name must be '{s}'",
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
        .message = "Function implementation is missing or not immediately following the declaration",
        .code = code.implementation_missing,
    });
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

/// Whether `byte` can stand inside a name, which decides where a modifier word ends.
fn isIdentifierByte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_' or byte == '$' or byte >= 0x80;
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
    };

    const Specifier = struct { exported: []const u8, local: []const u8, node: NodeIndex };

    /// 记下一条导出。tsc 把同名的导出并进导出表的第一个符号，只有占同一个面的声明才另立门户。
    pub fn record(
        self: *Exports,
        allocator: Allocator,
        ctx: *const Ctx,
        name: []const u8,
        node: NodeIndex,
        kind: ExportKind,
    ) Error!void {
        const gop = try self.names.getOrPut(allocator, name);
        if (!gop.found_existing) gop.value_ptr.* = .{};
        const entry = gop.value_ptr;
        switch (kind) {
            .alias => {
                entry.alias = true;
                try self.recordSpecifier(allocator, ctx, name, node);
            },
            .default_expression => {
                // `export =` 与 `export default <表达式>` 的值与任何符号都冲突
                if (!entry.declared and !entry.alias) {
                    entry.flags = entry.flags.merge(.{ .block_scoped_var = true });
                    entry.declared = true;
                }
            },
            .declaration => {
                const shape = declarationShape(ctx, node);
                if (!entry.flags.intersects(shape.excludes)) {
                    entry.flags = entry.flags.merge(shape.flags);
                    entry.declared = true;
                }
                if (shape.display) |display| entry.display = display;
            },
        }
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

fn report(tree: *ast.Tree, key: NodeIndex, message: []const u8, diagnostic_code: u16) Error!void {
    std.debug.assert(diagnostic_code != 0);
    try tree.addDiagnostic(.{
        .message = message,
        .span = tree.span(key),
        .layer = .semantic,
        .code = diagnostic_code,
    });
}
