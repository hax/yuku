const std = @import("std");
const parser = @import("parser");

const helpers = @import("../helpers.zig");

const ast = parser.ast;
const testing = std.testing;

fn bodyOf(tree: *const ast.Tree) []const ast.NodeIndex {
    return tree.extra(tree.data(tree.root).program.body);
}

fn expectDirective(tree: *const ast.Tree, index: ast.NodeIndex) !void {
    const data = tree.data(index);
    try testing.expect(data == .directive);
    try testing.expectEqualStrings("use strict", tree.string(data.directive.value));
    try testing.expectEqual(ast.Span{ .start = 0, .end = 0 }, tree.span(index));
    try testing.expect(tree.span(data.directive.expression).start == 0);
}

test "the strict option puts the directive first in the program prologue" {
    var tree = try parser.parse(testing.allocator, "with (x) {}", .{
        .source_type = .script,
        .strict = true,
    });
    defer tree.deinit();

    const body = bodyOf(&tree);
    try testing.expectEqual(@as(usize, 2), body.len);
    try expectDirective(&tree, body[0]);
    try testing.expect(tree.data(body[1]) == .with_statement);
    // wire 序列化按后序检查，program 必须是最后一个节点
    try testing.expect(@backingInt(tree.root) + 1 == tree.nodes.len);
}

test "the strict option is off by default" {
    var tree = try parser.parse(testing.allocator, "with (x) {}", .{ .source_type = .script });
    defer tree.deinit();

    const body = bodyOf(&tree);
    try testing.expectEqual(@as(usize, 1), body.len);
    try testing.expect(tree.data(body[0]) == .with_statement);
}

test "the strict option leaves a module alone" {
    var tree = try parser.parse(testing.allocator, "with (x) {}", .{
        .source_type = .module,
        .strict = true,
    });
    defer tree.deinit();

    const body = bodyOf(&tree);
    try testing.expectEqual(@as(usize, 1), body.len);
    try testing.expect(tree.data(body[0]) == .with_statement);
}

test "the strict option keeps a use strict directive the prologue already has" {
    var tree = try parser.parse(testing.allocator, "\"use strict\";\nwith (x) {}", .{
        .source_type = .script,
        .strict = true,
    });
    defer tree.deinit();

    // 注入的话这里会是 3，多出来的正是指令；2 证明判据读到了已有指令并跳过
    const body = bodyOf(&tree);
    try testing.expectEqual(@as(usize, 2), body.len);
    try testing.expect(tree.data(body[0]) == .directive);
    try testing.expectEqualStrings("use strict", tree.string(tree.data(body[0]).directive.value));
}

test "the strict option adds the directive after a different prologue directive" {
    var tree = try parser.parse(testing.allocator, "\"use asm\";\nwith (x) {}", .{
        .source_type = .script,
        .strict = true,
    });
    defer tree.deinit();

    const body = bodyOf(&tree);
    try testing.expectEqual(@as(usize, 3), body.len);
    try expectDirective(&tree, body[0]);
    try testing.expectEqualStrings("use asm", tree.string(tree.data(body[1]).directive.value));
}

test "the strict option reads the prologue, not the rest of the body" {
    var tree = try parser.parse(testing.allocator, "foo();\n\"use strict\";", .{
        .source_type = .script,
        .strict = true,
    });
    defer tree.deinit();

    const body = bodyOf(&tree);
    try testing.expectEqual(@as(usize, 3), body.len);
    try expectDirective(&tree, body[0]);
    try testing.expect(tree.data(body[1]) == .expression_statement);
    try testing.expect(tree.data(body[2]) == .expression_statement);
}

test "the strict option covers a commonjs body" {
    var tree = try parser.parse(testing.allocator, "with (x) {}", .{
        .source_type = .commonjs,
        .strict = true,
    });
    defer tree.deinit();

    const body = bodyOf(&tree);
    try testing.expectEqual(@as(usize, 2), body.len);
    try expectDirective(&tree, body[0]);
}

test "the strict option opens the program scope before any statement" {
    var a = try helpers.analyzeAllowErrors("with (x) {}", .{
        .source_type = .script,
        .strict = true,
    });
    defer a.deinit();

    try testing.expect(a.sem.scopes.get(a.sem.scopeOf(a.tree.root)).flags.strict);
    try testing.expect(a.tree.diagnostics.items.len == 1);
    try testing.expectEqualStrings(
        "'with' statements are not allowed in strict mode.",
        a.tree.diagnostics.items[0].message,
    );
}

test "without the strict option the program scope stays sloppy" {
    var a = try helpers.analyzeAllowErrors("with (x) {}", .{ .source_type = .script });
    defer a.deinit();

    try testing.expect(!a.sem.scopes.get(a.sem.scopeOf(a.tree.root)).flags.strict);
    try testing.expect(a.tree.diagnostics.items.len == 0);
}

test "the synthesized directive prints and survives comment attachment" {
    var tree = try parser.parse(testing.allocator, "// lead\nwith (x) {}", .{
        .source_type = .script,
        .strict = true,
        .comments = .attach,
    });
    defer tree.deinit();

    try expectDirective(&tree, bodyOf(&tree)[0]);

    const printed = try parser.codegen.generate(testing.allocator, &tree, .{ .comments = .all });
    defer printed.deinit(testing.allocator);
    try testing.expectEqualStrings("\"use strict\";\n// lead\nwith (x) {}", printed.code);
}
