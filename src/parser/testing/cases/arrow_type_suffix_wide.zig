const std = @import("std");
const parser = @import("parser");
const ast = parser.ast;
const testing = std.testing;

const Case = struct {
    source: []const u8,
    close: u32,
    missing_default: bool = false,
    optional: bool = false,
    rest: bool = false,
};

fn expectRecoveredArrow(case: Case, tokens: bool) !void {
    var tree = try parser.parse(testing.allocator, case.source, .{ .lang = .ts, .tokens = tokens });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const diagnostic = tree.diagnostics.items[0];
    try testing.expect(diagnostic.parse_error);
    try testing.expectEqual(ast.Span{ .start = case.close, .end = case.close + 1 }, diagnostic.span);
    try testing.expectEqualStrings(if (case.missing_default) "Expected an expression, but found ')'" else "Expected a type, but found ')'", diagnostic.message);

    const body = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 1), body.len);
    try testing.expectEqual(ast.Span{ .start = 0, .end = case.close + 5 }, tree.span(body[0]));
    const decls = tree.extra(tree.data(body[0]).variable_declaration.declarators);
    try testing.expectEqual(@as(usize, 1), decls.len);
    const decl = tree.data(decls[0]).variable_declarator;
    try testing.expectEqualStrings("f", tree.string(tree.data(decl.id).binding_identifier.name));
    try testing.expectEqual(ast.Span{ .start = 8, .end = case.close + 4 }, tree.span(decl.init));
    const arrow = tree.data(decl.init).arrow_function_expression;
    const params = tree.data(arrow.params).formal_parameters;
    const items = tree.extra(params.items);
    try testing.expectEqual(@as(usize, if (case.rest) 1 else 2), items.len);
    const first = tree.data(tree.data(items[0]).formal_parameter.pattern).binding_identifier;
    try testing.expectEqualStrings("a", tree.string(first.name));
    if (case.rest) {
        try testing.expect(params.rest != .null);
        const rest = tree.data(params.rest).binding_rest_element;
        try testing.expectEqualStrings("b", tree.string(tree.data(rest.argument).binding_identifier.name));
    } else {
        try testing.expectEqual(ast.NodeIndex.null, params.rest);
        const second = tree.data(tree.data(items[1]).formal_parameter.pattern).binding_identifier;
        try testing.expectEqualStrings("a", tree.string(second.name));
        try testing.expectEqual(case.optional, second.optional);
    }
    if (tokens) {
        const frontier = tree.tokensIn(.{ .start = case.close, .end = case.close + 3 });
        try testing.expectEqual(@as(usize, 2), frontier.len);
        try testing.expectEqual(.right_paren, frontier[0].tag);
        try testing.expectEqual(.arrow, frontier[1].tag);
    }
}

test "partial arrow parameter suffixes keep both parameter slots" {
    const cases = [_]Case{
        .{ .source = "const f=(a,a: number | )=>0;", .close = 23 },
        .{ .source = "const f=(a,a: | )=>0;", .close = 16 },
        .{ .source = "const f=(a,a: number = )=>0;", .close = 23, .missing_default = true },
        .{ .source = "const f=(a,a?: number = )=>0;", .close = 24, .missing_default = true, .optional = true },
        .{ .source = "const f=(a,...b:)=>0;", .close = 16, .rest = true },
    };
    for ([_]bool{ false, true }) |tokens| {
        for (cases) |case| try expectRecoveredArrow(case, tokens);
    }
}

test "a line terminator in trivia prevents partial suffix recovery" {
    const source = "const f=(a,a: number | ) /*\n*/ =>0;";
    for ([_]bool{ false, true }) |tokens| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts, .tokens = tokens });
        defer tree.deinit();
        const diagnostic = tree.diagnostics.items[0];
        try testing.expectEqual(ast.Span{ .start = 12, .end = 13 }, diagnostic.span);
        try testing.expectEqualStrings("Expected ',' or ')' in the parenthesized expression, but found ':'", diagnostic.message);
        try testing.expectEqual(@as(u32, 0), tree.data(tree.root).program.body.len);
    }
}
