const std = @import("std");
const parser = @import("parser");
const helpers = @import("../helpers.zig");

const ast = parser.ast;
const semantic = parser.semantic;
const traverser = parser.traverser;
const testing = std.testing;
const NodeIndex = ast.NodeIndex;
const Semantic = semantic.Semantic;
const PrivateGroupId = semantic.PrivateGroupId;
const PrivateGroups = semantic.PrivateGroups;
const PrivateName = semantic.PrivateName;

fn at(tree: *const ast.Tree, tag: ast.NodeTag, context: []const u8, text: []const u8) !NodeIndex {
    const start = (std.mem.indexOf(u8, tree.source, context) orelse return error.MissingContext) +
        (std.mem.indexOf(u8, context, text) orelse return error.MissingText);
    for (tree.nodes.items(.span), tree.nodes.items(.data), 0..) |span, data, i| {
        if (data == tag and span.start == start and span.end == start + text.len) return @fromBackingInt(@intCast(i));
    }
    std.debug.print("未找到 {s} 节点：{s}\n", .{ @tagName(tag), context });
    return error.MissingNode;
}

fn topClass(tree: *const ast.Tree, n: usize) !NodeIndex {
    const body = tree.extra(tree.data(tree.root).program.body);
    try testing.expect(n < body.len);
    try testing.expect(tree.data(body[n]) == .class);
    return body[n];
}

fn classKey(tree: *const ast.Tree, class_node: NodeIndex, n: usize) !NodeIndex {
    const class = tree.data(class_node);
    try testing.expect(class == .class and class.class.body != .null);
    const body = tree.data(class.class.body);
    try testing.expect(body == .class_body);
    const elements = tree.extra(body.class_body.body);
    try testing.expect(n < elements.len and elements[n] != .null);
    return switch (tree.data(elements[n])) {
        inline .property_definition, .method_definition => |member| blk: {
            try testing.expect(!member.computed and member.key != .null);
            break :blk member.key;
        },
        else => error.ExpectedClassMember,
    };
}

fn memberKey(tree: *const ast.Tree, node: NodeIndex) !NodeIndex {
    const member = tree.data(node);
    try testing.expect(member == .member_expression);
    try testing.expect(!member.member_expression.computed and member.member_expression.property != .null);
    const key = member.member_expression.property;
    try testing.expect(tree.data(key) == .private_identifier);
    return key;
}

fn use(tree: *const ast.Tree, sem: *const Semantic, context: []const u8, text: []const u8, groups: PrivateGroups) !void {
    const node = try at(tree, .member_expression, context, text);
    try expectName(sem, try memberKey(tree, node), .{ .role = .member, .lexical = groups });
    try testing.expectEqual(@as(?PrivateName, null), sem.privateNameOf(node));
}

fn expectName(sem: *const Semantic, key: NodeIndex, expected: PrivateName) !void {
    try testing.expectEqualDeep(@as(?PrivateName, expected), sem.privateNameOf(key));
}

fn group(
    tree: *const ast.Tree,
    sem: *const Semantic,
    class_node: NodeIndex,
    side: semantic.PrivateSide,
    shadowed: PrivateGroups,
    keys: []const NodeIndex,
) !PrivateGroupId {
    try testing.expect(tree.data(class_node) == .class);
    try testing.expect(keys.len > 0 and tree.data(keys[0]) == .private_identifier);
    const first = sem.privateNameOf(keys[0]) orelse return error.MissingPrivateDeclaration;
    const id = if (side == .instance) first.lexical.instance else first.lexical.static_;
    try testing.expect(id != .none);
    const candidates: PrivateGroups = if (side == .instance) .{ .instance = id } else .{ .static_ = id };
    try testing.expectEqualDeep(semantic.PrivateGroup{ .class_node = class_node, .side = side, .shadowed = shadowed }, sem.privateGroup(id));
    for (keys) |key| {
        try testing.expect(tree.data(key) == .private_identifier);
        try expectName(sem, key, .{ .role = .declaration, .lexical = candidates });
    }
    try testing.expectEqualSlices(NodeIndex, keys, sem.privateGroupDecls(id));
    return id;
}

