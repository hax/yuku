const std = @import("std");
const parser = @import("parser");

const ast = parser.ast;
const traverser = parser.traverser;
const testing = std.testing;

/// 解析 TS 源码；即使恢复诊断触发也返回树，便于断言解析器保住的节点。
fn parseRecovering(source: []const u8) !ast.Tree {
    return parser.parse(testing.allocator, source, .{ .lang = .ts });
}

fn countTag(tree: *const ast.Tree, comptime tag: ast.NodeTag) usize {
    var count: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        if (std.meta.activeTag(tree.data(@fromBackingInt(i))) == tag) count += 1;
    }
    return count;
}

fn expectDiagnosticLooksLike(tree: *const ast.Tree, needle: []const u8) !void {
    for (tree.diagnostics.items) |diagnostic| {
        if (std.mem.indexOf(u8, diagnostic.message, needle) != null) return;
    }
    std.debug.print("diagnostics:\n", .{});
    for (tree.diagnostics.items) |diagnostic| std.debug.print("  {s}\n", .{diagnostic.message});
    return error.DiagnosticNotFound;
}

/// 从 `program` 根沿 AST 实际可达的节点；节点池里未被引用的孤儿节点不算。
const Reachable = struct {
    tags: std.EnumArray(ast.NodeTag, usize) = .initFill(0),
    names: std.ArrayList(Named) = .empty,
    gpa: std.mem.Allocator,

    const Named = struct { tag: ast.NodeTag, name: []const u8 };

    fn deinit(self: *Reachable) void {
        self.names.deinit(self.gpa);
    }

    pub fn enter_node(
        self: *Reachable,
        data: ast.NodeData,
        _: ast.NodeIndex,
        ctx: *traverser.basic.Ctx,
    ) std.mem.Allocator.Error!traverser.Action {
        const tag = std.meta.activeTag(data);
        self.tags.set(tag, self.tags.get(tag) + 1);
        const name: ?[]const u8 = switch (data) {
            .private_identifier => |node| ctx.tree.string(node.name),
            .binding_identifier => |node| ctx.tree.string(node.name),
            .identifier_name => |node| ctx.tree.string(node.name),
            .identifier_reference => |node| ctx.tree.string(node.name),
            else => null,
        };
        if (name) |n| try self.names.append(self.gpa, .{ .tag = tag, .name = n });
        return .proceed;
    }

    fn count(self: *const Reachable, tag: ast.NodeTag) usize {
        return self.tags.get(tag);
    }

    fn hasName(self: *const Reachable, tag: ast.NodeTag, name: []const u8) bool {
        for (self.names.items) |entry| {
            if (entry.tag == tag and std.mem.eql(u8, entry.name, name)) return true;
        }
        return false;
    }
};

fn reachableFromProgram(tree: *const ast.Tree) !Reachable {
    var result: Reachable = .{ .gpa = testing.allocator };
    errdefer result.deinit();
    try traverser.basic.traverse(Reachable, tree, &result);
    return result;
}

