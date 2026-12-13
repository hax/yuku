const std = @import("std");
const parser = @import("parser");
const ast = parser.ast;
const testing = std.testing;

fn body(tree: *const ast.Tree) []const ast.NodeIndex {
    return tree.extra(tree.data(tree.root).program.body);
}

fn declaration(tree: *const ast.Tree, statement: ast.NodeIndex) ast.VariableDeclarator {
    const declarators = tree.extra(tree.data(statement).variable_declaration.declarators);
    return tree.data(declarators[0]).variable_declarator;
}

fn expectMissingType(tree: *const ast.Tree, start: u32) !void {
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const diagnostic = tree.diagnostics.items[0];
    try testing.expect(diagnostic.parse_error);
    try testing.expectEqual(ast.Span{ .start = start, .end = start + 1 }, diagnostic.span);
    try testing.expectEqualStrings("Expected a type, but found ')'", diagnostic.message);
}

fn expectRecoveredArrow(source: []const u8, start: u32, optional: bool) !void {
    for ([_]bool{ false, true }) |tokens| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts, .tokens = tokens });
        defer tree.deinit();
        try expectMissingType(&tree, start);
        try testing.expectEqual(@as(usize, 1), body(&tree).len);
        const decl = declaration(&tree, body(&tree)[0]);
        try testing.expectEqualStrings("f", tree.string(tree.data(decl.id).binding_identifier.name));
        try testing.expectEqual(ast.Span{ .start = 8, .end = start + 4 }, tree.span(decl.init));
        const arrow = tree.data(decl.init).arrow_function_expression;
        const params = tree.extra(tree.data(arrow.params).formal_parameters.items);
        try testing.expectEqual(@as(usize, 2), params.len);
        for (params, 0..) |node, i| {
            const pattern = tree.data(node).formal_parameter.pattern;
            const binding = tree.data(pattern).binding_identifier;
            try testing.expectEqualStrings("a", tree.string(binding.name));
            try testing.expectEqual(optional and i == 1, binding.optional);
            try testing.expectEqual(ast.NodeIndex.null, binding.type_annotation);
        }
    }
}

test "missing arrow parameter type keeps both parameters" {
    try expectRecoveredArrow("const f=(a,a:)=>0;", 13, false);
}

test "missing optional arrow parameter type keeps the question marker" {
    try expectRecoveredArrow("const f=(a,a?:)=>0;", 14, true);
}

test "missing rest type keeps the existing arrow recovery" {
    var tree = try parser.parse(testing.allocator, "const f=(...a:)=>0;", .{ .lang = .ts });
    defer tree.deinit();
    try expectMissingType(&tree, 14);
    try testing.expectEqual(@as(usize, 1), body(&tree).len);
    const arrow = tree.data(declaration(&tree, body(&tree)[0]).init).arrow_function_expression;
    const params = tree.data(arrow.params).formal_parameters;
    try testing.expectEqual(@as(u32, 0), params.items.len);
    try testing.expectEqual(ast.NodeIndex.null, params.rest);
}

test "a missing type without an arrow keeps the jsx recovery frontier" {
    const source = "const e=<D a=1 {(a,b:)} keep />; let tail;";
    for ([_]bool{ false, true }) |tokens| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .tsx, .tokens = tokens });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        try testing.expectEqualStrings("Expected an attribute value, but found '1'", tree.diagnostics.items[0].message);
        const statements = body(&tree);
        try testing.expectEqual(@as(usize, 2), statements.len);
        const element = tree.data(declaration(&tree, statements[0]).init).jsx_element;
        const attributes = tree.extra(tree.data(element.opening_element).jsx_opening_element.attributes);
        try testing.expectEqual(@as(usize, 2), attributes.len);
        const name = tree.data(attributes[1]).jsx_attribute.name;
        try testing.expectEqualStrings("keep", tree.string(tree.data(name).jsx_identifier.name));
        try testing.expectEqualStrings("tail", tree.string(tree.data(declaration(&tree, statements[1]).id).binding_identifier.name));
        if (tokens) {
            const suffix = tree.tokensIn(.{ .start = 20, .end = 22 });
            try testing.expectEqual(@as(usize, 2), suffix.len);
            try testing.expectEqual(.colon, suffix[0].tag);
            try testing.expectEqual(.right_paren, suffix[1].tag);
        }
    }
}