fn diagnosticAt(tree: *const ast.Tree, node: NodeIndex, message: []const u8) !void {
    const span = tree.span(node);
    for (tree.diagnostics.items) |diag| {
        if (diag.span.start == span.start and diag.span.end == span.end and std.mem.eql(u8, diag.message, message)) return;
    }
    std.debug.print("在 {d}..{d} 缺少诊断：{s}\n", .{ span.start, span.end, message });
    return error.MissingDiagnostic;
}

test "private names do not bind to a base class or a sibling class" {
    var a = try helpers.analyzeAllowErrors(
        \\class A { #x=1; a(){return this.#x} }
        \\class B extends A { #x=2; b(){return this.#x} }
        \\class C extends A { c(){return this.#x} }
    , .{});
    defer a.deinit();
    const base = try topClass(&a.tree, 0);
    const derived = try topClass(&a.tree, 1);
    const missing = try topClass(&a.tree, 2);
    try testing.expect(a.tree.data(a.tree.data(missing).class.super_class) == .identifier_reference);
    const base_id = try group(&a.tree, &a.sem, base, .instance, .{}, &.{try classKey(&a.tree, base, 0)});
    const derived_id = try group(&a.tree, &a.sem, derived, .instance, .{}, &.{try classKey(&a.tree, derived, 0)});
    try testing.expect(base != derived and base_id != derived_id);
    try use(&a.tree, &a.sem, "a(){return this.#x}", "this.#x", .{ .instance = base_id });
    try use(&a.tree, &a.sem, "b(){return this.#x}", "this.#x", .{ .instance = derived_id });
    const member = try at(&a.tree, .member_expression, "c(){return this.#x}", "this.#x");
    const key = try memberKey(&a.tree, member);
    try expectName(&a.sem, key, .{ .role = .member, .lexical = .{} });
    try diagnosticAt(&a.tree, key, "Private field '#x' must be declared in an enclosing class");
}

test "public string keys and computed string access are not private names" {
    var a = try helpers.analyzeAllowErrors(
        \\class A { "#x"=0; #x=1; f(){return [this["#x"], this.#x]} }
        \\class B { "#x"=0; f(){return this.#x} }
    , .{});
    defer a.deinit();
    const class_a = try topClass(&a.tree, 0);
    const class_b = try topClass(&a.tree, 1);
    for ([_]NodeIndex{ class_a, class_b }) |class| {
        const public = try classKey(&a.tree, class, 0);
        try testing.expect(a.tree.data(public) == .string_literal);
        try testing.expectEqual(@as(?PrivateName, null), a.sem.privateNameOf(public));
    }
    const access = try at(&a.tree, .member_expression, "this[\"#x\"]", "this[\"#x\"]");
    const computed = a.tree.data(access).member_expression;
    try testing.expect(computed.computed and a.tree.data(computed.property) == .string_literal);
    try testing.expectEqual(@as(?PrivateName, null), a.sem.privateNameOf(computed.property));
    try testing.expectEqual(@as(?PrivateName, null), a.sem.privateNameOf(access));
    const id = try group(&a.tree, &a.sem, class_a, .instance, .{}, &.{try classKey(&a.tree, class_a, 1)});
    try use(&a.tree, &a.sem, "this[\"#x\"], this.#x", "this.#x", .{ .instance = id });
    const key = try memberKey(&a.tree, try at(&a.tree, .member_expression, "return this.#x}", "this.#x"));
    try expectName(&a.sem, key, .{ .role = .member, .lexical = .{} });
    try diagnosticAt(&a.tree, key, "Private field '#x' must be declared in an enclosing class");
}

test "private accessors and overloads share a group per side including conflicts" {
    var a = try helpers.analyzeAllowErrors(
        \\class A {
        \\  get #a() { return 0; } set #a(v: number) {}
        \\  #m(s: string): string; #m(n: number): number;
        \\  #m(x: string | number) { return x; }
        \\  static #s(x: number): number; static #s(x: number) { return x; }
        \\  static call(a: A) { return a.#a; }
        \\  call() { return A.#s(1); }
        \\}
        \\class B {
        \\  #x=1; static #x=2; #x=3;
        \\  f(){ const C = class { static #x=4; f(){return this.#x} }; return this.#x; }
        \\}
    , .{ .lang = .ts });
    defer a.deinit();
    const class_a = try topClass(&a.tree, 0);
    const class_b = try topClass(&a.tree, 1);
    const ak = try classKey(&a.tree, class_a, 0);
    const setter = a.tree.data(a.sem.parentOf(try classKey(&a.tree, class_a, 1)) orelse return error.MissingParent).method_definition;
    try testing.expectEqual(ast.MethodDefinitionKind.get, a.tree.data(a.sem.parentOf(ak) orelse return error.MissingParent).method_definition.kind);
    try testing.expectEqual(ast.MethodDefinitionKind.set, setter.kind);
    const accessor = try group(&a.tree, &a.sem, class_a, .instance, .{}, &.{ ak, setter.key });
    const methods = [_]NodeIndex{ try classKey(&a.tree, class_a, 2), try classKey(&a.tree, class_a, 3), try classKey(&a.tree, class_a, 4) };
    const statics = [_]NodeIndex{ try classKey(&a.tree, class_a, 5), try classKey(&a.tree, class_a, 6) };
    for (methods ++ statics, [_]bool{ false, false, true, false, true }) |key, has_body| {
        const method = a.tree.data(a.sem.parentOf(key) orelse return error.MissingParent);
        try testing.expect(method == .method_definition);
        try testing.expectEqual(has_body, a.tree.data(method.method_definition.value).function.body != .null);
    }
    const method = try group(&a.tree, &a.sem, class_a, .instance, .{}, &methods);
    const static = try group(&a.tree, &a.sem, class_a, .static_, .{}, &statics);
    try testing.expect(accessor != method and method != static and accessor != static);
    try use(&a.tree, &a.sem, "a.#a;", "a.#a", .{ .instance = accessor });
    try use(&a.tree, &a.sem, "A.#s(1)", "A.#s", .{ .static_ = static });

    const invalid_static = try classKey(&a.tree, class_b, 1);
    const instance = try group(&a.tree, &a.sem, class_b, .instance, .{}, &.{ try classKey(&a.tree, class_b, 0), try classKey(&a.tree, class_b, 2) });
    const static_conflict = try group(&a.tree, &a.sem, class_b, .static_, .{}, &.{invalid_static});
    try testing.expect(instance != static_conflict);
    const both: PrivateGroups = .{ .instance = instance, .static_ = static_conflict };
    try use(&a.tree, &a.sem, "return this.#x;", "this.#x", both);
    const inner_text = "class { static #x=4; f(){return this.#x} }";
    const inner = try at(&a.tree, .class, inner_text, inner_text);
    const only_inner = try group(&a.tree, &a.sem, inner, .static_, both, &.{try classKey(&a.tree, inner, 0)});
    try use(&a.tree, &a.sem, inner_text, "this.#x", .{ .static_ = only_inner });
    const invalid_member = a.sem.parentOf(invalid_static) orelse return error.MissingParent;
    try testing.expect(a.tree.data(invalid_member) == .property_definition);
    try diagnosticAt(&a.tree, invalid_member, "Duplicate private name '#x'");
}

test "anonymous class handles preserve forward lookup, shadowing, and heritage" {
    const unshadowed = "class { read(){return o.#x} }";
    const shadowing = "class { read(){return this.#x}; #x=2 }";
    const derived = "class extends o.#x { #x=3; read(){return this.#x + 1} }";
    var a = try helpers.analyze(
        "class O { #x=1; f(o: O) { const A=" ++ unshadowed ++ "; const B=" ++ shadowing ++
            "; if (o) return o.#x; return " ++ derived ++ "; } }",
        .{ .lang = .ts },
    );
    defer a.deinit();
    const outer = try topClass(&a.tree, 0);
    const a_node = try at(&a.tree, .class, unshadowed, unshadowed);
    const b_node = try at(&a.tree, .class, shadowing, shadowing);
    const c_node = try at(&a.tree, .class, derived, derived);
    for ([_]NodeIndex{ a_node, b_node, c_node }) |node| try testing.expectEqual(NodeIndex.null, a.tree.data(node).class.id);
    try testing.expect(a_node != b_node and b_node != c_node and a_node != c_node);
    const outer_id = try group(&a.tree, &a.sem, outer, .instance, .{}, &.{try classKey(&a.tree, outer, 0)});
    const b_id = try group(&a.tree, &a.sem, b_node, .instance, .{ .instance = outer_id }, &.{try classKey(&a.tree, b_node, 1)});
    const c_id = try group(&a.tree, &a.sem, c_node, .instance, .{ .instance = outer_id }, &.{try classKey(&a.tree, c_node, 0)});
    try testing.expect(b_id != c_id and b_id != outer_id and c_id != outer_id);
    try use(&a.tree, &a.sem, unshadowed, "o.#x", .{ .instance = outer_id });
    try use(&a.tree, &a.sem, shadowing, "this.#x", .{ .instance = b_id });
    try use(&a.tree, &a.sem, "if (o) return o.#x", "o.#x", .{ .instance = outer_id });
    const heritage = a.tree.data(c_node).class.super_class;
    try testing.expectEqual(heritage, try at(&a.tree, .member_expression, derived, "o.#x"));
    try expectName(&a.sem, try memberKey(&a.tree, heritage), .{ .role = .member, .lexical = .{ .instance = outer_id } });
    try use(&a.tree, &a.sem, derived, "this.#x", .{ .instance = c_id });
}

test "private reads, writes, brands, calls, super and recovery use the name leaf" {
    var a = try helpers.analyzeAllowErrors(
        \\class A {}
        \\class B extends A {
        \\  #\u0078=1; #m(){}
        \\  f(obj){ const read = this.#x; this.#x = 1; #x in obj; this.#m(); }
        \\  g(){ return super.#x; }
        \\  h(){ delete this.#x; }
        \\  r(){ return { #x: 1 }; }
        \\}
    , .{ .lang = .ts });
    defer a.deinit();
    const class = try topClass(&a.tree, 1);
    const escaped = try classKey(&a.tree, class, 0);
    const x = try group(&a.tree, &a.sem, class, .instance, .{}, &.{escaped});
    const m = try group(&a.tree, &a.sem, class, .instance, .{}, &.{try classKey(&a.tree, class, 1)});
    const read = try at(&a.tree, .member_expression, "read = this.#x", "this.#x");
    const read_key = try memberKey(&a.tree, read);
    try testing.expect(a.tree.data(escaped).private_identifier.name.start != a.tree.data(read_key).private_identifier.name.start);
    try testing.expectEqualStrings("x", a.tree.string(a.tree.data(escaped).private_identifier.name));
    try expectName(&a.sem, read_key, .{ .role = .member, .lexical = .{ .instance = x } });
    const write = (a.tree.data(try at(&a.tree, .assignment_expression, "this.#x = 1", "this.#x = 1"))).assignment_expression;
    try expectName(&a.sem, try memberKey(&a.tree, write.left), .{ .role = .member, .lexical = .{ .instance = x } });
    const brand = try at(&a.tree, .binary_expression, "#x in obj", "#x in obj");
    const binary = a.tree.data(brand).binary_expression;
    try testing.expect(binary.operator == .in and a.tree.data(binary.left) == .private_identifier);
    try expectName(&a.sem, binary.left, .{ .role = .brand_check, .lexical = .{ .instance = x } });
    try testing.expectEqual(@as(?PrivateName, null), a.sem.privateNameOf(brand));
    const call = a.tree.data(try at(&a.tree, .call_expression, "this.#m()", "this.#m()")).call_expression;
    try expectName(&a.sem, try memberKey(&a.tree, call.callee), .{ .role = .member, .lexical = .{ .instance = m } });

    const super = try at(&a.tree, .member_expression, "super.#x", "super.#x");
    try testing.expect(a.tree.data(a.tree.data(super).member_expression.object) == .super);
    try expectName(&a.sem, try memberKey(&a.tree, super), .{ .role = .super_member, .lexical = .{ .instance = x } });
    try diagnosticAt(&a.tree, super, "Private identifiers cannot be accessed on 'super'");
    const delete = try at(&a.tree, .unary_expression, "delete this.#x", "delete this.#x");
    try expectName(&a.sem, try memberKey(&a.tree, a.tree.data(delete).unary_expression.argument), .{ .role = .member, .lexical = .{ .instance = x } });
    try diagnosticAt(&a.tree, delete, "The operand of a 'delete' operator cannot be a private identifier");
    const object = try at(&a.tree, .object_property, "{ #x: 1 }", "#x: 1");
    const recovered = a.tree.data(object).object_property.key;
    try testing.expect(recovered != .null and a.tree.data(recovered) == .private_identifier);
    try testing.expectEqualStrings("x", a.tree.string(a.tree.data(recovered).private_identifier.name));
    try testing.expectEqual(@as(?PrivateName, null), a.sem.privateNameOf(recovered));
}

const RootVisitor = struct {
    action: traverser.Action,

    pub fn enter_program(self: *RootVisitor, _: ast.Program, _: NodeIndex, _: *traverser.semantic.Ctx) traverser.Action {
        return self.action;
    }
};

test "private names agree across checked, unchecked and muted deep walks without changing symbols" {
    const source = "class A { #a = 1; m() { return this.#a" ++ helpers.repeat(".b(x)", 1000) ++
        "; } bad(){ return this.#bad; } r(){ return { #a: 1 }; } }";
    var parsed = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer parsed.deinit();
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    const unchecked = try semantic.analyze(&tree, .{ .check = false });
    try testing.expectEqualDeep(parsed.diagnostics.items, tree.diagnostics.items);
    const checked = try semantic.analyze(&tree, .{ .check = true });
    try semantic.check(&parsed);
    try testing.expectEqualDeep(parsed.diagnostics.items, tree.diagnostics.items);
    const class = try topClass(&tree, 0);
    const key = try classKey(&tree, class, 0);
    const member = try at(&tree, .member_expression, "this.#a.b(x)", "this.#a");
    const use_key = try memberKey(&tree, member);
    const id = try group(&tree, &unchecked, class, .instance, .{}, &.{key});
    try expectName(&unchecked, use_key, .{ .role = .member, .lexical = .{ .instance = id } });
    const missing = try memberKey(&tree, try at(&tree, .member_expression, "this.#bad", "this.#bad"));
    try expectName(&unchecked, missing, .{ .role = .member, .lexical = .{} });
    try diagnosticAt(&tree, missing, "Private field '#bad' must be declared in an enclosing class");
    var ancestors = unchecked.ancestors(use_key);
    var depth: usize = 0;
    while (ancestors.next() != null) depth += 1;
    try testing.expect(depth > 1000);

    var skip: RootVisitor = .{ .action = .skip };
    var stop: RootVisitor = .{ .action = .stop };
    const skipped = try traverser.semantic.traverse(RootVisitor, &tree, &skip);
    const stopped = try traverser.semantic.traverse(RootVisitor, &tree, &stop);
    for ([_]*const Semantic{ &unchecked, &checked, &skipped, &stopped }) |sem| {
        for (tree.nodes.items(.data), 0..) |node, i| {
            if (node != .private_identifier) continue;
            const index: NodeIndex = @fromBackingInt(@intCast(i));
            try testing.expectEqualDeep(unchecked.privateNameOf(index), sem.privateNameOf(index));
        }
        try testing.expectEqualDeep(unchecked.privateGroup(id), sem.privateGroup(id));
        try testing.expectEqualSlices(NodeIndex, unchecked.privateGroupDecls(id), sem.privateGroupDecls(id));
        for ([_]NodeIndex{ key, use_key, member }) |node| {
            try testing.expectEqual(@as(?semantic.SymbolId, null), sem.symbolOf(node));
            try testing.expectEqual(@as(?semantic.ReferenceId, null), sem.referenceOf(node));
        }
        const class_name = tree.data(class).class.id;
        try testing.expect(class_name != .null and tree.data(class_name) == .binding_identifier);
        const symbol = sem.symbolOf(class_name) orelse return error.MissingClassSymbol;
        try testing.expectEqualSlices(NodeIndex, &.{class_name}, sem.decls(symbol));
        const scope = sem.scopeOf(key);
        for ([_][]const u8{ "#a", "a" }) |name| {
            try testing.expectEqual(@as(?semantic.SymbolId, null), sem.binding(scope, name));
            try testing.expectEqual(@as(?semantic.SymbolId, null), sem.lookup(sem.scopeOf(use_key), name, .value));
            try testing.expectEqual(@as(?semantic.SymbolId, null), sem.member(symbol, name, .value));
        }
    }
}

test "private radix splits do not invalidate an enclosing binding" {
    var a = try helpers.analyze(
        \\class A { #xyz; f() {
        \\  class B { #xy; #xab; f(o) { return [o.#xy, o.#xyz, o.#xab]; } }
        \\  return this.#xyz;
        \\} }
    , .{});
    defer a.deinit();
    const outer = try topClass(&a.tree, 0);
    const inner = try at(&a.tree, .class, "class B { #xy; #xab; f(o) { return [o.#xy, o.#xyz, o.#xab]; } }", "class B { #xy; #xab; f(o) { return [o.#xy, o.#xyz, o.#xab]; } }");
    const xyz = try group(&a.tree, &a.sem, outer, .instance, .{}, &.{try classKey(&a.tree, outer, 0)});
    const xy = try group(&a.tree, &a.sem, inner, .instance, .{}, &.{try classKey(&a.tree, inner, 0)});
    const xab = try group(&a.tree, &a.sem, inner, .instance, .{}, &.{try classKey(&a.tree, inner, 1)});
    try use(&a.tree, &a.sem, "o.#xy,", "o.#xy", .{ .instance = xy });
    try use(&a.tree, &a.sem, "o.#xyz,", "o.#xyz", .{ .instance = xyz });
    try use(&a.tree, &a.sem, "o.#xab]", "o.#xab", .{ .instance = xab });
    try use(&a.tree, &a.sem, "this.#xyz", "this.#xyz", .{ .instance = xyz });
}

fn allocateTable(allocator: std.mem.Allocator) !void {
    var tree = try parser.parse(allocator, "class A { #xyz; #xy; #xab; f() { return this.#xy; } }", .{});
    defer tree.deinit();
    const sem = try semantic.analyze(&tree, .{ .check = false });
    const class = try topClass(&tree, 0);
    const xy = try group(&tree, &sem, class, .instance, .{}, &.{try classKey(&tree, class, 1)});
    try use(&tree, &sem, "this.#xy", "this.#xy", .{ .instance = xy });
}

test "private table construction propagates allocation failures" {
    try testing.checkAllAllocationFailures(testing.allocator, allocateTable, .{});
}
