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
    const decorator_placement: u16 = 1206;
    const duplicate_identifier: u16 = 2300;
    const parameter_initializer: u16 = 2371;
    const getter_returns: u16 = 2378;
    const only_type_as_namespace: u16 = 2702;
    const redeclared_export: u16 = 2323;
    const overload_exported: u16 = 2383;
    const overload_ambient: u16 = 2384;
    const overload_accessibility: u16 = 2385;
    const overload_optional: u16 = 2386;
    const overload_static: u16 = 2387;
    const overload_not_static: u16 = 2388;
    const implementation_name: u16 = 2389;
    const implementation_missing: u16 = 2391;
    const duplicate_implementation: u16 = 2393;
    const mixed_export: u16 = 2395;
    const merged_default: u16 = 2652;
    const namespace_before_merge: u16 = 2434;
    const import_conflict: u16 = 2440;
    const block_scoped_redeclaration: u16 = 2451;
    const static_block_variable: u16 = 2481;
    const export_conflict: u16 = 2484;
    const duplicate_default: u16 = 2528;
    const enum_merge: u16 = 2567;
    const class_implements_overloads: u16 = 2813;
    const function_merges_class: u16 = 2814;
};

pub fn checkDecorators(
    tree: *ast.Tree,
    reports: *std.ArrayList(ast.Diagnostic),
    has_parse_error: bool,
) Error!void {
    const is_ts = tree.isTs();
    if (is_ts and has_parse_error) return;
    for (tree.decorator_sites.items) |site| {
        if (is_ts and site.with_body) continue;
        if (site.context != .parameter) {
            const owner: ast.NodeData = if (site.owner == .null) .{ .empty_statement = .{} } else tree.data(site.owner);
            switch (owner) {
                .class => continue,
                .export_single_declaration => |exported| if (tree.data(exported.declaration) == .class) continue,
                .export_default_declaration => |exported| {
                    const declaration = tree.data(exported.declaration);
                    if (declaration == .class) continue;
                    if (is_ts and site.context != .file and declaration.isExpression()) continue;
                },
                // 嵌套的说明符导出先报自己的位置规则。
                .export_named_declaration, .export_all_declaration => if (is_ts and site.context == .nested) continue,
                else => {},
            }
        }
        const span = tree.span(site.first);
        // tsc 将 JS 的整段装饰器作为语法诊断；这里不回写已确定的文件级语法闸门。
        try reports.append(tree.allocator(), .{
            .span = if (is_ts) .{ .start = span.start, .end = span.start + 1 } else span,
            .message = "Decorators are not valid here.",
            .code = code.decorator_placement,
            .layer = .semantic,
            .checker_grammar = is_ts,
            .suppressible = is_ts,
        });
    }
}

/// The name a member contributes, as tsc's effective name: a number names its value, so
/// `1e3` and `1000` are one name, and a private name shares with no property name. A
/// computed name is named by the value of its expression, which this pass does not
/// resolve, so it names nothing.
const Name = union(enum) {
    text: []const u8,
    number: f64,
    private_name: []const u8,
    /// tsc 的 `default` 符号：每条 `export default` 声明都并进它，匿名函数声明只进它。
    /// 保留字 `default` 写不成声明名，不会是任何一条声明的名字。
    default_export,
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
            .default_export => hasher.update("default"),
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
            .default_export => b == .default_export,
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
///
/// `parse_error` 是整份文件有没有解析错误的那个事实，由调用方算一次传进来。
pub fn checkDuplicateProperties(
    tree: *ast.Tree,
    allocator: Allocator,
    obj: ast.ObjectExpression,
    parse_error: bool,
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
    // TS1117/1118/1119 走 tsc checker 的 `grammarError*`：整份文件只要有一条解析
    // 错误，它们一条都不报，而同一次遍历里重名标识符（TS2300，`grammar` 为假）照报。
    // 判据是发射点打上的 `grammar`，不是码 —— 同一个码可能两种语境。
    for (pending.items) |item| {
        if (item.grammar and parse_error) continue;
        try report(tree, item.key, item.message, item.code);
    }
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
        const a_start = (a.span orelse self.tree.span(a.key)).start;
        const b_start = (b.span orelse self.tree.span(b.key)).start;
        if (a_start != b_start) return a_start < b_start;
        return a.grammar and !b.grammar;
    }
};

const Pending = struct {
    key: NodeIndex,
    /// 报告的范围，缺省是锚点节点的范围
    span: ?ast.Span = null,
    message: []const u8,
    code: u16,
    /// A grammar message comes before a duplicate identifier at the same name,
    /// the order tsc sorts them in by code. 它同时是让位判据：`grammarError*`
    /// 那批规则在整份文件有解析错误时一条都不报。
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
    return allocator.print("Duplicate identifier '{s}'.", .{tree.source[span.start..span.end]});
}

/// A function declaration or method tsc counts as one declaration of an overload set.
const Overload = struct {
    /// The name node a report points at: a function's `id`, a method's `key`, or the
    /// `export default` declaration of a function that has no name.
    key: NodeIndex,
    /// The name tsc groups the declarations of a container by, or `null` when a
    /// computed key names nothing here.
    name: ?Name,
    has_body: bool,
    /// A `declare` declaration, or one in an ambient context, which tsc expects no
    /// implementation for unless a later declaration displaces it.
    ambient: bool,
    /// 声明显式或隐式导出
    exported: bool = false,
    /// 声明是 `export default`，tsc 把它也并进 `default` 符号
    default_exported: bool = false,
    /// 函数声明没有名字，只有 `export default` 能写出这种声明
    anonymous: bool = false,
    /// 方法是 `static`
    static: bool = false,
    accessibility: ast.Accessibility = .none,
    abstract: bool = false,
    optional: bool = false,
};

/// 类的静态成员和实例成员分属两张符号表。
const OverloadKey = struct { name: Name, static: bool };

const OverloadKeyContext = struct {
    pub fn hash(_: OverloadKeyContext, key: OverloadKey) u64 {
        return NameContext.hash(.{}, key.name) ^ @as(u64, @intFromBool(key.static));
    }

    pub fn eql(_: OverloadKeyContext, left: OverloadKey, right: OverloadKey) bool {
        return left.static == right.static and NameContext.eql(.{}, left.name, right.name);
    }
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
    /// 重载位比对修饰符的基准：实现位；没有实现时是第一条声明
    reference: ?OverloadPosition = null,
    /// 与基准比对的每条声明
    compared: std.ArrayList(OverloadPosition) = .empty,
};

/// A report waiting for the container to be read, so the container's diagnostics stay
/// in source order.
const OverloadReport = struct {
    start: u32,
    end: u32,
    message: []const u8,
    code: u16,

    fn lessThan(_: void, a: OverloadReport, b: OverloadReport) bool {
        if (a.start != b.start) return a.start < b.start;
        // 同一位置的多条（2383…2386 与 2391）按 tsc 的码序排
        return a.code < b.code;
    }
};

/// The statement lists of one container: one list, or a switch's case clauses, which
/// hold the declarations of one scope.
const DeclarationList = struct {
    children: []const NodeIndex,
};

/// TS2371：参数初始化器只允许出现在函数或构造器的实现里。tsc 的判据是包含它的
/// `getContainingFunction(node).body` 缺失，所以重载签名、接口、类型位置与 `declare`
/// 里的参数都算，实现位里的不算。
///
/// 初始化器有两种写法：参数自己的 `= v`，锚在参数整体；解构里的绑定元素 `{ a = 0 }`，
/// 每个元素各报一条、锚在元素的名字上。`{ a = 0 } = {}` 两处都报，参数那条在前。
pub fn checkParameterInitializer(
    tree: *ast.Tree,
    node: NodeIndex,
    pattern: NodeIndex,
    ctx: *const Ctx,
) Error!void {
    const has_body = signatureHasBody(ctx) orelse return;
    if (has_body) return;
    if (tree.data(pattern) == .assignment_pattern) {
        try tree.addDiagnostic(.{
            .span = tree.span(node),
            .message = "A parameter initializer is only allowed in a function or constructor implementation.",
            .code = code.parameter_initializer,
            .layer = .semantic,
        });
    }
    // 参数自己的初始化器已报过，解构里的元素从它的左值往下找
    const root = switch (tree.data(pattern)) {
        .assignment_pattern => |assignment| assignment.left,
        else => pattern,
    };
    try checkBindingInitializers(tree, root, false);
}

/// 语义扫描的深度预算只是安全网：parser 的 `descend` 数解析递归，而这里的 AST 层数
/// 会被 `try` 的块包装、解构默认值和 rest 放大约两倍。按 parser 深度取 4 倍留余量，
/// 再加一个绝对上限，避免调用方把 max_depth 调得过大时预算失去边界。
fn analysisDepthLimit(tree: *const ast.Tree) u32 {
    const scale: u32 = 4;
    const cap: u32 = 32_768;
    const scaled = @as(u64, tree.max_depth) * scale;
    return @intCast(@min(scaled, cap));
}

/// 码 0 的自有诊断：分析到限时留痕，不把没走到当成结论。
fn reportAnalysisLimited(
    tree: *ast.Tree,
    span: ast.Span,
    reason: []const u8,
    depth: u32,
    limit: u32,
) Error!void {
    const message = try tree.allocator().print(
        "Semantic analysis is limited: {s} at nesting depth {d} exceeds the maximum depth of {d}.",
        .{ reason, depth, limit },
    );
    try tree.addDiagnostic(.{
        .span = span,
        .message = message,
        .layer = .semantic,
        .code = 0,
    });
}

/// 解构模式里带初始化器的绑定元素。深度预算按 parser 深度校准；显式栈避免
/// 预算调高后递归爆栈，命中预算时发诊断而不是静默丢掉更深的分支。
fn checkBindingInitializers(tree: *ast.Tree, root: NodeIndex, renamed: bool) Error!void {
    // 普通标识符参数不进入模式树，直接返回，避免每次参数表都分配遍历栈
    switch (tree.data(root)) {
        .assignment_pattern, .object_pattern, .array_pattern, .binding_rest_element => {},
        else => return,
    }
    const allocator = tree.allocator();
    const limit = analysisDepthLimit(tree);
    const Entry = struct { node: NodeIndex, renamed: bool, depth: u32 };
    var stack: std.ArrayList(Entry) = .empty;
    defer stack.deinit(allocator);
    try stack.append(allocator, .{ .node = root, .renamed = renamed, .depth = 0 });
    var limited = false;
    while (stack.pop()) |entry| {
        if (entry.depth > limit) {
            if (!limited) {
                limited = true;
                try reportAnalysisLimited(
                    tree,
                    tree.span(entry.node),
                    "the binding pattern",
                    entry.depth,
                    limit,
                );
            }
            continue;
        }
        const pattern = entry.node;
        switch (tree.data(pattern)) {
            .assignment_pattern => |assignment| {
                // 签名里重命名绑定到标识符的元素，tsc 报 TS2842（`unused renaming`）后早退，
                // 2371 让位；名字是解构模式的元素没有这条，照报。本仓不建模 2842。
                const shadowed = entry.renamed and tree.data(assignment.left) == .binding_identifier;
                if (!shadowed) {
                    try tree.addDiagnostic(.{
                        .span = nameSpan(tree, assignment.left),
                        .message = "A parameter initializer is only allowed in a function or constructor implementation.",
                        .code = code.parameter_initializer,
                        .layer = .semantic,
                    });
                }
                try stack.append(allocator, .{ .node = assignment.left, .renamed = false, .depth = entry.depth + 1 });
            },
            .object_pattern => |object| {
                if (object.rest != .null) {
                    try stack.append(allocator, .{ .node = object.rest, .renamed = false, .depth = entry.depth + 1 });
                }
                const properties = tree.extra(object.properties);
                var index = properties.len;
                while (index > 0) {
                    index -= 1;
                    const binding = tree.data(properties[index]).binding_property;
                    try stack.append(allocator, .{
                        .node = binding.value,
                        .renamed = !binding.shorthand,
                        .depth = entry.depth + 1,
                    });
                }
            },
            .array_pattern => |array| {
                if (array.rest != .null) {
                    try stack.append(allocator, .{ .node = array.rest, .renamed = false, .depth = entry.depth + 1 });
                }
                const elements = tree.extra(array.elements);
                var index = elements.len;
                while (index > 0) {
                    index -= 1;
                    if (elements[index] == .null) continue;
                    try stack.append(allocator, .{ .node = elements[index], .renamed = false, .depth = entry.depth + 1 });
                }
            },
            .binding_rest_element => |rest| try stack.append(allocator, .{
                .node = rest.argument,
                .renamed = false,
                .depth = entry.depth + 1,
            }),
            else => {},
        }
    }
}

/// TS2378：getter 必须返回值。tsc 判的是 CFA 的两条事实——函数体末尾可达（`HasImplicitReturn`）
/// 且整段没有任何 `return`（`return;` 也算 `HasExplicitReturn`）。走不到末尾的 `throw` 与
/// 常真死循环因此不报；`if (c) return;` 这类只走了一条路的也算有 return，同样不报。
pub fn checkAccessorReturns(
    tree: *ast.Tree,
    key: NodeIndex,
    computed: bool,
    value: NodeIndex,
) Error!void {
    const func = switch (tree.data(value)) {
        .function => |func| func,
        else => return,
    };
    if (func.body == .null) return;
    const limit = analysisDepthLimit(tree);
    const fold = try foldGetterBody(tree, tree.allocator(), func.body, limit);
    if (fold.limited_depth) |depth| {
        try reportAnalysisLimited(
            tree,
            accessorNameSpan(tree, key, computed),
            "the getter body",
            depth,
            limit,
        );
        return;
    }
    if (fold.facts.returns == .yes) return;
    if (fold.facts.completes != .yes) return;
    try tree.addDiagnostic(.{
        .span = accessorNameSpan(tree, key, computed),
        .message = "A 'get' accessor must return a value.",
        .code = code.getter_returns,
        .layer = .semantic,
    });
}

/// tsc 锚在 `node.name` 上：非计算键就是键节点自己的范围，计算键是整个 `[expr]`。
/// 解析器只留下括号里的表达式，括号是记号、位置没进 AST；括号与键之间只可能隔着
/// trivia，按这一点把它找回来（同 `defaultKeywordSpan`）。找不到就退回键节点本身，
/// 不会比没有这段更差。让 parser 记下括号位置要动 `parsePropertyKey` 的四个调用点和
/// 四个 AST 结构、还有 FFI 的 transfer schema，为一个 span 不值。
fn accessorNameSpan(tree: *const ast.Tree, key: NodeIndex, computed: bool) ast.Span {
    const inner = tree.span(key);
    if (!computed) return inner;
    const start = bracketBefore(tree, inner.start) orelse return inner;
    const end = bracketAfter(tree, inner.end) orelse return inner;
    return .{ .start = start, .end = end };
}

fn bracketBefore(tree: *const ast.Tree, at: u32) ?u32 {
    const source = tree.source;
    var index = at;
    while (index > 0) {
        if (commentAt(tree, index - 1)) |comment| {
            index = comment.start;
            continue;
        }
        const byte = source[index - 1];
        // 括号与键之间只有 trivia：多字节字符要么是注释（上面已按注释表跳到开头），
        // 要么是非 ASCII 空白，所以整字节跳过是安全的
        if (std.ascii.isWhitespace(byte) or byte >= 0x80) {
            index -= 1;
            continue;
        }
        break;
    }
    if (index == 0 or source[index - 1] != '[') return null;
    return index - 1;
}

fn bracketAfter(tree: *const ast.Tree, at: u32) ?u32 {
    const source = tree.source;
    var index = at;
    while (index < source.len) {
        if (commentAt(tree, index)) |comment| {
            index = comment.end;
            continue;
        }
        const byte = source[index];
        if (std.ascii.isWhitespace(byte) or byte >= 0x80) {
            index += 1;
            continue;
        }
        break;
    }
    if (index == source.len or source[index] != ']') return null;
    return index + 1;
}

/// 位置所在的注释。注释与记号不重叠，按起点升序，可以二分。括号回扫依赖这张表：
/// `parse` 缺省收集注释，括号之间夹着注释也能定位；调用方把 `CommentMode` 关成
/// `.none` 时表是空的，夹了注释的括号会定位不到而退回键节点本身。
fn commentAt(tree: *const ast.Tree, pos: u32) ?ast.Span {
    const comments = tree.comments;
    var low: usize = 0;
    var high: usize = comments.len;
    while (low < high) {
        const mid = low + (high - low) / 2;
        if (comments[mid].span.start <= pos) low = mid + 1 else high = mid;
    }
    if (low == 0) return null;
    const span = comments[low - 1].span;
    if (pos < span.end) return span;
    return null;
}

