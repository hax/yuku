const std = @import("std");
const parser = @import("parser");
const helpers = @import("../helpers.zig");

const ast = parser.ast;
const semantic = parser.semantic;
const traverser = parser.traverser;
const testing = std.testing;
const Node = ast.NodeIndex;
const SymbolId = semantic.SymbolId;
const ScopeId = semantic.ScopeId;
const ScopeKind = semantic.Scope.Kind;
const Analyzed = helpers.Analyzed;

fn at(tree: *const ast.Tree, tag: ast.NodeTag, context: []const u8, text: []const u8) !Node {
    const start = (std.mem.indexOf(u8, tree.source, context) orelse return error.MissingContext) +
        (std.mem.indexOf(u8, context, text) orelse return error.MissingText);
    for (tree.nodes.items(.span), tree.nodes.items(.data), 0..) |span, data, i| {
        if (data == tag and span.start == start and span.end == start + text.len) return @fromBackingInt(@intCast(i));
    }
    std.debug.print("未找到 {s} 节点：{s} ({s})\n", .{ @tagName(tag), text, context });
    return error.MissingNode;
}

fn leaf(tree: *const ast.Tree, context: []const u8, spelling: []const u8) !Node {
    return at(tree, .private_identifier, context, spelling);
}

fn classScope(a: *const Analyzed, class_node: Node) !ScopeId {
    const cls = a.tree.data(class_node);
    try testing.expect(cls == .class and cls.class.body != .null);
    const body = cls.class.body;
    try testing.expect(a.tree.data(body) == .class_body);
    const scope_id = a.sem.scopeOf(body);
    const scope = a.sem.scopes.get(scope_id);
    const parent = a.sem.scopes.get(scope.parent);
    try testing.expectEqual(ScopeKind.class_body, scope.kind);
    try testing.expectEqual(ScopeKind.class, parent.kind);
    try testing.expectEqual(body, scope.node);
    try testing.expectEqual(class_node, parent.node);
    try testing.expectEqual(a.sem.scopeOf(class_node), scope.parent);
    try testing.expectEqual(parent.hoist_target, scope.hoist_target);
    try testing.expect(scope.flags.strict and parent.flags.strict);
    try testing.expectEqual(class_node, a.sem.parentOf(body).?);
    return scope_id;
}

fn declaration(a: *const Analyzed, keys: []const Node, name: []const u8) !SymbolId {
    const id = a.sem.symbolOf(keys[0]) orelse return error.MissingPrivateSymbol;
    const sym = a.sem.symbol(id);
    try testing.expectEqualStrings(name, a.tree.string(sym.name));
    try testing.expectEqual(semantic.Symbol.Flags{ .private_name = true }, sym.flags);
    try testing.expect(!sym.flags.visibleIn(.any));
    try testing.expectEqual(ScopeKind.class_body, a.sem.scopes.get(sym.scope).kind);
    try testing.expectEqual(id, a.sem.bindingKey(sym.scope, .{ .private_name = name }).?);
    try testing.expect(a.sem.bindingKey(a.sem.scopes.get(sym.scope).parent, .{ .private_name = name }) == null);
    try testing.expectEqualSlices(Node, keys, a.sem.decls(id));
    for (keys) |node| {
        try testing.expect(a.tree.data(node) == .private_identifier);
        try testing.expectEqual(id, a.sem.symbolOf(node).?);
        try testing.expect(a.sem.referenceOf(node) == null);
        try testing.expectEqual(sym.scope, a.sem.scopeOf(node));
    }
    return id;
}

fn reference(a: *const Analyzed, node: Node, id: SymbolId, space: semantic.Reference.Space, write: bool) !void {
    const data = a.tree.data(node);
    try testing.expect(data == .private_identifier);
    const ref_id = a.sem.referenceOf(node) orelse return error.MissingPrivateReference;
    const ref = a.sem.reference(ref_id);
    try testing.expectEqual(node, ref.node);
    try testing.expectEqual(a.sem.scopeOf(node), ref.scope);
    try testing.expectEqual(data.private_identifier.name, ref.name);
    try testing.expectEqual(semantic.Reference.Flags{
        .private_name = true,
        .space = space,
        .type_position = space == .typeof,
        .write = write,
    }, ref.flags);
    try testing.expectEqual(id, ref.symbol);
    const expected = if (id == .none) null else id;
    try testing.expectEqual(expected, a.sem.symbolOf(node));
    const key: semantic.NameKey = .{ .private_name = a.tree.string(ref.name) };
    try testing.expectEqual(expected, a.sem.lookupKey(ref.scope, key, space));
    if (id != .none) try testing.expect(std.mem.indexOfScalar(semantic.ReferenceId, a.sem.uses(id), ref_id) != null);
}

