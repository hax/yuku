const std = @import("std");
const parser = @import("../../parser.zig");
const ast = @import("../../ast.zig");
const testing = std.testing;

fn expectDiagnostic(d: ast.Diagnostic, code: u16, span: ast.Span, message: []const u8) !void {
    try testing.expectEqual(code, d.code);
    try testing.expectEqual(span, d.span);
    try testing.expectEqualStrings(message, d.message);
}

test "recover a stray clause after splitting an empty default export variable" {
    const cases = [_]struct { source: []const u8, var_start: u32, count: usize }{
        .{ .source = "if(1) export default var; else {};", .var_start = 21, .count = 1 },
        .{ .source = "export default if(1) export default var; else {};", .var_start = 36, .count = 2 },
        .{ .source = "if(1) export default var; finally {};", .var_start = 21, .count = 1 },
    };
    for (cases) |case| {
        for ([_]bool{ false, true }) |tokens| {
            var tree = try parser.parse(testing.allocator, case.source, .{ .lang = .ts, .tokens = tokens });
            defer tree.deinit();
            const v = case.var_start;
            const diagnostics = tree.diagnostics.items;
            try testing.expectEqual(case.count + 1, diagnostics.len);
            if (case.count == 2) {
                try expectDiagnostic(diagnostics[0], 1109, .{ .start = 15, .end = 17 }, "Expression expected.");
            }
            try expectDiagnostic(diagnostics[case.count - 1], 1109, .{ .start = v, .end = v + 3 }, "Expression expected.");
            const brace = @as(u32, @intCast(case.source.len)) - 3;
            const clause = ast.Span{ .start = v + 5, .end = brace - 1 };
            try expectDiagnostic(diagnostics[case.count], 0, clause, "Declaration or statement expected");

            const body = tree.extra(tree.data(tree.root).program.body);
            try testing.expectEqual(case.count + 3, body.len);
            const conditional = tree.data(body[case.count - 1]).if_statement;
            try testing.expectEqual(ast.NodeIndex.null, conditional.alternate);
            try testing.expectEqual(.export_default_declaration, std.meta.activeTag(tree.data(conditional.consequent)));
            const variable = tree.data(body[case.count]).variable_declaration;
            try testing.expectEqual(.@"var", variable.kind);
            try testing.expectEqual(@as(usize, 0), tree.extra(variable.declarators).len);
            try testing.expectEqual(.block_statement, std.meta.activeTag(tree.data(body[case.count + 1])));
            try testing.expectEqual(ast.Span{ .start = brace, .end = brace + 2 }, tree.span(body[case.count + 1]));
            try testing.expectEqual(.empty_statement, std.meta.activeTag(tree.data(body[case.count + 2])));
        }
    }
}

test "split recovery leaves clauses owned by an enclosing statement" {
    var tree = try parser.parse(testing.allocator, "switch(1){case 1: if(1) export default var; default: {}}", .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1109), tree.diagnostics.items[0].code);
    const body = tree.extra(tree.data(tree.root).program.body);
    const cases = tree.extra(tree.data(body[0]).switch_statement.cases);
    try testing.expectEqual(@as(usize, 2), cases.len);
    const first = tree.extra(tree.data(cases[0]).switch_case.consequent);
    try testing.expectEqual(@as(usize, 2), first.len);
    try testing.expectEqual(ast.NodeIndex.null, tree.data(first[0]).if_statement.alternate);
    try testing.expectEqual(@as(u32, 0), tree.data(first[1]).variable_declaration.declarators.len);
    try testing.expectEqual(ast.NodeIndex.null, tree.data(cases[1]).switch_case.@"test");
}

test "a real missing separator after a contextual variable name is reported" {
    var tree = try parser.parse(testing.allocator, "export default var\ntype T = number;", .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try expectDiagnostic(tree.diagnostics.items[0], 1109, .{ .start = 15, .end = 18 }, "Expression expected.");
    try expectDiagnostic(tree.diagnostics.items[1], 0, .{ .start = 24, .end = 25 }, "Expected ';' after the statement, but found 'T'");
}