/// 最近的函数位有没有 body。参数只落在函数与各种签名上，两者都不会再嵌套。
fn signatureHasBody(ctx: *const Ctx) ?bool {
    var iter = ctx.path.ancestors();
    _ = iter.next(); // 参数自己
    while (iter.next()) |ancestor| {
        switch (ctx.tree.data(ancestor)) {
            .function => |func| return func.body != .null,
            .arrow_function_expression => return true,
            .method_definition => |method| return ctx.tree.data(method.value).function.body != .null,
            .ts_method_signature,
            .ts_call_signature_declaration,
            .ts_construct_signature_declaration,
            .ts_index_signature,
            .ts_function_type,
            .ts_constructor_type,
            => return false,
            else => {},
        }
    }
    return null;
}

/// getter 的三条扫描共用一次后序折叠：`completes` 是 mayCompleteNormally，
/// `breaks_here` 是 hasOwnBreak，`returns` 是 hasOwnReturn。三值允许到限时传播未知，
/// 不把没检查完的分支当成已证明。
const GetterLimit = enum { yes, no, limited };

const GetterFacts = struct {
    completes: GetterLimit = .yes,
    breaks_here: GetterLimit = .no,
    returns: GetterLimit = .no,
};

fn getterOr(a: GetterLimit, b: GetterLimit) GetterLimit {
    if (a == .yes or b == .yes) return .yes;
    if (a == .limited or b == .limited) return .limited;
    return .no;
}

fn getterAnd(a: GetterLimit, b: GetterLimit) GetterLimit {
    if (a == .no or b == .no) return .no;
    if (a == .limited or b == .limited) return .limited;
    return .yes;
}

fn getterNot(a: GetterLimit) GetterLimit {
    return switch (a) {
        .yes => .no,
        .no => .yes,
        .limited => .limited,
    };
}

const GetterFold = struct {
    facts: GetterFacts,
    limited_depth: ?u32 = null,
};

const GetterTask = union(enum) {
    visit: struct { node: NodeIndex, depth: u32 },
    finish: struct { node: NodeIndex, children: u32 },
};

/// 显式栈后序遍历 getter 体，三条判定在同一个 AST 边界里折叠。按校准后的 AST 深度
/// 预算检查：超过时留下受限事实与首次超限深度，由调用方发诊断，不静默截断。
fn foldGetterBody(
    tree: *const ast.Tree,
    allocator: Allocator,
    root: NodeIndex,
    limit: u32,
) Error!GetterFold {
    var tasks: std.ArrayList(GetterTask) = .empty;
    defer tasks.deinit(allocator);
    var values: std.ArrayList(GetterFacts) = .empty;
    defer values.deinit(allocator);
    var limited_depth: ?u32 = null;
    try tasks.append(allocator, .{ .visit = .{ .node = root, .depth = 0 } });
    while (tasks.pop()) |task| {
        switch (task) {
            .visit => |visit| {
                if (visit.depth > limit) {
                    if (limited_depth == null) limited_depth = visit.depth;
                    try values.append(allocator, .{
                        .completes = .limited,
                        .breaks_here = .limited,
                        .returns = .limited,
                    });
                    continue;
                }
                const node = visit.node;
                const child_depth = visit.depth + 1;
                switch (tree.data(node)) {
                    .throw_statement => try values.append(allocator, .{ .completes = .no }),
                    .return_statement => try values.append(allocator, .{ .completes = .no, .returns = .yes }),
                    .break_statement => try values.append(allocator, .{ .completes = .no, .breaks_here = .yes }),
                    .continue_statement => try values.append(allocator, .{ .completes = .no }),
                    .block_statement => |block| {
                        const statements = tree.extra(block.body);
                        try tasks.append(allocator, .{ .finish = .{ .node = node, .children = @intCast(statements.len) } });
                        try pushGetterStatements(&tasks, allocator, statements, child_depth);
                    },
                    .function_body => |body| {
                        const statements = tree.extra(body.body);
                        try tasks.append(allocator, .{ .finish = .{ .node = node, .children = @intCast(statements.len) } });
                        try pushGetterStatements(&tasks, allocator, statements, child_depth);
                    },
                    .if_statement => |iff| {
                        const children: u32 = if (iff.alternate != .null) 2 else 1;
                        try tasks.append(allocator, .{ .finish = .{ .node = node, .children = children } });
                        if (iff.alternate != .null) {
                            try tasks.append(allocator, .{ .visit = .{ .node = iff.alternate, .depth = child_depth } });
                        }
                        try tasks.append(allocator, .{ .visit = .{ .node = iff.consequent, .depth = child_depth } });
                    },
                    .try_statement => |t| {
                        const children: u32 = @as(u32, 1) +
                            @as(u32, @intFromBool(t.handler != .null)) +
                            @as(u32, @intFromBool(t.finalizer != .null));
                        try tasks.append(allocator, .{ .finish = .{ .node = node, .children = children } });
                        if (t.finalizer != .null) {
                            try tasks.append(allocator, .{ .visit = .{ .node = t.finalizer, .depth = child_depth } });
                        }
                        if (t.handler != .null) {
                            const body = tree.data(t.handler).catch_clause.body;
                            try tasks.append(allocator, .{ .visit = .{ .node = body, .depth = child_depth } });
                        }
                        try tasks.append(allocator, .{ .visit = .{ .node = t.block, .depth = child_depth } });
                    },
                    .switch_statement => |s| {
                        const cases = tree.extra(s.cases);
                        var total: usize = 0;
                        for (cases) |case_node| {
                            total += tree.extra(tree.data(case_node).switch_case.consequent).len;
                        }
                        try tasks.append(allocator, .{ .finish = .{ .node = node, .children = @intCast(total) } });
                        var case_index = cases.len;
                        while (case_index > 0) {
                            case_index -= 1;
                            const statements = tree.extra(tree.data(cases[case_index]).switch_case.consequent);
                            try pushGetterStatements(&tasks, allocator, statements, child_depth);
                        }
                    },
                    .while_statement => |stmt| try pushGetterSingle(&tasks, allocator, node, stmt.body, child_depth),
                    .do_while_statement => |stmt| try pushGetterSingle(&tasks, allocator, node, stmt.body, child_depth),
                    .for_statement => |stmt| try pushGetterSingle(&tasks, allocator, node, stmt.body, child_depth),
                    .for_in_statement => |stmt| try pushGetterSingle(&tasks, allocator, node, stmt.body, child_depth),
                    .for_of_statement => |stmt| try pushGetterSingle(&tasks, allocator, node, stmt.body, child_depth),
                    .labeled_statement => |stmt| try pushGetterSingle(&tasks, allocator, node, stmt.body, child_depth),
                    .with_statement => |stmt| try pushGetterSingle(&tasks, allocator, node, stmt.body, child_depth),
                    // 嵌套函数与类体是另一处函数，三条判定都到此为止
                    .function, .class, .arrow_function_expression, .static_block => try values.append(allocator, .{}),
                    // 语句树之外的构造（表达式、声明等）都算正常结束
                    else => try values.append(allocator, .{}),
                }
            },
            .finish => |finish| {
                const start = values.items.len - finish.children;
                const kids = values.items[start..];
                const facts = finishGetterFacts(tree, finish.node, kids);
                values.shrinkRetainingCapacity(start);
                try values.append(allocator, facts);
            },
        }
    }
    std.debug.assert(values.items.len == 1);
    return .{ .facts = values.items[0], .limited_depth = limited_depth };
}

fn pushGetterStatements(
    tasks: *std.ArrayList(GetterTask),
    allocator: Allocator,
    statements: []const NodeIndex,
    depth: u32,
) Error!void {
    var index = statements.len;
    while (index > 0) {
        index -= 1;
        try tasks.append(allocator, .{ .visit = .{ .node = statements[index], .depth = depth } });
    }
}

fn pushGetterSingle(
    tasks: *std.ArrayList(GetterTask),
    allocator: Allocator,
    node: NodeIndex,
    body: NodeIndex,
    depth: u32,
) Error!void {
    try tasks.append(allocator, .{ .finish = .{ .node = node, .children = 1 } });
    try tasks.append(allocator, .{ .visit = .{ .node = body, .depth = depth } });
}

fn foldGetterStatements(kids: []const GetterFacts) GetterFacts {
    var completes: GetterLimit = .yes;
    var breaks_here: GetterLimit = .no;
    var returns: GetterLimit = .no;
    for (kids) |kid| {
        completes = getterAnd(completes, kid.completes);
        breaks_here = getterOr(breaks_here, kid.breaks_here);
        returns = getterOr(returns, kid.returns);
    }
    return .{ .completes = completes, .breaks_here = breaks_here, .returns = returns };
}

fn finishGetterFacts(tree: *const ast.Tree, node: NodeIndex, kids: []const GetterFacts) GetterFacts {
    switch (tree.data(node)) {
        .block_statement, .function_body => return foldGetterStatements(kids),
        .if_statement => {
            const consequent = kids[0];
            if (kids.len == 1) {
                return .{
                    .completes = .yes,
                    .breaks_here = consequent.breaks_here,
                    .returns = consequent.returns,
                };
            }
            const alternate = kids[1];
            return .{
                .completes = getterOr(consequent.completes, alternate.completes),
                .breaks_here = getterOr(consequent.breaks_here, alternate.breaks_here),
                .returns = getterOr(consequent.returns, alternate.returns),
            };
        },
        .try_statement => |t| {
            var index: usize = 0;
            const block = kids[index];
            index += 1;
            var completes = block.completes;
            var breaks_here = block.breaks_here;
            var returns = block.returns;
            if (t.handler != .null) {
                const handler = kids[index];
                index += 1;
                completes = getterOr(completes, handler.completes);
                breaks_here = getterOr(breaks_here, handler.breaks_here);
                returns = getterOr(returns, handler.returns);
            }
            // finally 走不完时整条 try 都走不完
            if (t.finalizer != .null) {
                const finalizer = kids[index];
                index += 1;
                completes = getterAnd(completes, finalizer.completes);
                breaks_here = getterOr(breaks_here, finalizer.breaks_here);
                returns = getterOr(returns, finalizer.returns);
            }
            std.debug.assert(index == kids.len);
            return .{ .completes = completes, .breaks_here = breaks_here, .returns = returns };
        },
        .switch_statement => |s| {
            const cases = tree.extra(s.cases);
            var has_default = false;
            var every_clause_ends: GetterLimit = .yes;
            var next_ends: GetterLimit = .no;
            var any_break: GetterLimit = .no;
            var returns: GetterLimit = .no;
            var offset: usize = kids.len;
            var case_index: usize = cases.len;
            while (case_index > 0) {
                case_index -= 1;
                const case = tree.data(cases[case_index]).switch_case;
                if (case.@"test" == .null) has_default = true;
                const consequent = tree.extra(case.consequent);
                offset -= consequent.len;
                const clause_kids = kids[offset..][0..consequent.len];
                var clause_completes: GetterLimit = .yes;
                var clause_breaks: GetterLimit = .no;
                for (clause_kids) |kid| {
                    clause_completes = getterAnd(clause_completes, kid.completes);
                    clause_breaks = getterOr(clause_breaks, kid.breaks_here);
                    returns = getterOr(returns, kid.returns);
                }
                // 空的 clause 是贯穿，它能不能走完取决于后面接住它的那条
                const ends = getterOr(getterNot(clause_completes), next_ends);
                every_clause_ends = getterAnd(every_clause_ends, ends);
                next_ends = ends;
                any_break = getterOr(any_break, clause_breaks);
            }
            std.debug.assert(offset == 0);
            const completes = if (!has_default)
                .yes
            else
                getterOr(getterNot(every_clause_ends), any_break);
            return .{ .completes = completes, .breaks_here = .no, .returns = returns };
        },
        .while_statement => |stmt| return loopGetterFacts(tree, stmt.@"test", kids[0]),
        .do_while_statement => |stmt| return loopGetterFacts(tree, stmt.@"test", kids[0]),
        .for_statement => |stmt| return loopGetterFacts(tree, stmt.@"test", kids[0]),
        .for_in_statement, .for_of_statement => {
            const body = kids[0];
            return .{
                .completes = body.breaks_here,
                .breaks_here = .no,
                .returns = body.returns,
            };
        },
        // 标签体里的 `break` 能跳出去，标签之后照样接着走
        .labeled_statement => {
            const body = kids[0];
            return .{
                .completes = getterOr(body.completes, body.breaks_here),
                .breaks_here = body.breaks_here,
                .returns = body.returns,
            };
        },
        .with_statement => return kids[0],
        else => unreachable,
    }
}

/// 循环末尾可达：非常真的循环总能退出，常真的只有体内有出口才算。
fn loopGetterFacts(tree: *const ast.Tree, condition: NodeIndex, body: GetterFacts) GetterFacts {
    return .{
        .completes = if (isAlwaysTrueTest(tree, condition)) body.breaks_here else .yes,
        .breaks_here = .no,
        .returns = body.returns,
    };
}

fn isAlwaysTrueTest(tree: *const ast.Tree, condition: NodeIndex) bool {
    if (condition == .null) return true;
    return switch (tree.data(condition)) {
        .boolean_literal => |literal| literal.value,
        .numeric_literal => |literal| literal.value(tree) != 0,
        else => false,
    };
}

/// The overload rules of the children of one container: a statement list or a class body.
pub fn checkOverloads(
    tree: *ast.Tree,
    allocator: Allocator,
    ctx: *const Ctx,
    children: []const NodeIndex,
) Error!void {
    const lists = [_]DeclarationList{.{ .children = children }};
    try checkContainer(tree, allocator, ctx, &lists, false);
}