fn use(a: *const Analyzed, context: []const u8, id: SymbolId, write: bool) !void {
    const node = try leaf(&a.tree, context, "#x");
    try reference(a, node, id, .value, write);
}

fn diagnosticAt(tree: *const ast.Tree, node: Node, message: []const u8) !void {
    const span = tree.span(node);
    for (tree.diagnostics.items) |diag| {
        if (std.meta.eql(diag.span, span) and std.mem.eql(u8, diag.message, message)) return;
    }
    std.debug.print("在 {d}..{d} 缺少诊断：{s}\n", .{ span.start, span.end, message });
    return error.MissingDiagnostic;
}

const undeclared = "Private field '#x' must be declared in an enclosing class";

test "private symbols isolate categories and keep all declarations in source order" {
    var a = try helpers.analyzeAllowErrors(
        \\const x = 0;
        \\export { x as "#x" };
        \\class C {
        \\  "#x" = 1; private y = 2; accessor #auto = 3;
        \\  static use(c: C) { return [x, c.#x, c.#arguments, c.#auto]; }
        \\  get #\u0078() { return 1; } set #x(v: number) {}
        \\  static #x = 2; #x = 3; #arguments;
        \\  #m(n: number): number; #m(s: string): string; #m(v: any) { return v; }
        \\  read() { return this.#x; }
        \\  inspect() { enum E { "#x" = 1, x = 2 }; return this.#x + E["#x"]; }
        \\}
    , .{ .lang = .ts, .source_type = .module });
    defer a.deinit();
    const tree = &a.tree;
    const escaped = try leaf(tree, "get #\\u0078", "#\\u0078");
    const setter = try leaf(tree, "set #x", "#x");
    const static = try leaf(tree, "static #x = 2", "#x");
    const duplicate = try leaf(tree, "#x = 3;", "#x");
    const x = try declaration(&a, &.{ escaped, setter, static, duplicate }, "x");
    const methods = [_]Node{
        try leaf(tree, "#m(n:", "#m"),
        try leaf(tree, "#m(s:", "#m"),
        try leaf(tree, "#m(v:", "#m"),
    };
    for (methods, [_]bool{ false, false, true }) |key, has_body| {
        const member = tree.data(a.sem.parentOf(key).?);
        try testing.expect(member == .method_definition);
        try testing.expectEqual(has_body, tree.data(member.method_definition.value).function.body != .null);
    }
    const m = try declaration(&a, &methods, "m");
    const auto_key = try leaf(tree, "accessor #auto", "#auto");
    try testing.expect(tree.data(a.sem.parentOf(auto_key).?).property_definition.accessor);
    const auto = try declaration(&a, &.{auto_key}, "auto");
    const args = try declaration(&a, &.{try leaf(tree, "#arguments;", "#arguments")}, "arguments");
    const cx = try leaf(tree, "c.#x", "#x");
    try testing.expect(tree.data(escaped).private_identifier.name.start != tree.data(cx).private_identifier.name.start);
    try reference(&a, cx, x, .value, false);
    try reference(&a, try leaf(tree, "c.#arguments", "#arguments"), args, .value, false);
    try reference(&a, try leaf(tree, "c.#auto", "#auto"), auto, .value, false);
    try use(&a, "return this.#x;", x, false);
    const local = try at(tree, .identifier_reference, "return [x,", "x");
    const exported_x = a.sem.symbolOf(try a.bindingNamed("x")) orelse return error.MissingOrdinarySymbol;
    try testing.expectEqual(exported_x, a.sem.symbolOf(local).?);
    try testing.expectEqual(exported_x, a.sem.lookup(a.sem.scopeOf(cx), "x", .value).?);
    try testing.expect(a.sem.binding(a.sem.symbol(x).scope, "x") == null);
    try testing.expect(a.sem.lookup(a.sem.scopeOf(cx), "#x", .any) == null);
    try testing.expect(a.sem.lookupKey(a.sem.scopeOf(cx), .{ .private_name = "x" }, .type) == null);
    try testing.expect(a.sem.lookupKey(a.sem.scopeOf(cx), .{ .private_name = "x" }, .namespace) == null);
    try testing.expectEqual(x, a.sem.lookupKey(a.sem.scopeOf(cx), .{ .private_name = "x" }, .any).?);

    const enum_node = try at(tree, .ts_enum_declaration, "enum E { \"#x\" = 1, x = 2 }", "enum E { \"#x\" = 1, x = 2 }");
    const enumeration = tree.data(enum_node).ts_enum_declaration;
    const enum_scope = a.sem.scopeOf(enumeration.body);
    const quoted = a.sem.binding(enum_scope, "#x") orelse return error.MissingQuotedBinding;
    try testing.expect(a.sem.symbol(quoted).flags.enum_member and !a.sem.symbol(quoted).flags.private_name);
    try testing.expectEqual(quoted, a.sem.member(a.sem.symbolOf(enumeration.id).?, "#x", .any).?);
    try testing.expect(a.sem.bindingKey(enum_scope, .{ .private_name = "x" }) == null);
    try testing.expectEqual(x, a.sem.lookupKey(enum_scope, .{ .private_name = "x" }, .value).?);
    for ([_]Node{
        try at(tree, .string_literal, "\"#x\" = 1; private", "\"#x\""),
        try at(tree, .identifier_name, "private y =", "y"),
        try at(tree, .string_literal, "as \"#x\"", "\"#x\""),
    }) |node| {
        try testing.expect(a.sem.symbolOf(node) == null and a.sem.referenceOf(node) == null);
    }
    const records = try semantic.module_record.collect(tree, &a.sem);
    try testing.expectEqual(@as(usize, 1), records.exports.len);
    try testing.expectEqualStrings("#x", tree.string(records.exports[0].name));
    try testing.expectEqual(exported_x, records.exports[0].symbol);

    var bindings = a.sem.bindings(a.sem.symbol(x).scope);
    for ([_]SymbolId{ auto, x, args, m }) |id| try testing.expectEqual(id, bindings.next().?);
    try testing.expect(bindings.next() == null);
    var prior: u32 = 0;
    for (a.sem.uses(x)) |ref_id| {
        const span = tree.span(a.sem.reference(ref_id).node);
        try testing.expect(span.start > prior);
        prior = span.start;
    }
    try diagnosticAt(tree, a.sem.parentOf(static).?, "Duplicate private name '#x'");
}

test "private symbols shadow in anonymous classes and never follow inheritance" {
    const nested = "class extends outer.#x { run(){return obj.#x} static #x; #x; }";
    var a = try helpers.analyzeAllowErrors(
        "class O { #x = 1; f() { const Inner = " ++ nested ++ "; return out.#x; } }\n" ++
            "class B extends O { b(){return base.#x} }\n" ++
            "class H extends self.#x { #x = 2; }\n" ++
            "class N { #x = 3; }",
        .{},
    );
    defer a.deinit();
    const tree = &a.tree;
    const outer = try declaration(&a, &.{try leaf(tree, "#x = 1", "#x")}, "x");
    const inner = try declaration(&a, &.{ try leaf(tree, "static #x", "#x"), try leaf(tree, "#x; }", "#x") }, "x");
    const inner_node = try at(tree, .class, nested, nested);
    try testing.expectEqual(Node.null, tree.data(inner_node).class.id);
    const inner_scope = try classScope(&a, inner_node);
    try testing.expectEqual(inner_scope, a.sem.symbol(inner).scope);
    try testing.expect(inner != outer);
    const above = a.sem.scopes.get(inner_scope).parent;
    try testing.expectEqual(outer, a.sem.lookupKey(above, .{ .private_name = "x" }, .value).?);
    try use(&a, "outer.#x", outer, false);
    try use(&a, "obj.#x", inner, false);
    try use(&a, "out.#x", outer, false);
    try use(&a, "base.#x", .none, false);
    const heritage = try leaf(tree, "self.#x", "#x");
    try reference(&a, heritage, .none, .value, false);
    try diagnosticAt(tree, heritage, undeclared);
    const class_h = a.sem.scopes.get(a.sem.scopeOf(heritage));
    try testing.expectEqual(ScopeKind.class, class_h.kind);
    const h = try declaration(&a, &.{try leaf(tree, "#x = 2", "#x")}, "x");
    try testing.expectEqual(a.sem.symbol(h).scope, try classScope(&a, class_h.node));
    const n = try declaration(&a, &.{try leaf(tree, "#x = 3", "#x")}, "x");
    try testing.expectEqual(n, a.sem.lookupKey(a.sem.symbol(n).scope, .{ .private_name = "x" }, .value).?);
    try testing.expectEqual(@as(usize, 0), a.sem.uses(n).len);
    try testing.expect(a.sem.lookupKey(.root, .{ .private_name = "x" }, .any) == null);
}

test "class body preserves heritage type parameters and strict mode" {
    var a = try helpers.analyze(
        \\class B<U> {}
        \\interface I<V> {}
        \\class C<T> extends B<T> implements I<T> { x?: T; }
        \\class D<T> extends B<Array<T>> { y?: T; }
    , .{ .lang = .ts });
    defer a.deinit();
    for ([_][]const u8{ "class C<T> extends B<T> implements I<T> { x?: T; }", "class D<T> extends B<Array<T>> { y?: T; }" }) |text| {
        const c = try at(&a.tree, .class, text, text);
        const body = try classScope(&a, c);
        const scope = a.sem.scopes.get(body).parent;
        const id = a.sem.binding(scope, "T") orelse return error.MissingTypeParameter;
        try testing.expect(a.sem.symbol(id).flags.type_parameter and a.sem.binding(body, "T") == null);
        var count: usize = 0;
        const span = a.tree.span(c);
        for (a.sem.references) |ref| {
            const start = a.tree.span(ref.node).start;
            if (start < span.start or start >= span.end or !std.mem.eql(u8, a.tree.string(ref.name), "T")) continue;
            try testing.expectEqual(id, ref.symbol);
            count += 1;
        }
        try testing.expectEqual(if (text[6] == 'C') @as(usize, 3) else 2, count);
    }
    var strict = try helpers.analyzeAllowErrors(
        "const x = 1; class A extends (function () { delete x; return Object; })() {}",
        .{ .source_type = .script },
    );
    defer strict.deinit();
    const delete = try at(&strict.tree, .unary_expression, "delete x", "delete x");
    const scope = strict.sem.scopeOf(delete);
    try testing.expect(strict.sem.scopes.get(scope).flags.strict);
    try diagnosticAt(&strict.tree, delete, "'delete' cannot be called on an identifier in strict mode.");
}

test "decorators relocate to the correct side of a class body boundary" {
    var a = try helpers.analyzeAllowErrors(
        \\class Outer { #x; method() {
        \\  @classDec(o.#x)
        \\  class Inner extends h.#x {
        \\    #x = init.#x;
        \\    @memberDec(m.#x)
        \\    go(@paramDec(p.#x, () => q.#x) p: number) { return fun.#x; }
        \\    [key.#x]() {}
        \\    static { block.#x; }
        \\  }
        \\} }
    , .{ .lang = .ts });
    defer a.deinit();
    const outer = try declaration(&a, &.{try leaf(&a.tree, "Outer { #x", "#x")}, "x");
    const inner_key = try leaf(&a.tree, "#x = init", "#x");
    const inner = try declaration(&a, &.{inner_key}, "x");
    const body = a.sem.symbol(inner).scope;
    const class = a.sem.scopes.get(body).parent;
    const class_node = a.sem.scopes.get(class).node;
    try testing.expectEqual(body, try classScope(&a, class_node));
    for ([_][]const u8{ "o.#x", "h.#x" }, [_]ScopeId{ a.sem.scopes.get(class).parent, class }) |anchor, scope| {
        const node = try leaf(&a.tree, anchor, "#x");
        try reference(&a, node, outer, .value, false);
        try testing.expectEqual(scope, a.sem.scopeOf(node));
    }
    for ([_][]const u8{ "init.#x", "m.#x", "p.#x", "key.#x" }) |anchor| {
        const node = try leaf(&a.tree, anchor, "#x");
        try reference(&a, node, inner, .value, false);
        try testing.expectEqual(body, a.sem.scopeOf(node));
    }
    try use(&a, "fun.#x", inner, false);
    const block = try leaf(&a.tree, "block.#x", "#x");
    try reference(&a, block, inner, .value, false);
    try testing.expectEqual(ScopeKind.static_block, a.sem.scopes.get(a.sem.scopeOf(block)).kind);
    const decorator_child = try leaf(&a.tree, "q.#x", "#x");
    try reference(&a, decorator_child, inner, .value, false);
    const arrow = a.sem.scopes.get(a.sem.scopeOf(decorator_child));
    try testing.expectEqual(ScopeKind.function, arrow.kind);
    try testing.expectEqual(body, arrow.parent);
    const param_expr = try at(&a.tree, .identifier_reference, "(p.#x,", "p");
    try testing.expect(a.sem.referenceOf(param_expr) != null and a.sem.symbolOf(param_expr) == null);
}

test "private writes follow target edges and recovery does not invent bindings" {
    var a = try helpers.analyzeAllowErrors(
        \\class A {}
        \\class B extends A { #x; f(o) {
        \\  read.#x; assigned.#x = rhs.#x; compound.#x += 1; update.#x++;
        \\  called.#x(); #x in brand; optional?.#x; super.#x; delete removed.#x;
        \\  optWrite?.#x = 0; optReceiver?.#x.y = 0;
        \\  receiver.#x.y = 0; o[computed.#x] = 0;
        \\  ([[left.#x, other.#x], { [key.#x]: value.#x = fallback.#x }, ...rest.#x] = source.#x);
        \\  for (loop.#x of values.#x) {} for (loopIn.#x in keys.#x) {}
        \\  return { #x: 1 };
        \\} }
    , .{ .lang = .ts, .allow_optional_chaining_assignment = true });
    defer a.deinit();
    const x = try declaration(&a, &.{try leaf(&a.tree, "#x; f(o)", "#x")}, "x");
    for ([_][]const u8{
        "read.#x",     "rhs.#x",      "called.#x", "#x in brand", "optional?.#x", "super.#x",  "removed.#x",
        "receiver.#x", "computed.#x", "key.#x",    "fallback.#x", "source.#x",    "values.#x", "optReceiver?.#x",
        "keys.#x",
    }) |anchor| try use(&a, anchor, x, false);
    for ([_][]const u8{ "assigned.#x", "compound.#x", "update.#x", "left.#x", "other.#x", "value.#x", "rest.#x", "loop.#x", "loopIn.#x", "optWrite?.#x" }) |anchor| {
        try use(&a, anchor, x, true);
    }
    const optional = try at(&a.tree, .member_expression, "optional?.#x", "optional?.#x");
    try testing.expect(a.tree.data(optional).member_expression.optional);
    const optional_write = try at(&a.tree, .chain_expression, "optWrite?.#x =", "optWrite?.#x");
    const optional_assign = a.tree.data(a.sem.parentOf(optional_write).?);
    try testing.expect(optional_assign == .assignment_expression and optional_assign.assignment_expression.left == optional_write);
    const brand = try at(&a.tree, .binary_expression, "#x in brand", "#x in brand");
    try testing.expect(a.tree.data(brand).binary_expression.operator == .in);
    try testing.expectEqual(a.tree.data(brand).binary_expression.left, try leaf(&a.tree, "#x in brand", "#x"));
    const super = try at(&a.tree, .member_expression, "super.#x", "super.#x");
    try testing.expect(a.tree.data(a.tree.data(super).member_expression.object) == .super);
    try diagnosticAt(&a.tree, super, "Private identifiers cannot be accessed on 'super'");
    const recovered = try leaf(&a.tree, "{ #x: 1 }", "#x");
    const parent = a.sem.parentOf(recovered) orelse return error.MissingRecoveryParent;
    const property = a.tree.data(parent);
    try testing.expect(property == .object_property and property.object_property.key == recovered);
    try testing.expect(a.sem.symbolOf(recovered) == null and a.sem.referenceOf(recovered) == null);
}

test "private type queries bind the qualified right leaf, not its wrapper" {
    var a = try helpers.analyze(
        \\declare const foo: any;
        \\class X {
        \\  #x = { b: 1 };
        \\  m() {
        \\    type A = typeof this.#x;
        \\    type B = typeof foo.#x;
        \\    type C = typeof foo.#x.b;
        \\    type D = { [foo.#x]: number };
        \\    return foo.#x;
        \\  }
        \\}
        \\type Outside = typeof foo.#x;
    , .{ .lang = .ts });
    defer a.deinit();
    const x = try declaration(&a, &.{try leaf(&a.tree, "#x = {", "#x")}, "x");
    for ([_][]const u8{ "A = typeof this.#x", "B = typeof foo.#x", "C = typeof foo.#x.b" }) |anchor| {
        const node = try leaf(&a.tree, anchor, "#x");
        const parent = a.sem.parentOf(node).?;
        const name = a.tree.data(parent);
        try testing.expect(name == .ts_qualified_name and name.ts_qualified_name.right == node);
        const outer = a.sem.parentOf(parent).?;
        if (anchor[0] == 'C') {
            try testing.expect(a.tree.data(outer).ts_qualified_name.left == parent);
            try testing.expect(a.tree.data(a.sem.parentOf(outer).?).ts_type_query.expr_name == outer);
        } else {
            try testing.expect(a.tree.data(outer).ts_type_query.expr_name == parent);
        }
        try testing.expect(a.sem.symbolOf(parent) == null and a.sem.referenceOf(parent) == null);
        try reference(&a, node, x, .typeof, false);
    }
    try reference(&a, try leaf(&a.tree, "[foo.#x]", "#x"), x, .typeof, false);
    try use(&a, "return foo.#x", x, false);
    try reference(&a, try leaf(&a.tree, "Outside = typeof foo.#x", "#x"), .none, .typeof, false);
}

test "qualified private leaves outside a type query entity name are not references" {
    var tree = try parser.parse(testing.allocator,
        \\class C { #x; m() {
        \\  type A = typeof foo.valid<Other.fromArgument>;
        \\  type B = typeof import("m").Other.fromImport;
        \\  type C = Other.fromType;
        \\} }
    , .{ .lang = .ts });
    defer tree.deinit();
    try testing.expect(!tree.hasErrors());
    const targets = [_]Node{
        try at(&tree, .identifier_name, "Other.fromArgument", "fromArgument"),
        try at(&tree, .identifier_name, "Other.fromImport", "fromImport"),
        try at(&tree, .identifier_name, "Other.fromType", "fromType"),
    };
    const private_name = tree.data(try leaf(&tree, "#x;", "#x")).private_identifier;
    for (targets) |index| tree.setData(index, .{ .private_identifier = private_name });
    const sem = try semantic.analyze(&tree, .{ .check = false });
    const x = sem.symbolOf(try leaf(&tree, "#x;", "#x")) orelse return error.MissingPrivateSymbol;
    for (targets, 0..) |index, i| {
        try testing.expect(tree.data(index) == .private_identifier);
        const qualified = sem.parentOf(index).?;
        const parent = tree.data(qualified);
        try testing.expect(parent == .ts_qualified_name and parent.ts_qualified_name.right == index);
        if (i == 1) {
            const import_type = tree.data(sem.parentOf(qualified).?);
            try testing.expect(import_type == .ts_import_type and import_type.ts_import_type.qualifier == qualified);
        }
        try testing.expectEqual(x, sem.lookupKey(sem.scopeOf(index), .{ .private_name = "x" }, .typeof).?);
        try testing.expect(sem.symbolOf(index) == null and sem.referenceOf(index) == null);
    }
}

test "unresolved private symbols do not mark CommonJS references" {
    var a = try helpers.analyzeAllowErrors("obj.#require('priv'); obj.#module; obj.#exports;", .{});
    defer a.deinit();
    for ([_][]const u8{ "#require", "#module", "#exports" }) |name| {
        try reference(&a, try leaf(&a.tree, name, name), .none, .value, false);
    }
    const private = try semantic.module_record.collect(&a.tree, &a.sem);
    try testing.expectEqual(semantic.module_record.Flags{}, private.flags);
    try testing.expectEqual(@as(usize, 0), private.imports.len);

    var b = try helpers.analyze("require('dep'); module; exports;", .{});
    defer b.deinit();
    for ([_][]const u8{ "require", "module", "exports" }) |name| {
        const ref = (try b.onlyReferenceNamed(name)).reference;
        try testing.expect(ref.symbol == .none and !ref.flags.private_name);
    }
    const ordinary = try semantic.module_record.collect(&b.tree, &b.sem);
    try testing.expect(ordinary.flags.uses_require and ordinary.flags.uses_module and ordinary.flags.uses_exports);
    try testing.expectEqual(@as(usize, 1), ordinary.imports.len);
    try testing.expectEqualStrings("dep", b.tree.string(ordinary.imports[0].specifier));
}

const MuteVisitor = struct {
    action: traverser.Action,

    pub fn enter_program(self: *MuteVisitor, _: ast.Program, _: Node, _: *traverser.semantic.Ctx) traverser.Action {
        return self.action;
    }
};

test "private symbol models agree across deep checked, unchecked, scoped and muted walks" {
    const source = "class A { #x; f() { type Q = typeof foo.#x" ++ helpers.repeat(".#x", 350) ++
        "; return this.#x" ++ helpers.repeat(".b()", 350) ++ "; } }";
    var a = try helpers.analyze(source, .{ .lang = .ts });
    defer a.deinit();
    const unchecked = try semantic.analyze(&a.tree, .{ .check = false });
    var skip: MuteVisitor = .{ .action = .skip };
    var stop: MuteVisitor = .{ .action = .stop };
    const skipped = try traverser.semantic.traverse(MuteVisitor, &a.tree, &skip);
    const stopped = try traverser.semantic.traverse(MuteVisitor, &a.tree, &stop);
    var empty: struct {} = .{};
    const scoped = try traverser.scoped.traverse(@TypeOf(empty), &a.tree, &empty);
    try testing.expectEqualDeep(a.sem.scopes.list, scoped.list);
    const x = try declaration(&a, &.{try leaf(&a.tree, "#x; f()", "#x")}, "x");
    const runtime = try leaf(&a.tree, "this.#x.b()", "#x");
    const type_leaf = try leaf(&a.tree, "typeof foo.#x.#x", "#x");
    for ([_]Node{ runtime, type_leaf }) |node| {
        var depth: usize = 0;
        var chain = a.sem.ancestors(node);
        while (chain.next() != null) depth += 1;
        try testing.expect(depth > 256);
    }
    try reference(&a, runtime, x, .value, false);
    try reference(&a, type_leaf, x, .typeof, false);
    try testing.expectEqual(@as(usize, 352), a.sem.uses(x).len);
    for ([_]semantic.Semantic{ unchecked, skipped, stopped }) |model| {
        try testing.expectEqualDeep(a.sem.scopes.list, model.scopes.list);
        try testing.expectEqualDeep(a.sem.symbols, model.symbols);
        try testing.expectEqualDeep(a.sem.references, model.references);
        try testing.expectEqualSlices(Node, a.sem.decls(x), model.decls(x));
        try testing.expectEqualSlices(semantic.ReferenceId, a.sem.uses(x), model.uses(x));
    }
}

test "Annex B remaps private index IDs and preserves ordinary declaration anchors" {
    var a = try helpers.analyze("var f; { function f() {} } f; class C { #xyz; #xy; #xab; m(){ return this.#xy; } }", .{ .source_type = .script });
    defer a.deinit();
    const tree = &a.tree;
    const id = a.sem.binding(.root, "f").?;
    const first = try at(tree, .binding_identifier, "var f;", "f");
    const second = try at(tree, .binding_identifier, "f() {}", "f");
    try testing.expectEqualSlices(Node, &.{ first, second }, a.sem.decls(id));
    const read = try at(tree, .identifier_reference, "f; class C", "f");
    try testing.expectEqual(id, a.sem.symbolOf(read).?);
    const xy = try declaration(&a, &.{try leaf(tree, "#xy;", "#xy")}, "xy");
    const xyz = try declaration(&a, &.{try leaf(tree, "#xyz;", "#xyz")}, "xyz");
    try testing.expect(xyz != xy);
    try reference(&a, try leaf(tree, "this.#xy", "#xy"), xy, .value, false);
    try testing.expectEqual(xyz, a.sem.lookupKey(a.sem.symbol(xy).scope, .{ .private_name = "xyz" }, .value).?);
    try testing.expect(a.sem.lookupKey(a.sem.symbol(xy).scope, .{ .private_name = "x" }, .value) == null);
}

test "private lookup does not require any ordinary reference" {
    var without_refs = try helpers.analyze("class C { #x; }", .{});
    defer without_refs.deinit();
    try testing.expectEqual(@as(usize, 0), without_refs.sem.references.len);
    _ = try declaration(&without_refs, &.{try leaf(&without_refs.tree, "#x;", "#x")}, "x");

    var private_only = try helpers.analyze("class C { #x; m() { return this.#x; } }", .{});
    defer private_only.deinit();
    try testing.expectEqual(@as(usize, 1), private_only.sem.references.len);
    const x = try declaration(&private_only, &.{try leaf(&private_only.tree, "#x;", "#x")}, "x");
    try use(&private_only, "this.#x", x, false);
}

test "body scopes without private names grow by one transparent scope per class" {
    for ([_][]const u8{ helpers.repeat("(class {});", 16), helpers.repeat("(class {});", 32), helpers.repeat("(class {});", 64) }, [_]usize{ 16, 32, 64 }) |source, classes| {
        var a = try helpers.analyze(source, .{ .source_type = .script });
        defer a.deinit();
        try testing.expect(a.sem.private_index == null);
        try testing.expectEqual(1 + 2 * classes, a.sem.scopes.list.len);
        var count: usize = 0;
        for (a.sem.scopes.list) |scope| {
            if (scope.kind == .class_body) {
                _ = try classScope(&a, a.sem.scopes.get(scope.parent).node);
                count += 1;
            }
        }
        try testing.expectEqual(classes, count);
    }
}

test "a class body scope requires its class body edge and analysis mode" {
    var tree = try parser.parse(testing.allocator, "class C { #x; m(){ return this.#x; } } const orphan = 12;", .{});
    defer tree.deinit();
    const orphan = try at(&tree, .numeric_literal, "orphan = 12", "12");
    tree.setData(orphan, .{ .class_body = .{ .body = .empty } });
    const actual = try semantic.analyze(&tree, .{ .check = false });
    try testing.expect(tree.data(orphan) == .class_body);
    try testing.expectEqual(ScopeKind.module, actual.scopes.get(actual.scopeOf(orphan)).kind);
    const class = tree.extra(tree.data(tree.root).program.body)[0];
    const body = tree.data(class).class.body;
    try testing.expect(tree.data(body) == .class_body and body != orphan);
    try testing.expectEqual(ScopeKind.class_body, actual.scopes.get(actual.scopeOf(body)).kind);
    const key = try leaf(&tree, "#x; m()", "#x");
    try testing.expect(actual.symbolOf(key) != null);
    try testing.expect(actual.referenceOf(try leaf(&tree, "this.#x", "#x")) != null);

    var check_ctx = try traverser.semantic.Ctx.init(&tree, .check);
    var visitor: struct {} = .{};
    try traverser.walk(traverser.semantic.Ctx, @TypeOf(visitor), &visitor, &check_ctx, .{ .whole_tree = false });
    try testing.expectEqual(actual.scopes.list.len - 1, check_ctx.scope.scopes.items.len);
    for (check_ctx.scope.scopes.items) |scope| try testing.expect(scope.kind != .class_body);
    for (check_ctx.symbols.symbols.items) |symbol| try testing.expect(!symbol.flags.private_name);
    try testing.expect(check_ctx.symbols.private_index == null and check_ctx.symbols.references.items.len == 0);
}

fn allocate(allocator: std.mem.Allocator) !void {
    var tree = try parser.parse(allocator, "class A { #xyz; #xy; #xab; f(o) { [o.#xy, o.#xyz] = o; } }", .{});
    defer tree.deinit();
    const sem = try semantic.analyze(&tree, .{ .check = false });
    const node = try leaf(&tree, "o.#xy", "#xy");
    const ref = sem.reference(sem.referenceOf(node) orelse return error.MissingPrivateReference);
    try testing.expect(ref.flags.private_name and ref.flags.write and ref.symbol != .none);
}

test "private symbol indexing propagates allocation failures" {
    try testing.checkAllAllocationFailures(testing.allocator, allocate, .{});
}
