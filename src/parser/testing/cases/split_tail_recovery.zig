const std = @import("std");
const parser = @import("parser");
const ast = parser.ast;
const testing = std.testing;

test "preserve a split declaration tail across a line break" {
    const cases = [_]struct {
        source: []const u8,
        tail: ast.NodeTag,
        start: u32,
        separator: u32,
        message: []const u8,
    }{
        .{
            .source = "export default var\ntype T = number;",
            .tail = .ts_type_alias_declaration,
            .start = 19,
            .separator = 24,
            .message = "Expected ';' after the statement, but found 'T'",
        },
        .{
            .source = "export default var/*\n*/namespace N {}",
            .tail = .ts_module_declaration,
            .start = 23,
            .separator = 33,
            .message = "Expected ';' after the statement, but found 'N'",
        },
    };
    for (cases) |case| {
        for ([_]bool{ false, true }) |tokens| {
            var tree = try parser.parse(testing.allocator, case.source, .{ .lang = .ts, .tokens = tokens });
            defer tree.deinit();
            const body = tree.extra(tree.data(tree.root).program.body);
            try testing.expectEqual(@as(usize, 2), body.len);
            try testing.expectEqual(.export_default_declaration, std.meta.activeTag(tree.data(body[0])));
            try testing.expectEqual(ast.Span{ .start = 0, .end = 14 }, tree.span(body[0]));
            try testing.expectEqual(case.tail, std.meta.activeTag(tree.data(body[1])));
            try testing.expectEqual(ast.Span{ .start = case.start, .end = @intCast(case.source.len) }, tree.span(body[1]));
            const diagnostics = tree.diagnostics.items;
            try testing.expectEqual(@as(usize, 2), diagnostics.len);
            try testing.expectEqual(@as(u16, 1109), diagnostics[0].code);
            try testing.expectEqual(ast.Span{ .start = 15, .end = 18 }, diagnostics[0].span);
            try testing.expectEqual(ast.Span{ .start = case.separator, .end = case.separator + 1 }, diagnostics[1].span);
            try testing.expectEqualStrings(case.message, diagnostics[1].message);
        }
    }
}

test "a contextual binding after a split still takes variable suffixes" {
    var tree = try parser.parse(testing.allocator, "export default var\ntype: number, T = 0;", .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1109), tree.diagnostics.items[0].code);
    const body = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 2), body.len);
    const decls = tree.extra(tree.data(body[1]).variable_declaration.declarators);
    try testing.expectEqual(@as(usize, 2), decls.len);
    try testing.expectEqual(ast.Span{ .start = 19, .end = 31 }, tree.span(decls[0]));
    try testing.expectEqual(.numeric_literal, std.meta.activeTag(tree.data(tree.data(decls[1]).variable_declarator.init)));
}

test "preserve statements after an orphan clause colon in a split tail" {
    const cases = [_]struct {
        source: []const u8,
        colon: ast.Span,
        next: ast.NodeTag,
        start: u32,
    }{
        .{ .source = "if(1) export default var; default: ;", .colon = .{ .start = 33, .end = 34 }, .next = .empty_statement, .start = 35 },
        .{ .source = "if(1) export default var; catch: {}", .colon = .{ .start = 31, .end = 32 }, .next = .block_statement, .start = 33 },
    };
    for (cases) |case| {
        for ([_]bool{ false, true }) |tokens| {
            var tree = try parser.parse(testing.allocator, case.source, .{ .lang = .ts, .tokens = tokens });
            defer tree.deinit();
            const body = tree.extra(tree.data(tree.root).program.body);
            try testing.expectEqual(@as(usize, 3), body.len);
            try testing.expectEqual(ast.NodeIndex.null, tree.data(body[0]).if_statement.alternate);
            try testing.expectEqual(@as(u32, 0), tree.data(body[1]).variable_declaration.declarators.len);
            try testing.expectEqual(case.next, std.meta.activeTag(tree.data(body[2])));
            try testing.expectEqual(ast.Span{ .start = case.start, .end = @intCast(case.source.len) }, tree.span(body[2]));
            const diagnostics = tree.diagnostics.items;
            try testing.expectEqual(@as(usize, 3), diagnostics.len);
            try testing.expectEqual(@as(u16, 1109), diagnostics[0].code);
            try testing.expectEqual(ast.Span{ .start = 26, .end = case.colon.start }, diagnostics[1].span);
            try testing.expectEqual(case.colon, diagnostics[2].span);
            try testing.expectEqualStrings("Expected an expression, but found ':'", diagnostics[2].message);
        }
    }
}