/// 接口体与类型字面量的重载规则：成员都是签名，tsc 把它们当 ambient 处理——没有实现位
/// 可缺（2391），只在修饰符与可选性上互相比对。
pub fn checkSignatureOverloads(
    tree: *ast.Tree,
    allocator: Allocator,
    ctx: *const Ctx,
    children: []const NodeIndex,
) Error!void {
    const lists = [_]DeclarationList{.{ .children = children }};
    try checkContainer(tree, allocator, ctx, &lists, true);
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
    try checkContainer(tree, allocator, ctx, lists.items, false);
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
    signature_container: bool,
) Error!void {
    // tsc 的 binder 不进入 `with` 的 body，那里的重载规则（TS2391）不报
    if (insideWithBody(tree, ctx, lists)) return;
    // a container of no overload set, or of one implementation, reports nothing
    var declarations: u32 = 0;
    var bodyless = false;
    var single: ?Overload = null;
    // 一次读完整张子表，class 名字进一张按名字建的表：合并判定（TS2813/2814）只对真有
    // 同名函数的名字做，两边各扫一遍，不出现 class × 子表的交叉
    var classes: std.HashMapUnmanaged(Name, ClassMerge, NameContext, std.hash_map.default_max_load_percentage) = .empty;
    defer classes.deinit(allocator);
    for (lists) |list| for (list.children) |child| {
        if (classDeclarationOf(tree, child)) |class| {
            try recordClass(allocator, &classes, class);
            continue;
        }
        const declaration = overloadOf(tree, child) orelse continue;
        declarations += 1;
        bodyless = bodyless or !declaration.has_body;
        single = declaration;
    };
    if (declarations == 0) return;
    // 只有一条实现位时才早退；它与某条 class 同名时仍是一个合并体
    if (declarations == 1 and !bodyless and !mergesWithClass(single.?, &classes)) return;

    // 接口体与类型字面量的成员被 tsc 一律当 ambient（`inAmbientContextOrInterface`）
    const ambient = signature_container or ambientContext(ctx);
    const implicitly_exported = ambient and overloadExportContext(ctx);
    var groups: std.HashMapUnmanaged(OverloadKey, OverloadGroup, OverloadKeyContext, std.hash_map.default_max_load_percentage) = .empty;
    defer {
        var values = groups.valueIterator();
        while (values.next()) |group| group.compared.deinit(allocator);
        groups.deinit(allocator);
    }
    var reports: std.ArrayList(OverloadReport) = .empty;
    defer reports.deinit(allocator);
    // 静态修饰符的重载一致性（TS2387/2388）只在类体里成立
    const in_class_body = if (ctx.path.ancestor(0)) |container| tree.data(container) == .class_body else false;
    var static_states: std.HashMapUnmanaged(Name, StaticState, NameContext, std.hash_map.default_max_load_percentage) = .empty;
    defer static_states.deinit(allocator);

    for (lists, 0..) |list, list_index| {
        for (list.children, 0..) |child, item_index| {
            var declaration = overloadOf(tree, child) orelse continue;
            declaration.exported = isExportedChild(tree, child) or
                (implicitly_exported and !declaration.ambient);
            declaration.ambient = declaration.ambient or ambient;
            if (in_class_body) try queueStaticMismatches(tree, allocator, &reports, &static_states, declaration);

            // `export default` 的声明 tsc 记在 `default` 符号上；具名的一条同时进它自己的符号
            var names: [2]Name = undefined;
            var name_count: usize = 0;
            if (declaration.name) |name| {
                names[0] = name;
                name_count = 1;
            }
            if (declaration.default_exported) {
                names[name_count] = .default_export;
                name_count += 1;
            }
            // 计算键的成员名字未建模，不进任何组
            if (name_count == 0) continue;

            for (names[0..name_count]) |name| {
                const entry = try groups.getOrPut(allocator, .{ .name = name, .static = declaration.static });
                if (!entry.found_existing) entry.value_ptr.* = .{};
                const group = entry.value_ptr;
                const position: OverloadPosition = .{
                    .list = @intCast(list_index),
                    .item = @intCast(item_index),
                    .declaration = declaration,
                };

                // 实现位是修饰符比对的基准；没有实现时第一条声明当基准
                if (group.reference == null or declaration.has_body) group.reference = position;
                try group.compared.append(allocator, position);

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
    }

    var groups_it = groups.iterator();
    while (groups_it.next()) |entry| {
        const group = entry.value_ptr;
        if (tree.isTs() and tree.data(ctx.path.ancestor(0).?) != .class_body) {
            try queueDuplicateImplementations(tree, allocator, &reports, group);
        }
        try queueFlagMismatches(tree, allocator, &reports, group);
        const last = group.last_non_ambient orelse continue;
        if (last.declaration.has_body or last.declaration.abstract or last.declaration.optional) continue;
        try queueImplementationExpected(tree, allocator, &reports, lists, last);
    }
    if (classes.count() != 0) try queueClassMerges(tree, allocator, &reports, &groups, &classes, ambient);

    std.mem.sort(OverloadReport, reports.items, {}, OverloadReport.lessThan);
    for (reports.items, 0..) |entry, index| {
        // 一条 `export default` 声明被 `default` 与它自己的符号各判一次，同一处同一码
        // 同一句只留一条，与 tsc 的诊断集合一致
        if (index > 0) {
            const previous = reports.items[index - 1];
            if (previous.start == entry.start and previous.end == entry.end and
                previous.code == entry.code and
                std.mem.eql(u8, previous.message, entry.message)) continue;
        }
        try reportSpan(
            tree,
            .{ .start = entry.start, .end = entry.end },
            entry.message,
            entry.code,
        );
    }
}

/// 静态修饰符一致性（TS2387/2388）看的是同名字符号里相邻的两条声明：tsc 从第一条
/// 签名往下走，遇到实现位就停，所以实现位之后的声明不再比。
const StaticState = struct {
    /// 上一条声明的 static
    previous: bool,
    /// 这个名字已经有实现位
    stopped: bool = false,
};

/// TS2387/2388：重载集合里一条声明的 static 与它前一条不同。报在后一条上，锚它的名字。
fn queueStaticMismatches(
    tree: *const ast.Tree,
    allocator: Allocator,
    reports: *std.ArrayList(OverloadReport),
    states: *std.HashMapUnmanaged(Name, StaticState, NameContext, std.hash_map.default_max_load_percentage),
    declaration: Overload,
) Error!void {
    // ambient 里的重载不查这条：`declare class` 的两条签名 tsc 一条都不报
    if (declaration.ambient) return;
    const name = declaration.name orelse return;
    const entry = try states.getOrPut(allocator, name);
    if (!entry.found_existing) {
        entry.value_ptr.* = .{ .previous = declaration.static };
        if (declaration.has_body) entry.value_ptr.stopped = true;
        return;
    }
    const state = entry.value_ptr;
    if (state.stopped) return;
    if (state.previous != declaration.static) {
        const span = anchorOf(tree, declaration);
        const is_static = declaration.static;
        try reports.append(allocator, .{
            .start = span.start,
            .end = span.end,
            .message = if (is_static)
                "Function overload must not be static."
            else
                "Function overload must be static.",
            .code = if (is_static) code.overload_not_static else code.overload_static,
        });
    }
    state.previous = declaration.static;
    if (declaration.has_body) state.stopped = true;
}

/// 容器里的一条 class 声明，TS2813/2814 拿它与同名函数合并体比对。
const ClassDeclaration = struct {
    /// 参与合并的名字：类自己的名字，`export default` 的类另有 `default` 符号
    names: [2]Name,
    name_count: u8,
    /// 报 TS2813 时打印的名字
    display: []const u8,
    /// 报 TS2813 的锚：具名类锚名字，匿名的默认导出锚 `export` 关键字
    span: ast.Span,
    /// 类自己写了 `declare`
    declare: bool,
    /// 外面那层导出：具名导出把这个类导到它自己的名字上，默认导出导到 `default` 上
    export_kind: ClassExport,
};

const ClassExport = enum { none, named, default };

/// 这个类的这个名字是否就是它被导出的名字。
fn classExportsName(class: ClassDeclaration, name: Name) bool {
    return switch (class.export_kind) {
        .none => false,
        .named => class.name_count != 0 and NameContext.eql(.{}, class.names[0], name),
        .default => class.name_count != 0 and
            NameContext.eql(.{}, class.names[class.name_count - 1], name) and
            name == .default_export,
    };
}

/// 容器子节点贡献的 class 声明，或 `null`。
fn classDeclarationOf(tree: *const ast.Tree, child: NodeIndex) ?ClassDeclaration {
    var node = child;
    var default_exported = false;
    switch (tree.data(child)) {
        .export_single_declaration => |decl| node = decl.declaration,
        .export_default_declaration => |decl| {
            node = decl.declaration;
            default_exported = true;
        },
        else => {},
    }
    const class = switch (tree.data(node)) {
        .class => |class| class,
        else => return null,
    };
    if (class.type != .class_declaration) return null;
    // 匿名的默认导出没有名字可锚，tsc 锚这条声明的 `export` 关键字
    const export_start = tree.span(child).start;
    var out: ClassDeclaration = .{
        .names = undefined,
        .name_count = 0,
        .display = "default",
        .span = .{ .start = export_start, .end = export_start + @as(u32, "export".len) },
        .declare = class.declare,
        .export_kind = if (default_exported)
            .default
        else if (tree.data(child) == .export_single_declaration)
            .named
        else
            .none,
    };
    if (class.id != .null) {
        const id = tree.span(class.id);
        out.display = tree.source[id.start..id.end];
        out.span = id;
        out.names[out.name_count] = .{ .text = tree.string(tree.data(class.id).binding_identifier.name) };
        out.name_count += 1;
    }
    if (default_exported) {
        out.names[out.name_count] = .default_export;
        out.name_count += 1;
    }
    // 既没名字又不是默认导出的类没有符号可合并
    if (out.name_count == 0) return null;
    return out;
}

/// 一个名字上的 class 合并判据；同名只留最早的那条 class 当报告锚。
const ClassMerge = struct {
    declaration: ClassDeclaration,
    /// 这个名下有没写 `declare` 的 class（容器自己的 ambient 在报告时再算）
    real: bool = false,
};

fn recordClass(
    allocator: Allocator,
    classes: *std.HashMapUnmanaged(Name, ClassMerge, NameContext, std.hash_map.default_max_load_percentage),
    class: ClassDeclaration,
) Error!void {
    for (class.names[0..class.name_count]) |name| {
        const entry = try classes.getOrPut(allocator, name);
        if (!entry.found_existing) entry.value_ptr.* = .{ .declaration = class };
        if (!class.declare) entry.value_ptr.real = true;
    }
}

/// 一条函数声明是否与某条 class 同名：tsc 把两者并进同一个符号。
fn mergesWithClass(
    declaration: Overload,
    classes: *const std.HashMapUnmanaged(Name, ClassMerge, NameContext, std.hash_map.default_max_load_percentage),
) bool {
    if (declaration.name) |name| {
        if (classes.contains(name)) return true;
    }
    return declaration.default_exported and classes.contains(.default_export);
}

/// TS2813/2814：函数与同名 class 并进同一个符号。class 不是 ambient 时 tsc 两条都报：
/// 每条函数声明一条 2814，同名的第一条 class 一条 2813（打印那个符号的名字）。
///
/// 判定只走名字表：每个名字一次，查完 groups 里有没有同名函数就结束。
fn queueClassMerges(
    tree: *const ast.Tree,
    allocator: Allocator,
    reports: *std.ArrayList(OverloadReport),
    groups: *const std.HashMapUnmanaged(OverloadKey, OverloadGroup, OverloadKeyContext, std.hash_map.default_max_load_percentage),
    classes: *const std.HashMapUnmanaged(Name, ClassMerge, NameContext, std.hash_map.default_max_load_percentage),
    ambient: bool,
) Error!void {
    // 整张容器在 ambient 里时两边都不算合并失败
    if (ambient) return;
    var entries = classes.iterator();
    while (entries.next()) |entry| {
        const name = entry.key_ptr.*;
        const merge = entry.value_ptr.*;
        if (!merge.real) continue;
        const group = groups.get(.{ .name = name, .static = false }) orelse continue;
        // class 不在这个符号名下（本地，或只作 `default` 导出），而函数导出了它：
        // tsc 只报导出混用（TS2395 / TS2652），class 合并这两条不报
        if (!classExportsName(merge.declaration, name)) {
            var exported = false;
            for (group.compared.items) |position| {
                exported = exported or position.declaration.exported;
            }
            if (exported) continue;
        }
        const message = "Function with bodies can only merge with classes that are ambient.";
        for (group.compared.items) |position| {
            const span = anchorOf(tree, position.declaration);
            try reports.append(allocator, .{
                .start = span.start,
                .end = span.end,
                .message = message,
                .code = code.function_merges_class,
            });
        }
        try reports.append(allocator, .{
            .start = merge.declaration.span.start,
            .end = merge.declaration.span.end,
            .message = try allocator.print(
                "Class declaration cannot implement overload list for '{s}'.",
                .{merge.declaration.display},
            ),
            .code = code.class_implements_overloads,
        });
    }
}

fn queueDuplicateImplementations(
    tree: *const ast.Tree,
    allocator: Allocator,
    reports: *std.ArrayList(OverloadReport),
    group: *const OverloadGroup,
) Error!void {
    var bodies: u32 = 0;
    for (group.compared.items) |position| bodies += @intFromBool(position.declaration.has_body);
    if (bodies < 2) return;
    for (group.compared.items) |position| {
        const declaration = position.declaration;
        const span = anchorOf(tree, declaration);
        try reports.append(allocator, .{
            .start = span.start,
            .end = span.end,
            .message = "Duplicate function implementation.",
            .code = code.duplicate_implementation,
        });
    }
}

/// 报告锚：具名声明锚名字，匿名默认导出锚这条声明的 `export` 关键字。
fn anchorOf(tree: *const ast.Tree, declaration: Overload) ast.Span {
    const span = tree.span(declaration.key);
    if (!declaration.anonymous) return span;
    return .{ .start = span.start, .end = span.start + @as(u32, "export".len) };
}

/// 2389 打印的实现名：匿名默认导出的名字在 tsc 里是缺失的名字，它印成 `(Missing)`。
fn expectedNameOf(tree: *const ast.Tree, declaration: Overload) []const u8 {
    if (declaration.anonymous) return "(Missing)";
    return overloadNameText(tree, declaration.key);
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
                .anonymous = func.id == .null,
            };
        },
        .export_single_declaration => |decl| overloadOf(tree, decl.declaration),
        .export_default_declaration => |decl| blk: {
            var overload = overloadOf(tree, decl.declaration) orelse break :blk null;
            overload.default_exported = true;
            // 匿名函数的声明里没有名字节点，报告锚这条声明的 `export` 关键字
            if (overload.anonymous) overload.key = node;
            break :blk overload;
        },
        // 接口与类型字面量的方法签名 tsc 与类方法进同一组重载判定；它没有实现位，
        // 所在容器由 `checkSignatureOverloads` 标成 ambient
        .ts_method_signature => |method| blk: {
            if (method.kind != .method) break :blk null;
            break :blk .{
                .key = method.key,
                .name = if (method.computed) null else nameOfKey(tree, method.key),
                .has_body = false,
                .ambient = true,
                .optional = method.optional,
            };
        },
        .method_definition => |method| blk: {
            if (method.kind != .method) break :blk null;
            const func = tree.data(method.value).function;
            break :blk .{
                .key = method.key,
                .name = if (method.computed) null else nameOfKey(tree, method.key),
                .has_body = func.body != .null,
                .ambient = method.declare,
                .static = method.static,
                .accessibility = method.accessibility,
                .abstract = method.abstract,
                .optional = method.optional,
            };
        },
        else => null,
    };
}

/// 重载只在直接所属的导出容器里继承 binder 记下的隐式导出；global 增强例外。
fn overloadExportContext(ctx: *const Ctx) bool {
    const container = ctx.path.ancestor(0) orelse return false;
    switch (ctx.tree.data(container)) {
        .program => {},
        .ts_module_block => {
            const parent = ctx.path.parent() orelse return false;
            if (ctx.tree.data(parent) == .ts_global_declaration) return false;
        },
        else => return false,
    }
    const exports = ctx.symbols.export_contexts.items;
    const index = @backingInt(ctx.scope.current);
    return index < exports.len and exports[index];
}

/// Whether the container child is an exported declaration, as tsc's modifier flags record it.
fn isExportedChild(tree: *const ast.Tree, child: NodeIndex) bool {
    return switch (tree.data(child)) {
        .export_single_declaration, .export_default_declaration => true,
        else => false,
    };
}

/// The overload modifiers tsc requires every declaration of a name to agree on: an overload set
/// whose signatures differ in `export`, `declare`, accessibility, or optionality is reported at
/// each declaration that differs from the implementation (or, without one, from the first
/// declaration). tsc reports one of the first two per declaration, both of the last two.
fn queueFlagMismatches(
    tree: *const ast.Tree,
    allocator: Allocator,
    reports: *std.ArrayList(OverloadReport),
    group: *const OverloadGroup,
) Error!void {
    const reference = group.reference orelse return;
    // 全组都是实现位时 tsc 走的是重复实现（2393），不比修饰符
    var signature = false;
    for (group.compared.items) |position| {
        if (!position.declaration.has_body) signature = true;
    }
    if (!signature) return;
    const basis = reference.declaration;
    for (group.compared.items) |position| {
        const declaration = position.declaration;
        if (position.list == reference.list and position.item == reference.item) continue;
        if (declaration.exported != basis.exported) {
            try queueFlag(tree, allocator, reports, declaration, .overload_exported);
        } else if (declaration.ambient != basis.ambient) {
            try queueFlag(tree, allocator, reports, declaration, .overload_ambient);
        }
        if (accessibilityOf(declaration) != accessibilityOf(basis)) {
            try queueFlag(tree, allocator, reports, declaration, .overload_accessibility);
        }
        if (declaration.optional != basis.optional) {
            try queueFlag(tree, allocator, reports, declaration, .overload_optional);
        }
    }
}

/// `public` and no modifier at all are the same accessibility to tsc.
fn accessibilityOf(declaration: Overload) ast.Accessibility {
    return switch (declaration.accessibility) {
        .public => .none,
        else => declaration.accessibility,
    };
}

const OverloadFlag = enum {
    overload_exported,
    overload_ambient,
    overload_accessibility,
    overload_optional,

    fn message(self: OverloadFlag) []const u8 {
        return switch (self) {
            .overload_exported => "Overload signatures must all be exported or non-exported.",
            .overload_ambient => "Overload signatures must all be ambient or non-ambient.",
            .overload_accessibility => "Overload signatures must all be public, private or protected.",
            .overload_optional => "Overload signatures must all be optional or required.",
        };
    }
};

