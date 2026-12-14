const std = @import("std");
const parser = @import("parser");
const ast = parser.ast;
const testing = std.testing;

fn expectPostOrder(tree: *const ast.Tree) !void {
    try testing.expectEqual(tree.nodes.len - 1, @backingInt(tree.root));
    for (tree.nodes.items(.data), 0..) |data, index| switch (data) {
        inline else => |node| inline for (comptime std.meta.fieldNames(@TypeOf(node))) |name| {
            const value = @field(node, name);
            const children: []const ast.NodeIndex = switch (@TypeOf(value)) {
                ast.NodeIndex => &.{value},
                ast.IndexRange => tree.extra(value),
                else => &.{},
            };
            for (children) |child| {
                if (child == .null or @backingInt(child) < index) continue;
                std.debug.print("{s}.{s}: {d} -> {d}\n", .{ @tagName(data), name, index, @backingInt(child) });
                return error.TestUnexpectedResult;
            }
        },
    };
}

fn expectAnnotation(tree: *const ast.Tree, index: ast.NodeIndex) !void {
    try testing.expect(index != .null);
    try testing.expectEqual(.ts_type_annotation, std.meta.activeTag(tree.data(index)));
}

test "parameter annotations and arrow slots are in postorder" {
    const source =
        \\function f(a: number, {x}: {x: number}, [y]: [number]): void {}
        \\const g = (head, b: number = 1, ...tail: number[]) => b;
        \\const h = (...rest: number[]) => rest;
    ;
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);

    const body = tree.extra(tree.data(tree.root).program.body);
    const f = tree.data(body[0]).function;
    const f_items = tree.extra(tree.data(f.params).formal_parameters.items);
    try testing.expectEqual(@as(usize, 3), f_items.len);
    try expectAnnotation(&tree, tree.data(tree.data(f_items[0]).formal_parameter.pattern).binding_identifier.type_annotation);
    try expectAnnotation(&tree, tree.data(tree.data(f_items[1]).formal_parameter.pattern).object_pattern.type_annotation);
    try expectAnnotation(&tree, tree.data(tree.data(f_items[2]).formal_parameter.pattern).array_pattern.type_annotation);

    const g_decls = tree.extra(tree.data(body[1]).variable_declaration.declarators);
    const g = tree.data(tree.data(g_decls[0]).variable_declarator.init).arrow_function_expression;
    const g_items = tree.extra(tree.data(g.params).formal_parameters.items);
    try testing.expectEqual(@as(usize, 2), g_items.len);
    const assign = tree.data(tree.data(g_items[1]).formal_parameter.pattern).assignment_pattern;
    try expectAnnotation(&tree, tree.data(assign.left).binding_identifier.type_annotation);
    const h_decls = tree.extra(tree.data(body[2]).variable_declaration.declarators);
    const h = tree.data(tree.data(h_decls[0]).variable_declarator.init).arrow_function_expression;
    try expectAnnotation(&tree, tree.data(tree.data(h.params).formal_parameters.rest).binding_rest_element.type_annotation);
    try expectPostOrder(&tree);
}

test "failed parameter annotation is not attached to a recovered slot" {
    const source = "const f = (head, value?: number = ) => head;";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts, .tokens = true });
    defer tree.deinit();
    const close: u32 = @intCast(std.mem.indexOfScalar(u8, source, ')').?);
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const diagnostic = tree.diagnostics.items[0];
    try testing.expect(diagnostic.parse_error);
    try testing.expectEqual(ast.Span{ .start = close, .end = close + 1 }, diagnostic.span);
    try testing.expectEqualStrings("Expected an expression, but found ')'", diagnostic.message);

    const body = tree.extra(tree.data(tree.root).program.body);
    const decls = tree.extra(tree.data(body[0]).variable_declaration.declarators);
    const arrow = tree.data(tree.data(decls[0]).variable_declarator.init).arrow_function_expression;
    const items = tree.extra(tree.data(arrow.params).formal_parameters.items);
    try testing.expectEqual(@as(usize, 2), items.len);
    const recovered = tree.data(tree.data(items[1]).formal_parameter.pattern).binding_identifier;
    try testing.expectEqualStrings("value", tree.string(recovered.name));
    try testing.expect(recovered.optional);
    try testing.expectEqual(ast.NodeIndex.null, recovered.type_annotation);
    var annotations: usize = 0;
    for (tree.nodes.items(.data)) |data| annotations += @intFromBool(data == .ts_type_annotation);
    try testing.expectEqual(@as(usize, 1), annotations);
    try expectPostOrder(&tree);
}