// #9：私有名出现在类型成员、对象字面量键、枚举成员、声明名或参数名位置时，
// 保进 AST 并报告位置错误，而不是让整个结构失败。
test "a private type member name is kept" {
    var tree = try parseRecovering("type A = { #foo: string; bar: number };\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .private_identifier));
    try expectDiagnosticLooksLike(&tree, "Private identifiers are not allowed outside class bodies");
    // 私有成员之后的成员和类型别名之后的语句都仍能从 program 根可达
    var reach = try reachableFromProgram(&tree);
    defer reach.deinit();
    try testing.expectEqual(@as(usize, 1), reach.count(.ts_type_alias_declaration));
    try testing.expectEqual(@as(usize, 1), reach.count(.private_identifier));
    try testing.expect(reach.hasName(.private_identifier, "foo"));
    try testing.expectEqual(@as(usize, 2), reach.count(.ts_property_signature));
    try testing.expect(reach.hasName(.identifier_name, "bar"));
    try testing.expectEqual(@as(usize, 1), reach.count(.variable_declaration));
    try testing.expect(reach.hasName(.binding_identifier, "after"));
}

test "a private object literal key is kept" {
    var tree = try parseRecovering("const o = { #foo: 1, bar: 2 };\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .private_identifier));
    try expectDiagnosticLooksLike(&tree, "Private identifiers are not allowed outside class bodies");
    var reach = try reachableFromProgram(&tree);
    defer reach.deinit();
    try testing.expectEqual(@as(usize, 1), reach.count(.object_expression));
    try testing.expectEqual(@as(usize, 2), reach.count(.object_property));
    try testing.expect(reach.hasName(.private_identifier, "foo"));
    try testing.expect(reach.hasName(.identifier_name, "bar"));
    try testing.expectEqual(@as(usize, 2), reach.count(.variable_declaration));
    try testing.expect(reach.hasName(.binding_identifier, "o"));
    try testing.expect(reach.hasName(.binding_identifier, "after"));
}

test "a private enum member name is kept" {
    var tree = try parseRecovering("enum E { #x, y }\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .private_identifier));
    try expectDiagnosticLooksLike(&tree, "An enum member cannot be named with a private identifier");
    var reach = try reachableFromProgram(&tree);
    defer reach.deinit();
    try testing.expectEqual(@as(usize, 1), reach.count(.ts_enum_declaration));
    try testing.expectEqual(@as(usize, 2), reach.count(.ts_enum_member));
    try testing.expect(reach.hasName(.private_identifier, "x"));
    try testing.expect(reach.hasName(.identifier_name, "y"));
    try testing.expectEqual(@as(usize, 1), reach.count(.variable_declaration));
    try testing.expect(reach.hasName(.binding_identifier, "after"));
}

test "a private declared name is kept" {
    var tree = try parseRecovering("const #foo = 3;\nconst after = 1;\n");
    defer tree.deinit();
    // 恢复出的私有绑定加上 `after` 的绑定
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .binding_identifier));
    try expectDiagnosticLooksLike(&tree, "Private identifiers are not allowed in variable declarations");
    var reach = try reachableFromProgram(&tree);
    defer reach.deinit();
    try testing.expectEqual(@as(usize, 2), reach.count(.variable_declaration));
    try testing.expectEqual(@as(usize, 2), reach.count(.variable_declarator));
    try testing.expect(reach.hasName(.binding_identifier, "foo"));
    try testing.expect(reach.hasName(.binding_identifier, "after"));
}

test "a private parameter name is kept" {
    var tree = try parseRecovering("class A { setFoo(#foo: string) {} }\nconst after = 1;\n");
    defer tree.deinit();
    try expectDiagnosticLooksLike(&tree, "Private identifiers cannot be used as parameters");
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .function));
    var reach = try reachableFromProgram(&tree);
    defer reach.deinit();
    try testing.expectEqual(@as(usize, 1), reach.count(.class));
    try testing.expectEqual(@as(usize, 1), reach.count(.method_definition));
    try testing.expect(reach.hasName(.identifier_name, "setFoo"));
    try testing.expect(reach.hasName(.binding_identifier, "foo"));
    try testing.expectEqual(@as(usize, 1), reach.count(.variable_declaration));
    try testing.expect(reach.hasName(.binding_identifier, "after"));
}

test "legal private names stay silent" {
    var tree = try parseRecovering(
        \\class C {
        \\    #x = 1;
        \\    #m() { return this.#x; }
        \\    static #s = 2;
        \\    has(o: object) { return #x in o; }
        \\}
        \\enum E { A, B = 2 }
        \\type T = { foo: string; bar(): number };
        \\
    );
    defer tree.deinit();
    if (tree.hasErrors()) {
        for (tree.diagnostics.items) |diagnostic| std.debug.print("  {s}\n", .{diagnostic.message});
        return error.UnexpectedParseErrors;
    }
    // 五个私有名都走了合法 class 私有名路径，而不是被当作普通标识符吞掉
    try testing.expectEqual(@as(usize, 5), countTag(&tree, .private_identifier));
    var reach = try reachableFromProgram(&tree);
    defer reach.deinit();
    try testing.expectEqual(@as(usize, 5), reach.count(.private_identifier));
    try testing.expectEqual(@as(usize, 1), reach.count(.class));
    try testing.expectEqual(@as(usize, 1), reach.count(.ts_enum_declaration));
    try testing.expectEqual(@as(usize, 1), reach.count(.ts_type_alias_declaration));
}