fn queueFlag(
    tree: *const ast.Tree,
    allocator: Allocator,
    reports: *std.ArrayList(OverloadReport),
    declaration: Overload,
    flag: OverloadFlag,
) Error!void {
    const span = anchorOf(tree, declaration);
    try reports.append(allocator, .{
        .start = span.start,
        .end = span.end,
        .message = flag.message(),
        .code = switch (flag) {
            .overload_exported => code.overload_exported,
            .overload_ambient => code.overload_ambient,
            .overload_accessibility => code.overload_accessibility,
            .overload_optional => code.overload_optional,
        },
    });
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
                // 无名的实现只可能是匿名默认导出，它给出的名字与任何签名都不同
                if (following.name) |following_name| {
                    if (declaration.name) |name| {
                        if (NameContext.eql(.{}, name, following_name)) return;
                    }
                }
                if (following.has_body) {
                    const message = try allocator.print(
                        "Function implementation name must be '{s}'.",
                        .{expectedNameOf(tree, declaration)},
                    );
                    const span = anchorOf(tree, following);
                    try reports.append(allocator, .{
                        .start = span.start,
                        .end = span.end,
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
    const span = anchorOf(tree, declaration);
    try reports.append(allocator, .{
        .start = span.start,
        .end = span.end,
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

/// 模块导出表的 TS 侧记录：tsc 给每个导出名建一个符号，后到的同名声明只在不占它已占的面时
/// 并进去；`export { x }` 导出的名字再与这个第一个符号比较。
pub const Exports = struct {
    names: std.StringHashMapUnmanaged(Entry) = .empty,
    /// 无 from 子句的 `export { local as name }`，按源码顺序
    specifiers: std.ArrayList(Specifier) = .empty,
    collisions: std.ArrayList(Pending) = .empty,
    local_decls: std.ArrayList(LocalDeclaration) = .empty,
    /// 还没按 tsc binder 顺序回放的导出记录
    records: std.ArrayList(Record) = .empty,
    finalized: bool = false,

    const LocalDeclaration = struct { name: []const u8, node: NodeIndex, binding: binder.SymbolTracker.PendingBinding };

    pub fn recordLocal(self: *Exports, allocator: Allocator, name: []const u8, node: NodeIndex, binding: binder.SymbolTracker.PendingBinding) Error!void {
        if (!binding.flags.intersects(declaration_spaces)) return;
        try self.local_decls.append(allocator, .{ .name = name, .node = node, .binding = binding });
    }

    /// 一个导出名在 tsc 导出表里的第一个符号。
    const Entry = struct {
        /// 第一个符号已合并的声明 flags
        flags: Symbol.Flags = .{},
        /// 第一个符号带着一个导出声明
        declared: bool = false,
        /// binder 的本地符号含有的显式导出声明 flags，不限于第一个符号
        declared_flags: Symbol.Flags = .{},
        mixed_local_flags: Symbol.Flags = .{},
        /// `export default` 具名声明的面。tsc 把它记在本地符号上，与同名非默认声明比
        default_flags: Symbol.Flags = .{},
        /// 具名 `export default` 的声明，与同名非默认声明并进同一条 entry
        default_decls: std.ArrayList(Redeclaration) = .empty,
        /// 第一条记录是一条别名导出
        alias: bool = false,
        /// 第一个符号的源码写法：tsc 报 2484 打印的是它，不是说明符写的导出名。具名的
        /// `export default` 打印声明自己的名字，字符串字面量写出的名字带引号。
        display: ?[]const u8 = null,
        /// 这个名字的首个说明符是否已判定过
        checked: bool = false,
        /// 已并进这个符号的声明，按源码顺序；撞上第一个符号的声明另立门户、不进表
        decls: std.ArrayList(Redeclaration) = .empty,
        /// 已被冲突诊断覆盖的前缀；每个声明至多进一次诊断队列
        duplicate_reported: usize = 0,
    };

    /// 导出表里的一条声明。2323 只数有值含义的声明，但报在每条非签名声明上。
    const Redeclaration = struct {
        node: NodeIndex,
        span: ast.Span,
        /// 冲突诊断（2528 / 说明符重名）的锚点与打印名
        collision_span: ast.Span,
        collision_display: ?[]const u8 = null,
        flags: Symbol.Flags,
        /// 计入 tsc 的 `exportedDeclarationsCount`
        counted: bool,
        /// 有源码声明位、能挂 2323；无体重载签名不算
        reportable: bool,
    };

    /// 一条用来说明符记下的导出声明附带的信息。
    pub const ExportDecl = struct { counted: bool = true, reportable: bool = true };

    const Specifier = struct { exported: []const u8, local: []const u8, node: NodeIndex };

    /// 还没进导出表的一条记录；tsc 的 binder 在同一个语句表里先绑函数声明，
    /// 回放顺序决定谁占着导出符号的第一个位置。
    const Record = struct {
        name: []const u8,
        node: NodeIndex,
        kind: ExportKind,
        span: ast.Span,
        collision_span: ast.Span,
        collision_display: ?[]const u8 = null,
        display: ?[]const u8 = null,
        shape: Shape,
        counted: bool,
        reportable: bool,
        hoisted: bool,
        aliasable: bool = false,
        specifier: ?Specifier = null,
        seq: u32,
    };

    /// 记下一条导出。tsc 把同名的导出并进导出表的第一个符号，只有占同一个面的声明才另立门户。
    /// tsc 的 binder 在同一个语句表里先绑函数声明，后绑其余声明；记录先攒着，等到检查前
    /// 按这个顺序回放，才能让导出符号的第一位和 tsc 一致。
    pub fn record(
        self: *Exports,
        allocator: Allocator,
        ctx: *const Ctx,
        name: []const u8,
        node: NodeIndex,
        kind: ExportKind,
        decl: ExportDecl,
    ) Error!void {
        const tree = ctx.tree;
        const shape = declarationShape(ctx, node);
        const display: ?[]const u8 = switch (kind) {
            .alias => aliasDisplay(tree, node),
            .default_expression => null,
            .declaration => shape.display,
        };
        const assignment = tree.data(node) == .ts_export_assignment;
        const span = if (kind == .alias) aliasDeclarationSpan(ctx, node) else exportedDeclarationSpan(tree, node);
        const anchor = collisionAnchor(tree, node, span);
        const aliasable = if (kind == .default_expression) blk: {
            const expression = exportAssignmentExpression(tree, node) orelse break :blk false;
            break :blk isAliasableExportExpression(tree, expression);
        } else false;
        try self.records.append(allocator, .{
            .name = name,
            .node = if (kind == .alias and tree.data(node) == .binding_identifier)
                ctx.path.parent().?
            else
                node,
            .kind = kind,
            .span = span,
            .collision_span = anchor.span,
            .collision_display = anchor.display,
            .display = display,
            .shape = shape,
            .counted = !assignment and decl.counted,
            .reportable = decl.reportable,
            .hoisted = kind == .declaration and isHoistedDeclaration(ctx, node),
            .aliasable = aliasable,
            .specifier = if (kind == .alias) specifierOf(ctx, node) else null,
            .seq = @intCast(self.records.items.len),
        });
    }

    fn recordLessThan(_: void, a: Record, b: Record) bool {
        if (a.hoisted != b.hoisted) return a.hoisted;
        return a.seq < b.seq;
    }

    /// 按 tsc binder 的顺序把记录回放进导出表；每个表只回放一次。
    pub fn finalize(self: *Exports, allocator: Allocator) Error!void {
        if (self.finalized) return;
        self.finalized = true;
        if (self.records.items.len == 0) return;
        std.mem.sort(Record, self.records.items, {}, recordLessThan);
        for (self.records.items) |rec| try self.applyRecord(allocator, rec);
    }

    fn applyRecord(self: *Exports, allocator: Allocator, rec: Record) Error!void {
        const gop = try self.names.getOrPut(allocator, rec.name);
        if (!gop.found_existing) gop.value_ptr.* = .{};
        const entry = gop.value_ptr;
        const default = std.mem.eql(u8, rec.name, "default");
        switch (rec.kind) {
            .alias => {
                if (entry.alias) return self.recordCollision(allocator, entry, rec, default);
                entry.alias = true;
                if (rec.specifier) |specifier| try self.specifiers.append(allocator, specifier);
            },
            .default_expression => {
                if (gop.found_existing) return self.recordCollision(allocator, entry, rec, default);
                // 赋值仍用自身的排斥集；符号是否占值面决定后到的声明能否并进来。
                if (rec.aliasable) {
                    entry.alias = true;
                } else {
                    entry.flags = .{ .block_scoped_var = true };
                    entry.declared = true;
                }
            },
            .declaration => {
                entry.declared_flags = entry.declared_flags.merge(rec.shape.flags);
                if (entry.flags.intersects(rec.shape.excludes)) {
                    if (default) try self.recordCollision(allocator, entry, rec, true);
                    return;
                }
                entry.flags = entry.flags.merge(rec.shape.flags);
                entry.declared = true;
            },
        }
        // tsc 的 symbolToString 取符号声明里第一个有名字的声明；匿名默认导出与默认表达式
        // 没有源码名字，不能在它们处停成 null。
        if (entry.display == null) entry.display = rec.display;
        try entry.decls.append(allocator, .{
            .node = rec.node,
            .span = rec.span,
            .collision_span = rec.collision_span,
            .collision_display = rec.collision_display,
            .flags = if (rec.kind == .declaration) rec.shape.flags else .{},
            .counted = rec.counted,
            .reportable = rec.reportable,
        });
    }

    fn recordCollision(
        self: *Exports,
        allocator: Allocator,
        entry: *Entry,
        rec: Record,
        default: bool,
    ) Error!void {
        for (entry.decls.items[entry.duplicate_reported..]) |previous| {
            try self.queueCollision(allocator, previous.node, previous.collision_span, previous.collision_display, rec.name, default);
        }
        entry.duplicate_reported = entry.decls.items.len;
        try self.queueCollision(allocator, rec.node, rec.collision_span, rec.collision_display, rec.name, default);
    }

    fn queueCollision(
        self: *Exports,
        allocator: Allocator,
        node: NodeIndex,
        span: ast.Span,
        display: ?[]const u8,
        name: []const u8,
        default: bool,
    ) Error!void {
        const message = if (default)
            "A module cannot have multiple default exports."
        else
            try allocator.print("Duplicate identifier '{s}'.", .{display orelse name});
        try self.collisions.append(allocator, .{
            .key = node,
            .span = span,
            .message = message,
            .code = if (default) code.duplicate_default else code.duplicate_identifier,
            .grammar = false,
        });
    }

    pub fn checkCollisions(self: *Exports, tree: *ast.Tree, allocator: Allocator, target: *std.ArrayList(ast.Diagnostic)) Error!void {
        try self.finalize(allocator);
        std.mem.sort(Pending, self.collisions.items, PendingOrder{ .tree = tree }, PendingOrder.lessThan);
        for (self.collisions.items) |item| try target.append(tree.allocator(), .{
            .span = item.span.?,
            .message = item.message,
            .code = item.code,
            .layer = .semantic,
        });
    }

    /// 一条已经确定算导出的声明：只记面与报告锚，不进导出表的重名规则。namespace 体的
    /// 成员用它，因为那些名字的重名另有 binder 的判据，不能在这里再报一次。
    pub fn recordExportedShape(
        self: *Exports,
        allocator: Allocator,
        name: []const u8,
        node: NodeIndex,
        span: ast.Span,
        flags: Symbol.Flags,
    ) Error!void {
        if (!flags.intersects(declaration_spaces)) return;
        const gop = try self.names.getOrPut(allocator, name);
        if (!gop.found_existing) gop.value_ptr.* = .{};
        const entry = gop.value_ptr;
        entry.flags = entry.flags.merge(flags);
        entry.declared = true;
        try entry.decls.append(allocator, .{
            .node = node,
            .span = span,
            .collision_span = span,
            .flags = flags,
            .counted = false,
            .reportable = false,
        });
    }

    /// TS2652 要的那一半：具名 `export default` 声明按本地名并进同名符号，记下它的面。
    pub fn recordDefaultDeclaration(
        self: *Exports,
        allocator: Allocator,
        tree: *const ast.Tree,
        name: []const u8,
        node: NodeIndex,
        flags: Symbol.Flags,
    ) Error!void {
        const gop = try self.names.getOrPut(allocator, name);
        if (!gop.found_existing) gop.value_ptr.* = .{};
        const entry = gop.value_ptr;
        entry.default_flags = entry.default_flags.merge(flags);
        const span = nameSpan(tree, node);
        try entry.default_decls.append(allocator, .{
            .node = node,
            .span = span,
            .collision_span = span,
            .flags = flags,
            .counted = false,
            .reportable = false,
        });
    }

    /// 默认导出声明与另一条声明是否占同一个面。两条都是函数声明时 tsc 只报重载/重复实现
    /// 那一批，不报 2652。
    fn defaultConflicts(default_flags: Symbol.Flags, other: Symbol.Flags) bool {
        if (default_flags.function and other.function) return false;
        return meaningsIntersect(default_flags, other);
    }

    /// TS2395：本地声明与可合并的导出声明占了同一个声明面。
    pub fn checkMixedExports(self: *Exports, tree: *ast.Tree, allocator: Allocator, target: *std.ArrayList(ast.Diagnostic)) Error!void {
        try self.finalize(allocator);
        for (self.local_decls.items) |local| {
            const entry = self.names.getPtr(local.name) orelse continue;
            if (local.binding.conflicts(entry.flags)) continue;
            // 函数族的导出一致性由重载组处理。
            const other = if (local.binding.flags.function) flagsWithout(entry.flags, .{ .function = true }) else entry.flags;
            if (!meaningsIntersect(local.binding.flags, other)) continue;
            entry.mixed_local_flags = entry.mixed_local_flags.merge(local.binding.flags);
            try queueMixedExport(allocator, target, nameSpan(tree, local.node), displayName(tree, local.node));
        }
        var names = self.names.iterator();
        while (names.next()) |named| {
            const entry = named.value_ptr;
            if (@backingInt(entry.mixed_local_flags) == 0) continue;
            for (entry.decls.items) |decl| {
                if (!meaningsIntersect(decl.flags, entry.mixed_local_flags)) continue;
                try queueMixedExport(allocator, target, decl.span, displayName(tree, decl.node));
            }
        }
        try self.checkMergedDefaults(tree, allocator, target);
    }

    /// TS2652：默认导出的声明与非默认声明占了同一个面。tsc 与 TS2395 是同一个判据的两支，
    /// 一条声明只报一支；默认面与另一侧逐个声明比，两侧都不含自己。
    fn checkMergedDefaults(
        self: *Exports,
        tree: *const ast.Tree,
        allocator: Allocator,
        target: *std.ArrayList(ast.Diagnostic),
    ) Error!void {
        if (self.names.count() == 0) return;
        // 每个名字的本地面先合一次：逐个名字查表，判据不随声明数平方
        var local_spaces: std.StringHashMapUnmanaged(Symbol.Flags) = .empty;
        defer local_spaces.deinit(allocator);
        var uses_default = false;
        for (self.local_decls.items) |local| {
            const gop = try local_spaces.getOrPut(allocator, local.name);
            if (!gop.found_existing) gop.value_ptr.* = .{};
            gop.value_ptr.* = gop.value_ptr.merge(local.binding.flags);
        }
        var names = self.names.iterator();
        while (names.next()) |named| {
            if (named.value_ptr.default_decls.items.len != 0) {
                uses_default = true;
                break;
            }
        }
        if (!uses_default) return;

        // 本地声明这一侧：默认面就是它的另一侧
        for (self.local_decls.items) |local| {
            const entry = self.names.getPtr(local.name) orelse continue;
            if (entry.default_decls.items.len == 0) continue;
            const other = if (local.binding.flags.function)
                flagsWithout(entry.default_flags, .{ .function = true })
            else
                entry.default_flags;
            if (@backingInt(other) == 0) continue;
            if (!defaultConflicts(local.binding.flags, other)) continue;
            try queueMergedDefault(allocator, target, nameSpan(tree, local.node), displayName(tree, local.node));
        }

        var entries = self.names.iterator();
        while (entries.next()) |named| {
            const entry = named.value_ptr;
            if (entry.default_decls.items.len == 0) continue;
            const name = named.key_ptr.*;
            const locals = local_spaces.get(name) orelse Symbol.Flags{};
            const non_default = entry.flags.merge(locals);
            const non_default_non_function = flagsWithout(non_default, .{ .function = true });
            const default_non_function = flagsWithout(entry.default_flags, .{ .function = true });
            for (entry.default_decls.items) |decl| {
                const other = if (decl.flags.function) non_default_non_function else non_default;
                if (@backingInt(other) == 0) continue;
                if (!defaultConflicts(decl.flags, other)) continue;
                try queueMergedDefault(allocator, target, decl.span, name);
            }
            for (entry.decls.items) |decl| {
                const other = if (decl.flags.function) default_non_function else entry.default_flags;
                if (@backingInt(other) == 0) continue;
                if (!defaultConflicts(decl.flags, other)) continue;
                try queueMergedDefault(allocator, target, decl.span, name);
            }
        }
    }

    fn queueMergedDefault(
        allocator: Allocator,
        target: *std.ArrayList(ast.Diagnostic),
        span: ast.Span,
        name: []const u8,
    ) Error!void {
        try target.append(allocator, .{
            .span = span,
            .code = code.merged_default,
            .layer = .semantic,
            .message = try allocator.print(
                "Merged declaration '{s}' cannot include a default export declaration." ++
                    " Consider adding a separate 'export default {s}' declaration instead.",
                .{ name, name },
            ),
        });
    }

    fn queueMixedExport(allocator: Allocator, target: *std.ArrayList(ast.Diagnostic), span: ast.Span, name: []const u8) Error!void {
        try target.append(allocator, .{
            .span = span,
            .code = code.mixed_export,
            .layer = .semantic,
            .message = try allocator.print("Individual declarations in merged declaration '{s}' must be all exported or all local.", .{name}),
        });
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
        try self.finalize(allocator);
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
                    .span = declaration.span,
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
        for (pending.items) |item| {
            try reportSpan(tree, item.span orelse tree.span(item.key), item.message, item.code);
        }
    }

    /// TS2440 要解析到真实的目标符号；外部 require 或未解析的别名不提供声明面。
    pub fn checkImportConflicts(
        self: *Exports,
        tree: *ast.Tree,
        allocator: Allocator,
        symbols: *const binder.SymbolTracker,
        scopes: []const scope.Scope,
        target: *std.ArrayList(ast.Diagnostic),
    ) Error!void {
        try self.finalize(allocator);
        var parts: std.ArrayList([]const u8) = .empty;
        defer parts.deinit(allocator);
        var names = self.names.iterator();
        while (names.next()) |named| {
            const entry = named.value_ptr;
            if (!entry.alias or !entry.declared) continue;
            for (entry.decls.items) |decl| {
                if (tree.data(decl.node) != .ts_import_equals_declaration) continue;
                const alias = tree.data(decl.node).ts_import_equals_declaration;
                const flags = try aliasTargetFlags(tree, allocator, symbols, scopes, alias.module_reference, &parts);
                if (!meaningsIntersect(entry.flags, flags)) continue;
                try target.append(allocator, .{
                    .span = decl.span,
                    .code = code.import_conflict,
                    .message = try allocator.print("Import declaration conflicts with local declaration of '{s}'.", .{displayName(tree, alias.id)}),
                    .layer = .semantic,
                });
            }
        }
    }

    fn aliasTargetFlags(
        tree: *const ast.Tree,
        allocator: Allocator,
        symbols: *const binder.SymbolTracker,
        scopes: []const scope.Scope,
        reference: NodeIndex,
        parts: *std.ArrayList([]const u8),
    ) Error!Symbol.Flags {
        parts.clearRetainingCapacity();
        var head = reference;
        while (tree.data(head) == .ts_qualified_name) {
            const qualified = tree.data(head).ts_qualified_name;
            try parts.append(allocator, exportedNameText(tree, qualified.right));
            head = qualified.left;
        }
        if (tree.data(head) != .identifier_reference) return .{};
        const name = exportedNameText(tree, head);
        var symbol = symbols.binding(scope.module_scope, name) orelse symbols.binding(.root, name) orelse return .{};
        while (parts.pop()) |part| {
            symbol = symbols.lookupMember(scopes, symbol, part) orelse return .{};
        }
        const flags = symbols.symbol(symbol).flags;
        return if (flags.intersects(Symbol.any_import)) .{} else flags;
    }

    /// 记下一条无 from 子句的 `export { local as name }` 的说明符信息，判定要等整个模块的
    /// 导出表都记完；记下来是因为重放时才知道它是不是第一个别名。
    fn specifierOf(ctx: *const Ctx, node: NodeIndex) ?Specifier {
        const tree = ctx.tree;
        const specifier = switch (tree.data(node)) {
            .export_specifier => |specifier| specifier,
            else => return null,
        };
        const parent = ctx.path.parent() orelse return null;
        const declaration = switch (tree.data(parent)) {
            .export_named_declaration => |declaration| declaration,
            else => return null,
        };
        // re-export 的说明符指向别的模块，跨模块那一半要看目标模块的导出表
        if (declaration.source != .null) return null;
        // 字符串字面量写出的导出名同样进 tsc 的导出表：比较用解码后的名字，打印用源码写法
        if (!isExportName(tree, specifier.exported)) return null;
        const local = switch (tree.data(specifier.local)) {
            inline .identifier_name, .identifier_reference => |id| tree.string(id.name),
            else => return null,
        };
        return .{ .exported = exportedNameText(tree, specifier.exported), .local = local, .node = node };
    }

    /// TS2484：说明符导出的名字已经属于一个导出声明。
    /// tsc 比较两个符号占的类型面，所以导出 interface 只与 local 是类型的说明符冲突。
    pub fn checkSpecifiers(
        self: *Exports,
        tree: *ast.Tree,
        allocator: Allocator,
        symbols: *const binder.SymbolTracker,
    ) Error!void {
        try self.finalize(allocator);
        for (self.specifiers.items) |specifier| {
            const entry = self.names.getPtr(specifier.exported) orelse continue;
            // tsc 让同名首个说明符并入导出表的第一个符号，之后每个说明符各自成符号，
            // 所以只有首个说明符可能冲突
            if (entry.checked) continue;
            entry.checked = true;
            if (!entry.declared) continue;

            const local = localMeaning(self, symbols, specifier.local);
            if (!meaningsIntersect(local, entry.flags)) continue;

            const name = entry.display orelse specifier.exported;
            const message = try allocator.print(
                "Export declaration conflicts with exported declaration of '{s}'.",
                .{name},
            );
            try report(tree, specifier.node, message, code.export_conflict);
        }
    }
};

/// 说明符重名与默认导出冲突诊断的锚点：tsc 锚在写出名字的那个节点上，
/// `export default <标识符>` 锚表达式本身，其余锚声明给出的范围。
const CollisionAnchor = struct { span: ast.Span, display: ?[]const u8 = null };

fn collisionAnchor(tree: *const ast.Tree, node: NodeIndex, declaration_span: ast.Span) CollisionAnchor {
    const name_node = switch (tree.data(node)) {
        .export_specifier => |specifier| specifier.exported,
        .export_all_declaration => |all| all.exported,
        else => .null,
    };
    if (name_node != .null) return .{ .span = tree.span(name_node), .display = displayName(tree, name_node) };
    const expression = exportAssignmentExpression(tree, node);
    if (expression != null and tree.data(expression.?) == .identifier_reference) {
        return .{ .span = tree.span(expression.?) };
    }
    return .{ .span = declaration_span };
}

fn isFunctionDeclarationNode(tree: *const ast.Tree, node: NodeIndex) bool {
    return switch (tree.data(node)) {
        .function => |func| func.type == .function_declaration or func.type == .ts_declare_function,
        else => false,
    };
}

fn isStatementListContainer(tree: *const ast.Tree, node: NodeIndex) bool {
    return switch (tree.data(node)) {
        .program, .ts_module_block => true,
        else => false,
    };
}

/// tsc 的 binder 在同一个语句表（program / module block）里先把函数声明绑进符号表，
/// 再绑其余声明；导出表第一位因此由函数声明先占住。
fn isHoistedDeclaration(ctx: *const Ctx, node: NodeIndex) bool {
    const tree = ctx.tree;
    if (tree.data(node) == .export_default_declaration) {
        const declaration = tree.data(node).export_default_declaration.declaration;
        if (!isFunctionDeclarationNode(tree, declaration)) return false;
        const parent = ctx.path.parent() orelse return false;
        return isStatementListContainer(tree, parent);
    }
    if (tree.data(node) != .binding_identifier) return false;
    const parent = ctx.path.parent() orelse return false;
    if (tree.data(parent) != .function or !isFunctionDeclarationNode(tree, parent)) return false;
    if (tree.data(parent).function.id != node) return false;
    var iter = ctx.path.ancestors();
    _ = iter.next(); // binding_identifier
    _ = iter.next(); // function
    const wrapper = iter.next() orelse return false;
    switch (tree.data(wrapper)) {
        .export_single_declaration, .export_default_declaration => {},
        else => return false,
    }
    const container = iter.next() orelse return false;
    return isStatementListContainer(tree, container);
}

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
        else => .{
            .flags = ctx.symbols.pending.flags,
            .excludes = ctx.symbols.pending.excludes,
            .display = bindingName(tree, node),
        },
    };
}

/// 说明符 local 名解析到的本地符号所占的类型面。导出声明只把类型面留在导出符号上，
/// 它的本地符号只有 `ExportValue`，在这里不贡献类型面。本地符号没有类型面时，
/// 解析落到同名导出符号上。只有说明符导出的名字要看跨声明的别名解析，保持沉默。
fn localMeaning(
    self: *const Exports,
    symbols: *const binder.SymbolTracker,
    name: []const u8,
) Symbol.Flags {
    var flags: Symbol.Flags = .{};
    if (symbols.binding(scope.module_scope, name)) |id| {
        const exported = if (self.names.getPtr(name)) |entry| entry.declared_flags else Symbol.Flags{};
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
        .binding_identifier => nameText(tree, node).text,
        else => null,
    };
}

/// 别名记录的源码写法：字符串字面量写出的导出名带引号，tsc 报冲突时打印的就是它。
fn aliasDisplay(tree: *const ast.Tree, node: NodeIndex) ?[]const u8 {
    const exported = switch (tree.data(node)) {
        .export_specifier => |specifier| specifier.exported,
        .export_all_declaration => |declaration| declaration.exported,
        else => return null,
    };
    if (exported == .null) return null;
    return nameText(tree, exported).text;
}

/// 导出名用于比较的文本：字符串字面量取解码后的值，与声明的名字同在一张表里。
fn exportedNameText(tree: *const ast.Tree, node: NodeIndex) []const u8 {
    return switch (tree.data(node)) {
        inline .identifier_name, .identifier_reference => |id| tree.string(id.name),
        .string_literal => |literal| tree.string(literal.value),
        else => "",
    };
}

/// 这个节点是否写得出 tsc 导出表里的一个导出名；re-export 的字符串字面量也算。
fn isExportName(tree: *const ast.Tree, node: NodeIndex) bool {
    return switch (tree.data(node)) {
        .identifier_name, .identifier_reference, .string_literal => true,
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
    name: []const u8,
    ambient: bool,
    /// 声明带 `export` 修饰符或落在 ambient 隐式导出体里：模块里本地符号与导出符号分属两张表，
    /// 合并表只并同一张表里的声明
    exported: bool,
    /// TS2434 的实例化：namespace 体有会被发射成值的成员（tsc 的 Instantiated）。
    /// 只有 `const enum` 的体默认不发射值，不算这一档，虽然它仍占值空间
    instantiated: bool,
    has_body: bool,
    /// 声明是 `const enum`，只与 enum 合并，不与 namespace 合并
    const_enum: bool = false,
    /// 最外的非命名空间容器（文件、函数体、static block），TS2434 只在文件层判
    container: NodeIndex,
    /// 本地符号表所在的体：紧邻的 namespace / module 体，没有就是 container
    local_table: NodeIndex,
    /// 声明在本地符号表里的名字链前缀，供本地符号分组
    local_path: []const []const u8,
    members: std.ArrayList(Member) = .empty,
    /// namespace 体里无 from 子句的 `export { … }` 列表
    specifiers: std.ArrayList(NamespaceSpecifier) = .empty,
    /// namespace 体自己声明的名字（含不导出的）：说明符的 local 得解析到它们之一，
    /// 否则 tsc 报的是找不到名字，不是导出冲突
    locals: std.ArrayList([]const u8) = .empty,
};

/// namespace 体里的一条 `export { local as name }`，导出名要等整组的成员表齐了才判得了。
const NamespaceSpecifier = struct {
    /// 导出名，比较用；字符串字面量写出的名字是解码后的文本
    name: []const u8,
    /// `export { local as name }` 里的 local，它必须在 namespace 体里有声明
    local: []const u8,
    /// tsc 打印的写法：源码里的样子，字符串字面量带引号
    display: []const u8,
    node: NodeIndex,
    start: u32,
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
    /// namespace 名节点 → 符号占不占值空间（含只含 `const enum` 的体）。父体收集成员时
    /// 子 namespace 还没被访问，所以在它自己的声明位记下，成员表判定时再取；TS2434 的
    /// 实例化另看 Declaration.instantiated。
    instantiated: std.AutoHashMapUnmanaged(NodeIndex, bool) = .empty,
    /// 声明名节点 → 它所在的组，checker 在重名那一刻问这条规则用
    groups_of: std.AutoHashMapUnmanaged(NodeIndex, usize) = .empty,
    /// 每个 `ts_module_block` 的隐式导出上下文，来自 binder；作用域列表只增不减，
    /// 增量扫描每个作用域一次，取块状态是 O(1)
    body_exports: std.AutoHashMapUnmanaged(NodeIndex, bool) = .empty,
    scanned_scopes: usize = 0,
    /// `.d.ts` 外部模块的隐式导出上下文；整份文件算一次
    implicit_root: ?bool = null,

    const MergedGroup = struct {
        key: Key,
        declarations: std.ArrayList(Declaration) = .empty,
    };

    /// 声明所在符号表的身份。tsc 把导出声明同时记在体本地符号和共享导出符号上：
    /// 本地声明按体分表，导出声明沿命名空间名字链共享到外层表；ambient 模块按解码后的
    /// 模块名分表（引号写法不影响名字）。
    const Table = union(enum) {
        /// 最外容器表；模块里导出与本地分属两张表
        root: bool,
        /// ambient module 的共享导出表
        module: []const u8,
        /// namespace / module 体自己的本地表
        body: NodeIndex,
    };

    /// tsc 的符号表按容器与名字索引；namespace 体里导出的成员按名字链并到外层符号上，
    /// 未导出成员只留在本体的本地表。
    const Key = struct {
        container: NodeIndex,
        table: Table,
        path: []const []const u8,
        name: []const u8,
    };

    const Placement = struct {
        container: NodeIndex,
        local_table: NodeIndex,
        local_path: []const []const u8,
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
        const explicit = if (ctx.path.parent()) |parent| switch (tree.data(parent)) {
            .export_single_declaration, .export_default_declaration => true,
            else => false,
        } else false;
        const exported = explicit or declarationExportedFromContainer(ctx);
        var name_node: NodeIndex = .null;
        var name: []const u8 = "";
        var const_enum = false;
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
                const_enum = decl.is_const;
            },
            .function => {
                const func = tree.data(node).function;
                if (func.type == .function_expression or func.id == .null) return;
                name_node = func.id;
                name = bindingText(tree, func.id);
            },
            .namespace => {
                const decl = tree.data(node).ts_module_declaration;
                resolved = try namespaceName(tree, allocator, decl.id) orelse return;
                name_node = resolved.node;
                name = resolved.name;
            },
        }
        if (name.len == 0) return;

        var placement: Placement = undefined;
        const group = try self.mergedGroup(tree, allocator, ctx, resolved, name, &placement) orelse return;
        try self.groups_of.put(allocator, name_node, group);
        var declaration: Declaration = .{
            .kind = kind,
            .node = node,
            .name_node = name_node,
            .name = name,
            .ambient = ambient,
            // 点分 namespace 的后续段在父 namespace 里本来就是导出的成员
            .exported = exported or resolved.leading.len > 0,
            .instantiated = ctx.symbols.pending.namespace_state == .instantiated,
            .has_body = kind != .function or tree.data(node).function.body != .null,
            .const_enum = const_enum,
            .container = placement.container,
            .local_table = placement.local_table,
            .local_path = placement.local_path,
        };
        switch (kind) {
            .class => try classMembers(tree, allocator, tree.data(node).class, &declaration.members),
            .enumeration => try enumMembers(tree, allocator, tree.data(node).ts_enum_declaration, &declaration.members),
            .namespace => try namespaceMembers(
                tree,
                allocator,
                tree.data(node).ts_module_declaration,
                ambient,
                &declaration,
            ),
            .function => {},
        }
        if (kind == .namespace) {
            try self.instantiated.put(allocator, name_node, pending.value_module);
            // 父容器成员问的是名字链的头段节点
            if (resolved.head_node != .null and resolved.head_node != name_node) {
                try self.instantiated.put(allocator, resolved.head_node, pending.value_module);
            }
        }
        try self.groups.items[group].declarations.append(allocator, declaration);
    }

    fn mergedGroup(
        self: *Merged,
        tree: *const ast.Tree,
        allocator: Allocator,
        ctx: *const Ctx,
        resolved: NamespaceName,
        name: []const u8,
        placement: *Placement,
    ) Error!?usize {
        const PathChunk = struct { leading: []const []const u8, name: []const u8 };
        var chunks: std.ArrayList(PathChunk) = .empty;
        defer chunks.deinit(allocator);
        var iter = ctx.path.ancestors();
        _ = iter.next(); // 声明自己
        var container: NodeIndex = tree.root;
        var local_table: NodeIndex = .null;
        var table: ?Table = null;
        var global_seen = false;
        var explicit = false;
        var block: NodeIndex = .null;
        var block_exported = false;
        while (iter.next()) |ancestor| {
            const data = tree.data(ancestor);
            if (table != null) {
                // 符号表已定，只剩找最近的非命名空间容器供 TS2434 判档
                switch (data) {
                    .ts_module_block,
                    .ts_module_declaration,
                    .ts_global_declaration,
                    .export_single_declaration,
                    .export_default_declaration,
                    => continue,
                    else => {
                        container = ancestor;
                        break;
                    },
                }
            }
            switch (data) {
                .export_single_declaration, .export_default_declaration => {
                    explicit = true;
                    continue;
                },
                .ts_module_block => {
                    if (local_table == .null) local_table = ancestor;
                    block = ancestor;
                    block_exported = explicit or try self.bodyExports(tree, allocator, ctx, ancestor);
                    explicit = false;
                    continue;
                },
                .ts_module_declaration => |decl| {
                    const body_node = block;
                    const child_exported = block_exported;
                    block = .null;
                    if (ambientModuleName(tree, decl.id)) |module_name| {
                        table = if (child_exported)
                            .{ .module = module_name }
                        else if (body_node != .null)
                            .{ .body = body_node }
                        else
                            .{ .root = false };
                        continue;
                    }
                    const outer = try namespaceName(tree, allocator, decl.id) orelse continue;
                    if (child_exported) {
                        try chunks.append(allocator, .{ .leading = outer.leading, .name = outer.name });
                    } else if (body_node != .null) {
                        table = .{ .body = body_node };
                    }
                    continue;
                },
                .ts_global_declaration => {
                    block = .null;
                    global_seen = true;
                    try chunks.append(allocator, .{ .leading = &.{}, .name = "global" });
                    continue;
                },
                else => {
                    container = ancestor;
                    break;
                },
            }
        }
        if (table == null) {
            // 顶层/函数体/static block：导出修饰位区分模块导出表与本地表；.d.ts 外部模块的
            // 隐式导出上下文把未写 export 的顶层声明也算进导出表，global 增强并回全局表
            if (self.implicit_root == null) self.implicit_root = binder.exportsImplicitly(tree);
            table = .{ .root = !global_seen and (explicit or self.implicit_root.?) };
        }
        if (local_table == .null) local_table = container;
        // namespace 只可能是语句，所以它只会和同一容器里的 class / enum / 函数合并
        if (!mergesInContainer(tree, container)) return null;
        // 祖先由内往外走，倒着把各段完整拼成外到内，避免逐段前置的平方复杂度
        var total: usize = resolved.leading.len;
        for (chunks.items) |chunk| total += chunk.leading.len + 1;
        const path = try allocator.alloc([]const u8, total);
        var index: usize = 0;
        var chunk_index = chunks.items.len;
        while (chunk_index > 0) {
            chunk_index -= 1;
            const chunk = chunks.items[chunk_index];
            for (chunk.leading) |part| {
                path[index] = part;
                index += 1;
            }
            path[index] = chunk.name;
            index += 1;
        }
        for (resolved.leading) |part| {
            path[index] = part;
            index += 1;
        }
        std.debug.assert(index == total);
        const key: Key = .{
            .container = container,
            .table = table.?,
            .path = path,
            .name = name,
        };
        placement.* = .{
            .container = container,
            .local_table = local_table,
            .local_path = resolved.leading,
        };
        for (self.groups.items, 0..) |candidate, found| {
            if (sameKey(candidate.key, key)) return found;
        }
        try self.groups.append(allocator, .{ .key = key });
        return self.groups.items.len - 1;
    }

    /// 当前声明所在的 ts_module_block 是否开了隐式导出上下文。用 binder 已经算好的
    /// export_contexts，避免在 AST 上再判一遍 `export { }` 与 ambient。
    fn bodyExports(
        self: *Merged,
        tree: *const ast.Tree,
        allocator: Allocator,
        ctx: *const Ctx,
        block: NodeIndex,
    ) Error!bool {
        const scopes = ctx.scope.scopes.items;
        const contexts = ctx.symbols.export_contexts.items;
        while (self.scanned_scopes < scopes.len) : (self.scanned_scopes += 1) {
            const index = self.scanned_scopes;
            const entry = scopes[index];
            if (entry.kind != .ts_module) continue;
            if (tree.data(entry.node) != .ts_module_block) continue;
            const value = index < contexts.len and contexts[index];
            try self.body_exports.put(allocator, entry.node, value);
        }
        return self.body_exports.get(block) orelse false;
    }

    fn sameKey(a: Key, b: Key) bool {
        if (a.container != b.container) return false;
        if (!std.mem.eql(u8, a.name, b.name)) return false;
        if (!samePath(a.path, b.path)) return false;
        return switch (a.table) {
            .root => |exported| switch (b.table) {
                .root => |other| exported == other,
                else => false,
            },
            .module => |module| switch (b.table) {
                .module => |other| std.mem.eql(u8, module, other),
                else => false,
            },
            .body => |body| switch (b.table) {
                .body => |other| body == other,
                else => false,
            },
        };
    }

    fn samePath(a: []const []const u8, b: []const []const u8) bool {
        if (a.len != b.len) return false;
        for (a, b) |left, right| {
            if (!std.mem.eql(u8, left, right)) return false;
        }
        return true;
    }

    fn pathOrder(a: []const []const u8, b: []const []const u8) std.math.Order {
        const count = @min(a.len, b.len);
        var index: usize = 0;
        while (index < count) : (index += 1) {
            const order = std.mem.order(u8, a[index], b[index]);
            if (order != .eq) return order;
        }
        if (a.len < b.len) return .lt;
        if (a.len > b.len) return .gt;
        return .eq;
    }

    /// checker 的通用重声明报告要跳过的一条：这个声明名所在的组里，`const enum` 与同名
    /// namespace 的合并失败由 TS2567 接管（两条声明各一条）。判定仍在这个模块，checker 只问
    /// 这一句；不接管的情形让通用报告照旧发。
    pub fn replacesRedeclaration(self: *const Merged, node: NodeIndex) bool {
        const index = self.groups_of.get(node) orelse return false;
        return enumMergeReported(&self.groups.items[index]);
    }

    /// 按 tsc 的成员表逐条判冲突，最后把这一轮的诊断按位置排好发出去。
    pub fn check(self: *Merged, tree: *ast.Tree, allocator: Allocator) Error!void {
        if (self.groups.items.len == 0) return;
        var reports: std.ArrayList(MergedReport) = .empty;
        defer reports.deinit(allocator);
        for (self.groups.items) |*group| try self.checkGroup(tree, allocator, group, &reports);
        try self.checkPositions(tree, allocator, &reports);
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

        if (has_members and has_namespace) {
            // 合并失败的 enum 在 tsc 里没有成员表，只剩声明名这一条
            if (try self.checkEnumMerge(tree, allocator, group, reports)) return;
        }
        // 导出的声明在模块里另有一个导出符号，与本地符号不共用一张表
        if (mixed or !has_namespace) return;
        if (has_members) try self.checkMemberConflicts(tree, allocator, group, reports);
        try self.checkNamespaceSpecifiers(tree, allocator, group, reports);
    }

    /// class 静态成员、enum 成员与 namespace 导出成员共用的成员表。
    fn checkMemberConflicts(
        self: *Merged,
        tree: *ast.Tree,
        allocator: Allocator,
        group: *MergedGroup,
        reports: *std.ArrayList(MergedReport),
    ) Error!void {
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

    /// TS2567：enum 与不能和它合并的声明同名。tsc 在每条声明上各报一条。
    ///
    /// `enum` 与 `namespace` 合并是合法的，`const enum` 不与任何声明合并；后者是这条规则在
    /// 合并体里唯一能碰到的形态（enum 撞 class / 变量时不涉及 namespace，归通用的重声明规则）。
    /// checker 已经对次声明报过一条不带码的重声明，那条事实由这里顶替。
    fn checkEnumMerge(
        self: *Merged,
        tree: *ast.Tree,
        allocator: Allocator,
        group: *MergedGroup,
        reports: *std.ArrayList(MergedReport),
    ) Error!bool {
        if (!enumMergeReported(group)) return false;
        for (group.declarations.items) |declaration| {
            try self.queue(
                tree,
                allocator,
                reports,
                declaration.name_node,
                .enum_merge,
                "",
            );
        }
        return true;
    }

    /// TS2434：namespace 排在与它合并的 class 或函数声明之前。
    ///
    /// tsc 只在文件与 namespace 体这一层查先后：函数体 / static block 里的合并体照查成员，
    /// 不查这条。导出 namespace 查自己的导出符号表；本地 namespace 查所在体本地符号表里
    /// 的全部同名声明（导出声明的本地别名也在其中）。
    fn checkPositions(
        self: *Merged,
        tree: *ast.Tree,
        allocator: Allocator,
        reports: *std.ArrayList(MergedReport),
    ) Error!void {
        var ptrs: std.ArrayList(*const Declaration) = .empty;
        defer ptrs.deinit(allocator);
        for (self.groups.items) |*group| {
            ptrs.clearRetainingCapacity();
            for (group.declarations.items) |*declaration| try ptrs.append(allocator, declaration);
            try self.checkPositionSet(tree, allocator, group.key.container, ptrs.items, .exported, reports);
        }
        var entries: std.ArrayList(PosEntry) = .empty;
        defer entries.deinit(allocator);
        for (self.groups.items) |*group| {
            for (group.declarations.items) |*declaration| {
                try entries.append(allocator, .{
                    .decl = declaration,
                    .start = tree.span(declaration.node).start,
                });
            }
        }
        std.mem.sort(PosEntry, entries.items, {}, PosEntry.lessThan);
        var at: usize = 0;
        while (at < entries.items.len) {
            var end = at + 1;
            while (end < entries.items.len and sameLocal(entries.items[at].decl, entries.items[end].decl)) : (end += 1) {}
            ptrs.clearRetainingCapacity();
            for (entries.items[at..end]) |entry| try ptrs.append(allocator, entry.decl);
            try self.checkPositionSet(
                tree,
                allocator,
                entries.items[at].decl.container,
                ptrs.items,
                .local,
                reports,
            );
            at = end;
        }
    }

    const PosEntry = struct {
        decl: *const Declaration,
        start: u32,

        fn lessThan(_: void, a: PosEntry, b: PosEntry) bool {
            if (a.decl.local_table != b.decl.local_table) {
                return @backingInt(a.decl.local_table) < @backingInt(b.decl.local_table);
            }
            const path_order = pathOrder(a.decl.local_path, b.decl.local_path);
            if (path_order != .eq) return path_order == .lt;
            const name_order = std.mem.order(u8, a.decl.name, b.decl.name);
            if (name_order != .eq) return name_order == .lt;
            return a.start < b.start;
        }
    };

    fn sameLocal(a: *const Declaration, b: *const Declaration) bool {
        return a.local_table == b.local_table and
            std.mem.eql(u8, a.name, b.name) and
            samePath(a.local_path, b.local_path);
    }

    const PositionMode = enum { exported, local };

    fn checkPositionSet(
        self: *Merged,
        tree: *ast.Tree,
        allocator: Allocator,
        container: NodeIndex,
        declarations: []const *const Declaration,
        mode: PositionMode,
        reports: *std.ArrayList(MergedReport),
    ) Error!void {
        if (container != tree.root) return;
        // tsc 只查实例化、非 ambient 的 namespace，与第一个非 ambient 的 class / 函数比
        var earliest: ?*const Declaration = null;
        for (declarations) |declaration| {
            if (mode == .exported and !declaration.exported) continue;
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
        for (declarations) |declaration| {
            if (declaration.kind != .namespace) continue;
            if (mode == .exported) {
                if (!declaration.exported) continue;
            } else {
                if (declaration.exported) continue;
            }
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

    /// TS2484：namespace 里的 `export { x }` 导出的名字已由同一 namespace 的 body 导出。
    ///
    /// tsc 对 module 与 namespace 走同一条检查，但 namespace 的导出符号是 body 里的声明本身，
    /// 所以任何种类的导出声明都算（interface / type alias 也相撞），不需要比类型面。报在最早的
    /// 那条说明符上；名字打印的是它在整组里最先出现的写法。
    fn checkNamespaceSpecifiers(
        _: *Merged,
        tree: *ast.Tree,
        allocator: Allocator,
        group: *MergedGroup,
        reports: *std.ArrayList(MergedReport),
    ) Error!void {
        var names: std.StringHashMapUnmanaged(NameOccurrence) = .empty;
        defer names.deinit(allocator);
        for (group.declarations.items) |declaration| {
            if (declaration.kind != .namespace) continue;
            for (declaration.members.items) |item| {
                const name = switch (item.name) {
                    .text => |text| text,
                    else => continue,
                };
                try occur(
                    allocator,
                    &names,
                    name,
                    tree.span(item.node).start,
                    displayName(tree, item.node),
                    .null,
                );
            }
            for (declaration.specifiers.items) |specifier| {
                if (!declaredIn(tree, group, specifier.local)) continue;
                try occur(
                    allocator,
                    &names,
                    specifier.name,
                    specifier.start,
                    specifier.display,
                    specifier.node,
                );
            }
        }
        var entries = names.iterator();
        while (entries.next()) |entry| {
            const occurrence = entry.value_ptr.*;
            // 只有 namespace 确实导出了这个名字，说明符才有冲突对象
            if (!occurrence.declared) continue;
            const node = occurrence.specifier orelse continue;
            const message = try allocator.print(
                "Export declaration conflicts with exported declaration of '{s}'.",
                .{occurrence.display},
            );
            try reports.append(allocator, .{
                .node = node,
                .start = occurrence.specifier_start,
                .message = message,
                .diagnostic_code = code.export_conflict,
            });
        }
        try checkSpecifierDuplicates(tree, allocator, group, &names, reports);
    }

    /// TS2300：同一个导出名由两条以上的 `export { … }` 说明符写出，而 namespace 的 body
    /// 没有导出过这个名字。tsc 给每条说明符各报一条，文案打印说明符自己写的导出名。
    ///
    /// body 导出过这个名字时由 TS2484 接管：那是「说明符撞上已有导出声明」，不是同一个导出表
    /// 里的重名，两条规则的判据因此互斥。
    fn checkSpecifierDuplicates(
        tree: *const ast.Tree,
        allocator: Allocator,
        group: *const MergedGroup,
        names: *const std.StringHashMapUnmanaged(NameOccurrence),
        reports: *std.ArrayList(MergedReport),
    ) Error!void {
        var counted: std.StringHashMapUnmanaged(u32) = .empty;
        defer counted.deinit(allocator);
        for (group.declarations.items) |declaration| {
            if (declaration.kind != .namespace) continue;
            for (declaration.specifiers.items) |specifier| {
                const entry = try counted.getOrPut(allocator, specifier.name);
                entry.value_ptr.* = if (entry.found_existing) entry.value_ptr.* + 1 else 1;
            }
        }
        if (counted.count() == 0) return;
        for (group.declarations.items) |declaration| {
            if (declaration.kind != .namespace) continue;
            for (declaration.specifiers.items) |specifier| {
                const total = counted.get(specifier.name) orelse continue;
                if (total < 2) continue;
                if (names.get(specifier.name)) |known| {
                    if (known.declared) continue;
                }
                // tsc 锚说明符写出的导出名（`a as b` 在那条 `b` 上），不是整个说明符
                const exported = switch (tree.data(specifier.node)) {
                    .export_specifier => |entry| entry.exported,
                    else => continue,
                };
                const span = tree.span(exported);
                try reports.append(allocator, .{
                    .node = exported,
                    .start = span.start,
                    .message = try allocator.print(
                        "Duplicate identifier '{s}'.",
                        .{specifier.display},
                    ),
                    .diagnostic_code = code.duplicate_identifier,
                });
            }
        }
    }

    /// 说明符的 local 是否在 namespace 体里声明过。tsc 解析不到时报的是找不到名字，
    /// 解析到外层声明时报的是「只有本地声明能导出」，都不是导出冲突。
    fn declaredIn(_: *const ast.Tree, group: *const MergedGroup, name: []const u8) bool {
        for (group.declarations.items) |declaration| {
            if (declaration.kind != .namespace) continue;
            for (declaration.locals.items) |local| {
                if (std.mem.eql(u8, local, name)) return true;
            }
        }
        return false;
    }

    /// 一个名字在 namespace 导出表里的两种出现：最先的写法，和最早的说明符。
    const NameOccurrence = struct {
        /// 最先出现的那条的源码写法，tsc 打印它
        display: []const u8,
        start: u32,
        /// namespace 体导出过这个名字
        declared: bool = false,
        /// 最早的说明符，只有它才可能有 2484
        specifier: ?NodeIndex = null,
        specifier_start: u32 = 0,
    };

    fn occur(
        allocator: Allocator,
        names: *std.StringHashMapUnmanaged(NameOccurrence),
        name: []const u8,
        start: u32,
        display: []const u8,
        specifier: NodeIndex,
    ) Error!void {
        const gop = try names.getOrPut(allocator, name);
        if (!gop.found_existing) {
            gop.value_ptr.* = .{ .display = display, .start = start, .declared = specifier == .null };
        } else {
            gop.value_ptr.declared = gop.value_ptr.declared or specifier == .null;
        }
        if (start < gop.value_ptr.start) {
            gop.value_ptr.display = display;
            gop.value_ptr.start = start;
        }
        if (specifier != .null and
            (gop.value_ptr.specifier == null or start < gop.value_ptr.specifier_start))
        {
            gop.value_ptr.specifier = specifier;
            gop.value_ptr.specifier_start = start;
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
            .duplicate_identifier => try allocator.print("Duplicate identifier '{s}'.", .{text}),
            .block_scoped => try allocator.print(
                "Cannot redeclare block-scoped variable '{s}'.",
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

/// 合并体只在文件、namespace 体，以及函数体 / static block 里成立：后两者里 tsc 另报 TS1235，
/// 但仍按合并后的成员表查冲突。块与 switch 子句里 namespace 不参与合并。
fn mergesInContainer(tree: *const ast.Tree, container: NodeIndex) bool {
    if (container == tree.root) return true;
    return switch (tree.data(container)) {
        .function_body, .static_block => true,
        else => false,
    };
}

/// 成员打印的文本：`prototype` 没有源码声明位，写死它的名字。
fn memberText(tree: *const ast.Tree, item: Member) []const u8 {
    if (item.node == .null) return "prototype";
    return displayName(tree, item.node);
}

/// 名字的源码写法与范围。转义写出的标识符在字符串池里存的是解码后的副本，范围指向池的额外
/// 缓冲，既不是源码位置也不是 tsc 打印的文本；tsc 两处都取源码写法，这里一律回源码取。
const NameText = struct { text: []const u8, span: ast.Span };

fn nameText(tree: *const ast.Tree, node: NodeIndex) NameText {
    const span = switch (tree.data(node)) {
        inline .binding_identifier, .identifier_name, .identifier_reference => |id| nameTokenSpan(
            tree,
            node,
            id.name,
        ),
        else => tree.span(node),
    };
    return .{ .text = tree.source[span.start..span.end], .span = span };
}

/// 名字的 span：绑定标识符节点带着 `: T` 类型标注，tsc 锚在名字本身，而名字字符串落在源码里
/// 时它就是名字 token 的范围。
fn nameTokenSpan(tree: *const ast.Tree, node: NodeIndex, name: ast.String) ast.Span {
    if (name.end <= tree.source.len) return .{ .start = name.start, .end = name.end };
    const start = tree.span(node).start;
    return .{ .start = start, .end = identifierEnd(tree.source, start) };
}

/// 扫出一个标识符 token 的结尾：转义段整段算名字里的一个字符。
fn identifierEnd(source: []const u8, start: u32) u32 {
    var index: usize = start;
    while (index < source.len) {
        const byte = source[index];
        if (byte == '\\' and index + 1 < source.len and source[index + 1] == 'u') {
            index += 2;
            if (index < source.len and source[index] == '{') {
                while (index < source.len and source[index] != '}') index += 1;
                index = @min(index + 1, source.len);
            } else {
                index = @min(index + 4, source.len);
            }
            continue;
        }
        if (byte >= 0x80 or std.ascii.isAlphanumeric(byte) or byte == '_' or byte == '$') {
            index += 1;
            continue;
        }
        break;
    }
    return @intCast(index);
}

/// 名字的范围：绑定标识符节点带着 `: T` 类型标注，tsc 锚在名字本身。
pub fn nameSpan(tree: *const ast.Tree, node: NodeIndex) ast.Span {
    return nameText(tree, node).span;
}

/// 报在名字上的诊断，锚点与文案都取名字本身。
fn reportName(tree: *ast.Tree, node: NodeIndex, message: []const u8, diagnostic_code: u16) Error!void {
    try reportSpan(tree, nameSpan(tree, node), message, diagnostic_code);
}

fn aliasDeclarationSpan(ctx: *const Ctx, node: NodeIndex) ast.Span {
    const tree = ctx.tree;
    if (tree.data(node) == .binding_identifier and tree.data(ctx.path.parent().?) == .ts_import_equals_declaration) {
        return tree.span(ctx.path.ancestor(2).?);
    }
    return exportedDeclarationSpan(tree, node);
}

fn isAliasableExportExpression(tree: *const ast.Tree, expression: NodeIndex) bool {
    if (tree.data(expression) == .class) return true;
    var node = expression;
    while (true) switch (tree.data(node)) {
        .identifier_reference => return true,
        .member_expression => |member| {
            if (member.computed or tree.data(member.property) != .identifier_name) return false;
            node = member.object;
        },
        else => return false,
    };
}

fn exportAssignmentExpression(tree: *const ast.Tree, node: NodeIndex) ?NodeIndex {
    return switch (tree.data(node)) {
        .ts_export_assignment => |assignment| assignment.expression,
        .export_default_declaration => |decl| if (tree.data(decl.declaration).isExpression()) decl.declaration else null,
        else => null,
    };
}

/// 2323 锚在导出声明的名字上。`export default` 的三种写法各有其位：具名声明锚名字本身，
/// 匿名声明没有名字、锚 `export` 关键字，`export default <表达式>` 锚整条语句。
fn exportedDeclarationSpan(tree: *const ast.Tree, node: NodeIndex) ast.Span {
    if (tree.data(node) != .export_default_declaration) return nameSpan(tree, node);
    const declaration = tree.data(node).export_default_declaration.declaration;
    const name = switch (tree.data(declaration)) {
        .class => |cls| cls.id,
        .function => |func| func.id,
        .ts_interface_declaration => |decl| decl.id,
        else => return tree.span(node),
    };
    if (name != .null) return nameSpan(tree, name);
    const start = tree.span(node).start;
    return .{ .start = start, .end = @min(start + "export".len, @as(u32, @intCast(tree.source.len))) };
}

/// 报错锚点的文本：tsc 打印源码里的写法，转义写出的标识符也是原样。
fn displayName(tree: *const ast.Tree, node: NodeIndex) []const u8 {
    return nameText(tree, node).text;
}

fn bindingText(tree: *const ast.Tree, node: NodeIndex) []const u8 {
    return switch (tree.data(node)) {
        .binding_identifier => |id| tree.string(id.name),
        else => "",
    };
}

/// ambient module / augmentation 的带引号模块名按解码后的文本比较，引号样式不参与身份。
fn ambientModuleName(tree: *const ast.Tree, id: NodeIndex) ?[]const u8 {
    return switch (tree.data(id)) {
        .string_literal => |literal| tree.string(literal.value),
        else => null,
    };
}

/// 声明是否进当前容器的导出符号：显式 `export` 或 binder 的隐式导出上下文
/// （ambient 体且没有独立 export 声明）。
fn declarationExportedFromContainer(ctx: *const Ctx) bool {
    if (ctx.symbols.export_state != .none) return true;
    const index = @backingInt(ctx.symbols.pending.scope);
    const contexts = ctx.symbols.export_contexts.items;
    if (index >= contexts.len or !contexts[index]) return false;
    return !ctx.symbols.pending.flags.intersects(Symbol.any_import);
}

/// `ts_qualified_name` 的右段是 `identifier_name`，头段是 `binding_identifier`。
fn namespaceSegmentText(tree: *const ast.Tree, node: NodeIndex) []const u8 {
    return switch (tree.data(node)) {
        .binding_identifier => |id| tree.string(id.name),
        .identifier_name => |id| tree.string(id.name),
        else => "",
    };
}

/// `namespace A.B.C` 的名字：最后一段是声明名，前几段并入外层名字链。段数不设上限，
/// 名字链按输入线性收集（tsc 对任意长的点分名照常做合并判定）。
const NamespaceName = struct {
    leading: []const []const u8 = &.{},
    /// 最后一段的标识符节点
    node: NodeIndex,
    name: []const u8 = "",
    /// 第一段：外层名字链在父容器里的声明名
    head_node: NodeIndex = .null,
    head_name: []const u8 = "",
};

/// 带引号的模块名不参与类与命名空间的合并，返回 `null`。
fn namespaceName(tree: *const ast.Tree, allocator: Allocator, id: NodeIndex) Error!?NamespaceName {
    var parts: std.ArrayList([]const u8) = .empty;
    errdefer parts.deinit(allocator);
    var node: NodeIndex = .null;
    var current = id;
    while (tree.data(current) == .ts_qualified_name) {
        const qualified = tree.data(current).ts_qualified_name;
        const part = namespaceSegmentText(tree, qualified.right);
        if (part.len == 0) return null;
        if (node == .null) node = qualified.right;
        try parts.append(allocator, part);
        current = qualified.left;
    }
    const head = namespaceSegmentText(tree, current);
    if (head.len == 0) return null;
    if (parts.items.len == 0) {
        return .{ .node = current, .name = head, .head_node = current, .head_name = head };
    }
    try parts.append(allocator, head);
    // parts 由内往外，倒过来才是名字链
    const owned = try parts.toOwnedSlice(allocator);
    std.mem.reverse([]const u8, owned);
    return .{
        .leading = owned[0 .. owned.len - 1],
        .node = node,
        .name = owned[owned.len - 1],
        .head_node = current,
        .head_name = head,
    };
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

/// 有独立 export 语句的 ambient namespace 只导出显式列出的成员；隐式导出是逐个声明体的事实。
fn namespaceMembers(
    tree: *const ast.Tree,
    allocator: Allocator,
    decl: ast.TSModuleDeclaration,
    ambient: bool,
    out: *Declaration,
) Error!void {
    if (decl.body == .null) return;
    const block = switch (tree.data(decl.body)) {
        .ts_module_block => |body| body,
        else => return,
    };
    const statements = tree.extra(block.body);
    const implicit = ambient and !hasStandaloneExport(tree, statements);
    for (statements) |statement| {
        var node = statement;
        var exported = implicit;
        switch (tree.data(statement)) {
            .export_single_declaration => |declaration| {
                exported = true;
                node = declaration.declaration;
            },
            .export_named_declaration => |declaration| {
                // `export { a }` 要等成员的导出表齐了才判得了。
                if (declaration.source == .null) {
                    try namespaceSpecifiers(tree, allocator, declaration, out);
                }
                continue;
            },
            else => {},
        }
        // 不导出的声明也进 locals：说明符可以把它导出成别的名字
        try addLocalNames(tree, allocator, out, node);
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
                        &out.members,
                        tree.data(declarator).variable_declarator.id,
                        kind,
                    );
                }
            },
            .function => |func| if (func.type != .function_expression) {
                try addNameMember(tree, allocator, &out.members, func.id, .function);
            },
            .class => |class| if (class.type == .class_declaration) {
                try addNameMember(tree, allocator, &out.members, class.id, .class);
            },
            .ts_enum_declaration => |enumeration| try addNameMember(
                tree,
                allocator,
                &out.members,
                enumeration.id,
                if (enumeration.is_const) .const_enum else .regular_enum,
            ),
            .ts_module_declaration => |module| {
                const resolved = try namespaceName(tree, allocator, module.id) orelse continue;
                // 父容器的成员是名字链的第一段；只有类型声明的 namespace 不占值空间，与
                // class 的静态成员不相撞，它占哪一边要等它自己的声明被访问时才知道
                try out.members.append(allocator, .{
                    .name = .{ .text = resolved.head_name },
                    .node = resolved.head_node,
                    .kind = .namespace_module,
                });
            },
            .ts_interface_declaration => |declaration| try addNameMember(
                tree,
                allocator,
                &out.members,
                declaration.id,
                .interface,
            ),
            .ts_type_alias_declaration => |declaration| try addNameMember(
                tree,
                allocator,
                &out.members,
                declaration.id,
                .type_alias,
            ),
            else => {},
        }
    }
}

fn hasStandaloneExport(tree: *const ast.Tree, statements: []const NodeIndex) bool {
    for (statements) |statement| switch (tree.data(statement)) {
        .export_named_declaration, .export_all_declaration, .ts_export_assignment => return true,
        .export_default_declaration => |default| if (tree.data(default.declaration).isExpression()) return true,
        else => {},
    };
    return false;
}

/// 一个声明在 namespace 体里声明的名字，供说明符的 local 解析用。
fn addLocalNames(
    tree: *const ast.Tree,
    allocator: Allocator,
    out: *Declaration,
    node: NodeIndex,
) Error!void {
    switch (tree.data(node)) {
        .variable_declaration => |declaration| {
            for (tree.extra(declaration.declarators)) |declarator| {
                const id = tree.data(declarator).variable_declarator.id;
                if (bindingText(tree, id).len != 0) try out.locals.append(allocator, bindingText(tree, id));
            }
        },
        .function => |func| try addLocal(tree, allocator, out, func.id),
        .class => |class| try addLocal(tree, allocator, out, class.id),
        .ts_enum_declaration => |declaration| try addLocal(tree, allocator, out, declaration.id),
        .ts_module_declaration => |declaration| {
            var head = declaration.id;
            while (tree.data(head) == .ts_qualified_name) head = tree.data(head).ts_qualified_name.left;
            try addLocal(tree, allocator, out, head);
        },
        .ts_interface_declaration => |declaration| try addLocal(tree, allocator, out, declaration.id),
        .ts_type_alias_declaration => |declaration| try addLocal(tree, allocator, out, declaration.id),
        else => {},
    }
}

fn addLocal(tree: *const ast.Tree, allocator: Allocator, out: *Declaration, node: NodeIndex) Error!void {
    if (node == .null) return;
    const name = bindingText(tree, node);
    if (name.len == 0) return;
    try out.locals.append(allocator, name);
}

/// namespace 体里一条 `export { local as name }` 的导出名，比较与打印都取源码写法。
fn namespaceSpecifiers(
    tree: *const ast.Tree,
    allocator: Allocator,
    declaration: ast.ExportNamedDeclaration,
    out: *Declaration,
) Error!void {
    for (tree.extra(declaration.specifiers)) |node| {
        const specifier = switch (tree.data(node)) {
            .export_specifier => |specifier| specifier,
            else => continue,
        };
        const name = exportedNameText(tree, specifier.exported);
        if (name.len == 0) continue;
        const local = exportedNameText(tree, specifier.local);
        if (local.len == 0) continue;
        try out.specifiers.append(allocator, .{
            .name = name,
            .local = local,
            .display = nameText(tree, specifier.exported).text,
            .node = node,
            .start = tree.span(node).start,
        });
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

/// `const enum` 与同名 namespace 在同一组里就是合并失败。导出与否不同的组合里，只有「本地
/// const enum × 导出 namespace」按合并失败报 2567，其余（含导出的 const enum × 本地
/// namespace）tsc 报的是 TS2395，不在这里。
fn enumMergeReported(group: *const Merged.MergedGroup) bool {
    for (group.declarations.items) |enumeration| {
        if (enumeration.kind != .enumeration or !enumeration.const_enum) continue;
        for (group.declarations.items) |namespace| {
            if (namespace.kind != .namespace) continue;
            if (!(enumeration.exported and !namespace.exported)) return true;
        }
    }
    return false;
}

/// TS2481：`var` 与同一可见范围里的块级声明同名。
///
/// tsc 在 `checkVariableDeclaration` 里解析 `var` 的名字：解析到的符号不是 `var` 自己、是块级
/// 变量，且它的声明不在函数体、模块体、模块或源文件这一层时，`var` 逃不出这块词法声明，报在
/// `var` 的名字上。函数体里的 `let x; var x` 因此只有 2451。
/// `import x = A.B` 的 head 解析到的成员表结论。
const MemberTest = enum { absent, present, unknown };

/// TS2702：`import x = A.B` 的 head 只表示类型，却被当成 namespace 用。
///
/// tsc 只在 head 的类型里找不到右边那个名字时才报这条；找得到时报的是 TS2713
/// （`Cannot access 'A.B' because 'A' is a type, but not a namespace`）。成员表在本文件里
/// 读不全的形态一律沉默：interface 会与别的声明合并、class 的实例成员还带参数属性、
/// 别名指向的不是对象字面量 —— 那些都留给别的判定，宁可不报也不猜。
pub fn checkImportAlias(
    tree: *const ast.Tree,
    allocator: Allocator,
    symbols: *const binder.SymbolTracker,
    aliases: *const std.StringHashMapUnmanaged(NodeIndex),
    node: NodeIndex,
    out: *std.ArrayList(ast.Diagnostic),
) Error!void {
    const alias = switch (tree.data(node)) {
        .ts_import_equals_declaration => |alias| alias,
        else => return,
    };
    var head = alias.module_reference;
    var first_right: NodeIndex = .null;
    var parts: u32 = 0;
    while (tree.data(head) == .ts_qualified_name) {
        const qualified = tree.data(head).ts_qualified_name;
        if (parts == 0) first_right = qualified.right;
        parts += 1;
        head = qualified.left;
    }
    // `require("m")` 与更深的限定名（第二段之后要不要名字未建模）都不判
    if (tree.data(head) != .identifier_reference or parts > 1) return;
    const name = exportedNameText(tree, head);
    if (name.len == 0) return;
    const id = symbols.binding(scope.module_scope, name) orelse
        symbols.binding(.root, name) orelse return;
    const flags = symbols.symbol(id).flags;
    // 只有顶层 type alias 的成员表在本文件里读得全
    if (!flags.type_alias or flags.class or flags.interface) return;
    const target = aliases.get(name) orelse return;
    if (parts == 1) {
        const member = typeLiteralMember(tree, target, exportedNameText(tree, first_right));
        if (member != .absent) return;
    }
    const span = tree.span(head);
    if (span.end - span.start != name.len) return;
    try out.append(allocator, .{
        .span = span,
        .code = code.only_type_as_namespace,
        .layer = .semantic,
        .message = try allocator.print(
            "'{s}' only refers to a type, but is being used as a namespace here.",
            .{name},
        ),
    });
}

/// 对象字面量类型里有没有这个名字。表读不全（计算键、索引签名、别的节点）就算 unknown。
fn typeLiteralMember(tree: *const ast.Tree, node: NodeIndex, name: []const u8) MemberTest {
    const members = switch (tree.data(node)) {
        .ts_type_literal => |literal| tree.extra(literal.members),
        else => return .unknown,
    };
    for (members) |member| {
        const key = switch (tree.data(member)) {
            .ts_property_signature => |signature| signature.key,
            .ts_method_signature => |signature| signature.key,
            // 索引签名让任何名字都可能存在
            .ts_index_signature => return .unknown,
            .ts_call_signature_declaration, .ts_construct_signature_declaration => continue,
            else => return .unknown,
        };
        switch (tree.data(key)) {
            .identifier_name => |id| {
                if (std.mem.eql(u8, tree.string(id.name), name)) return .present;
            },
            .string_literal => |literal| {
                if (std.mem.eql(u8, tree.string(literal.value), name)) return .present;
            },
            else => return .unknown,
        }
    }
    return .absent;
}

/// 一个绑定名的声明事实；重声明与 TS2481 共用按 tsc binder 顺序重建的名字表。
pub const HoistDecl = struct {
    name: []const u8,
    node: NodeIndex,
    pending: binder.SymbolTracker.PendingBinding,
    decl_scope: scope.ScopeId,
    /// tsc 在语句表里先绑函数声明，决定冲突时谁占据名字表
    function_first: bool,
    start: u32,
};

/// 函数体在 tsc 里与参数共用同一个 locals 表，yuku 把它分成了 function/function_body 两层。
pub fn hoistTable(ctx: *const Ctx, scope_id: scope.ScopeId) scope.ScopeId {
    const entry = ctx.scope.get(scope_id);
    if (entry.kind == .function_body) return entry.parent;
    return scope_id;
}

/// namespace 体导出成员在 tsc 里共用命名空间符号的表，局部成员按体分开；
/// yuku binder 的符号身份正好对应这两张表，用它做键把跨体导出并到一组。
const ts_module_table_bit: u32 = 1 << 31;

fn tableKey(ctx: *const Ctx, scope_id: scope.ScopeId, name: []const u8) u32 {
    const entry = ctx.scope.get(scope_id);
    if (entry.kind == .ts_module) {
        if (ctx.symbols.ownBinding(scope_id, name)) |sym| {
            return ts_module_table_bit | @as(u32, @intCast(@backingInt(sym)));
        }
    }
    return @as(u32, @intCast(@backingInt(hoistTable(ctx, scope_id))));
}

/// 声明将要落入的表；跨表重声明的 suppress 判断用它。
pub fn declarationTableKey(ctx: *const Ctx, scope_id: scope.ScopeId, name: []const u8) u32 {
    return tableKey(ctx, scope_id, name);
}

/// 已有符号占据的表。
pub fn symbolTableKey(ctx: *const Ctx, symbol_id: binder.SymbolId) u32 {
    const sym = ctx.symbols.symbol(symbol_id);
    if (ctx.scope.get(sym.scope).kind == .ts_module) {
        return ts_module_table_bit | @as(u32, @intCast(@backingInt(symbol_id)));
    }
    return @as(u32, @intCast(@backingInt(hoistTable(ctx, sym.scope))));
}

/// tsc 的 namesShareScope：块级声明落在函数体、模块体、模块或源文件这一层时不报 TS2481。
fn sharesHoistScope(kind: scope.Scope.Kind) bool {
    return switch (kind) {
        .global, .module, .function, .function_body, .ts_module => true,
        else => false,
    };
}

pub const HoistConflict = struct { node: NodeIndex, code: u16 };

pub const HoistGroup = struct {
    first_node: NodeIndex,
    first_flags: Symbol.Flags,
    name: []const u8,
    conflicts: []HoistConflict,
};

pub const HoistEntry = struct {
    table: u32,
    name: []const u8,
    flags: Symbol.Flags,
    /// 建立块级变量位的那条声明，文案取它的源码写法
    block_node: NodeIndex,
    block_scope: scope.ScopeId,
};

pub const Tables = struct {
    allocator: Allocator,
    groups: []HoistGroup = &.{},
    entries: []HoistEntry = &.{},
    /// 已由表模型结算（含故意压掉）的声明节点，事件闭包只处理以外的
    covered: std.AutoHashMapUnmanaged(NodeIndex, void) = .empty,

    pub fn deinit(self: *Tables) void {
        for (self.groups) |group| self.allocator.free(group.conflicts);
        self.allocator.free(self.groups);
        self.allocator.free(self.entries);
        self.covered.deinit(self.allocator);
        self.* = undefined;
    }
};

const HoistSortable = struct {
    rec: HoistDecl,
    table: u32,
};

fn hoistLessThan(_: void, a: HoistSortable, b: HoistSortable) bool {
    if (a.table != b.table) return a.table < b.table;
    switch (std.mem.order(u8, a.rec.name, b.rec.name)) {
        .lt => return true,
        .gt => return false,
        .eq => {},
    }
    if (a.rec.function_first != b.rec.function_first) return a.rec.function_first;
    if (a.rec.start != b.rec.start) return a.rec.start < b.rec.start;
    return @backingInt(a.rec.node) < @backingInt(b.rec.node);
}

fn hoistKeyOrder(entry_table: u32, entry_name: []const u8, table: u32, name: []const u8) std.math.Order {
    if (entry_table < table) return .lt;
    if (entry_table > table) return .gt;
    return std.mem.order(u8, entry_name, name);
}

fn findHoistEntry(entries: []const HoistEntry, table: u32, name: []const u8) ?*const HoistEntry {
    var lo: usize = 0;
    var hi: usize = entries.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        switch (hoistKeyOrder(entries[mid].table, entries[mid].name, table, name)) {
            .lt => lo = mid + 1,
            .gt => hi = mid,
            .eq => return &entries[mid],
        }
    }
    return null;
}

fn conflictSlot(diagnostic_code: u16) usize {
    return switch (diagnostic_code) {
        code.duplicate_identifier => 0,
        code.block_scoped_redeclaration => 1,
        code.enum_merge => 2,
        else => unreachable,
    };
}

/// 按 tsc binder 的顺序重建名字表：同一张表同名的一组声明里，函数先绑、按源码顺序合并/冲突，
/// 冲突对按当时表里的符号 flags 选 2300/2451/2567 并覆盖表里已有声明与本次声明。
pub fn buildHoistTables(
    allocator: Allocator,
    ctx: *const Ctx,
    decls: []const HoistDecl,
) Error!Tables {
    var tables: Tables = .{ .allocator = allocator };
    if (decls.len == 0) return tables;
    const items = try allocator.alloc(HoistSortable, decls.len);
    defer allocator.free(items);
    for (decls, 0..) |decl, index| {
        items[index] = .{
            .rec = decl,
            .table = tableKey(ctx, decl.pending.scope, decl.name),
        };
    }
    std.mem.sort(HoistSortable, items, {}, hoistLessThan);

    var groups: std.ArrayList(HoistGroup) = .empty;
    var entries: std.ArrayList(HoistEntry) = .empty;
    var index: usize = 0;
    while (index < items.len) {
        const table = items[index].table;
        const name = items[index].rec.name;
        var end = index + 1;
        while (end < items.len and items[end].table == table and
            std.mem.eql(u8, items[end].rec.name, name))
        {
            end += 1;
        }
        const group_items = items[index..end];

        var first_node = group_items[0].rec.node;
        var first_flags = group_items[0].rec.pending.flags;
        var first_start = group_items[0].rec.start;
        var has_function = false;
        var has_class = false;
        var has_conflict_decl = false;
        var last_variable_start: u32 = 0;
        for (group_items) |item| {
            const flags = item.rec.pending.flags;
            if (item.rec.start < first_start) {
                first_start = item.rec.start;
                first_node = item.rec.node;
                first_flags = flags;
            }
            if (flags.function) has_function = true;
            if (flags.class) has_class = true;
            if (flags.block_scoped_var or flags.function_scoped_var or
                flags.regular_enum or flags.const_enum)
            {
                has_conflict_decl = true;
                if ((flags.block_scoped_var or flags.function_scoped_var) and
                    item.rec.start > last_variable_start)
                {
                    last_variable_start = item.rec.start;
                }
            }
        }
        // class 与函数在 tsc 里直接合并（2813/2814）；只有组里还有变量/枚举冲突时才发重声明
        const merge_group = has_function and has_class and !has_conflict_decl;

        const codes = try allocator.alloc(u16, group_items.len);
        defer allocator.free(codes);
        @memset(codes, 0);
        var stored: std.ArrayList(usize) = .empty;
        defer stored.deinit(allocator);
        var watermark: [3]usize = .{ 0, 0, 0 };
        var flags: Symbol.Flags = .{};
        var started = false;
        var block_node: NodeIndex = .null;
        var block_scope: scope.ScopeId = .none;
        var any_pair = false;

        for (group_items, 0..) |item, k| {
            const pending = item.rec.pending;
            if (!started) {
                started = true;
                flags = pending.flags;
                if (flags.block_scoped_var) {
                    block_node = item.rec.node;
                    block_scope = pending.scope;
                }
                try stored.append(allocator, k);
                continue;
            }
            if (pending.conflicts(flags)) {
                any_pair = true;
                if (merge_group) continue;
                // 函数先绑后，排在最后一条冲突变量之后的 class 不被 tsc 的冲突诊断看见
                if (has_function and pending.flags.class and
                    item.rec.start >= last_variable_start) continue;
                const enum_conflict = flags.regular_enum or flags.const_enum or
                    pending.flags.regular_enum or pending.flags.const_enum;
                const diagnostic_code: u16 = if (enum_conflict)
                    code.enum_merge
                else if (flags.block_scoped_var)
                    code.block_scoped_redeclaration
                else
                    code.duplicate_identifier;
                const slot = conflictSlot(diagnostic_code);
                const bit: u16 = @as(u16, 1) << @intCast(slot);
                while (watermark[slot] < stored.items.len) : (watermark[slot] += 1) {
                    codes[stored.items[watermark[slot]]] |= bit;
                }
                codes[k] |= bit;
            } else {
                var merged = flags.merge(pending.flags);
                merged.ambient = flags.ambient and pending.flags.ambient;
                flags = merged;
                if (flags.block_scoped_var and block_node == .null) {
                    block_node = item.rec.node;
                    block_scope = pending.scope;
                }
                try stored.append(allocator, k);
            }
        }
        if (any_pair) {
            for (group_items) |item| try tables.covered.put(allocator, item.rec.node, {});
        }
        try entries.append(allocator, .{
            .table = table,
            .name = name,
            .flags = flags,
            .block_node = block_node,
            .block_scope = block_scope,
        });
        var count: usize = 0;
        for (codes) |mask| {
            if (mask & 1 != 0) count += 1;
            if (mask & 2 != 0) count += 1;
            if (mask & 4 != 0) count += 1;
        }
        if (count > 0) {
            const conflict_list = try allocator.alloc(HoistConflict, count);
            var at: usize = 0;
            for (group_items, codes) |item, mask| {
                if (mask & 1 != 0) {
                    conflict_list[at] = .{ .node = item.rec.node, .code = code.duplicate_identifier };
                    at += 1;
                }
                if (mask & 2 != 0) {
                    conflict_list[at] = .{ .node = item.rec.node, .code = code.block_scoped_redeclaration };
                    at += 1;
                }
                if (mask & 4 != 0) {
                    conflict_list[at] = .{ .node = item.rec.node, .code = code.enum_merge };
                    at += 1;
                }
            }
            try groups.append(allocator, .{
                .first_node = first_node,
                .first_flags = first_flags,
                .name = name,
                .conflicts = conflict_list,
            });
        }
        index = end;
    }
    tables.groups = try groups.toOwnedSlice(allocator);
    tables.entries = try entries.toOwnedSlice(allocator);
    return tables;
}

/// TS2481：`var` 与同一可见范围里的块级声明同名。
///
/// tsc 在绑定完成后由 `checkVarDeclaredNamesNotShadowed` 从 `var` 所在位置按 Variable 语义
/// 往外解析名字：函数声明在语句表里先绑，非变量声明占住表就让解析继续往外；解析到块级变量
/// 且其声明不落在函数体 / 模块体 / 模块 / 源文件这一层时，报在 `var` 的名字上。
pub fn reportHoistingVars(
    tree: *const ast.Tree,
    allocator: Allocator,
    ctx: *const Ctx,
    decls: []const HoistDecl,
    entries: []const HoistEntry,
    out: *std.ArrayList(ast.Diagnostic),
) Error!void {
    if (decls.len == 0 or entries.len == 0) return;
    const max_steps = ctx.scope.scopes.items.len + 1;
    for (decls) |decl| {
        if (!decl.pending.flags.isHoistingVar()) continue;
        var cursor = decl.decl_scope;
        var steps: usize = 0;
        while (cursor != .none and steps <= max_steps) : (steps += 1) {
            const table_scope = hoistTable(ctx, cursor);
            if (findHoistEntry(entries, tableKey(ctx, cursor, decl.name), decl.name)) |entry| {
                if (entry.flags.block_scoped_var) {
                    if (!sharesHoistScope(ctx.scope.get(entry.block_scope).kind)) {
                        const spelled = nameText(tree, entry.block_node).text;
                        const message = try allocator.print(
                            "Cannot initialize outer scoped variable '{s}' in the same scope as" ++
                                " block scoped declaration '{s}'.",
                            .{ spelled, spelled },
                        );
                        try out.append(allocator, .{
                            .message = message,
                            .span = nameText(tree, decl.node).span,
                            .layer = .semantic,
                            .code = code.static_block_variable,
                        });
                    }
                    break;
                }
                if (entry.flags.function_scoped_var) break;
            }
            const parent = ctx.scope.get(table_scope).parent;
            if (parent == cursor) break;
            cursor = parent;
        }
    }
}

fn report(tree: *ast.Tree, key: NodeIndex, message: []const u8, diagnostic_code: u16) Error!void {
    try reportSpan(tree, tree.span(key), message, diagnostic_code);
}

fn reportSpan(tree: *ast.Tree, span: ast.Span, message: []const u8, diagnostic_code: u16) Error!void {
    std.debug.assert(diagnostic_code != 0);
    try tree.addDiagnostic(.{
        .message = message,
        .span = span,
        .layer = .semantic,
        .code = diagnostic_code,
    });
}
