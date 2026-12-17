const std = @import("std");
const parser = @import("parser");

const helpers = @import("../helpers.zig");

const ast = parser.ast;
const testing = std.testing;

/// Parses TS source and returns the tree even when recovery diagnostics fire, so a
/// test can assert on the nodes the parser kept.
fn parseRecovering(source: []const u8) !ast.Tree {
    return parser.parse(testing.allocator, source, .{ .lang = .ts });
}

/// The same, for source whose recovery depends on JSX being possible.
fn parseRecoveringTsx(source: []const u8) !ast.Tree {
    return parser.parse(testing.allocator, source, .{ .lang = .tsx });
}

fn countTag(tree: *const ast.Tree, comptime tag: ast.NodeTag) usize {
    var count: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        if (std.meta.activeTag(tree.data(@fromBackingInt(i))) == tag) count += 1;
    }
    return count;
}

/// The function declarations that have no body, as an ambient signature has.
fn countDeclareFunctions(tree: *const ast.Tree) usize {
    var count: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const data = tree.data(@fromBackingInt(i));
        if (std.meta.activeTag(data) == .function and data.function.type == .ts_declare_function) {
            count += 1;
        }
    }
    return count;
}

/// The named tuple members whose `?` sits before the colon, wherever they are.
fn countOptionalNamedTupleMembers(tree: *const ast.Tree) usize {
    var count: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const data = tree.data(@fromBackingInt(i));
        if (std.meta.activeTag(data) == .ts_named_tuple_member and data.ts_named_tuple_member.optional) {
            count += 1;
        }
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

test "a class declaration reads recovered heritage items before its own body" {
    const cases = [_]struct {
        source: []const u8,
        first_tag: ast.NodeTag,
        spans: []const ast.Span,
    }{
        .{
            .source = "class C extends async () => {} {}",
            .first_tag = .call_expression,
            .spans = &.{.{ .start = 25, .end = 27 }},
        },
        .{
            .source = "class C extends async x => x {}",
            .first_tag = .identifier_reference,
            .spans = &.{ .{ .start = 22, .end = 23 }, .{ .start = 24, .end = 26 } },
        },
        .{
            .source = "class C extends Base\nfunction named(){} {}",
            .first_tag = .identifier_reference,
            .spans = &.{.{ .start = 21, .end = 29 }},
        },
        .{
            .source = "class C extends async function(){} {}",
            .first_tag = .function,
            .spans = &.{},
        },
    };
    for (cases) |case| {
        for ([_]bool{ false, true }) |tokens| {
            var tree = try parser.parse(testing.allocator, case.source, .{ .source_type = .script, .tokens = tokens });
            defer tree.deinit();
            const statements = tree.extra(tree.data(tree.root).program.body);
            try testing.expectEqual(@as(usize, 1), statements.len);
            const class = tree.data(statements[0]).class;
            try testing.expectEqual(case.first_tag, std.meta.activeTag(tree.data(class.super_class)));
            try testing.expectEqual(@as(u32, @intCast(case.source.len)), tree.span(class.body).end);
            try testing.expectEqual(case.spans.len, tree.diagnostics.items.len);
            for (tree.diagnostics.items, case.spans) |d, span| {
                try testing.expectEqual(@as(u16, 1005), d.code);
                try testing.expectEqual(span, d.span);
                try testing.expectEqualStrings("',' expected.", d.message);
                try testing.expect(d.parse_error);
            }
        }
    }
}

test "heritage arrows split the variable initializer but not a standalone class" {
    const Shape = struct { tag: ast.NodeTag, start: u32, end: u32 };
    const Diagnostic = struct { code: u16, start: u32, end: u32 };
    const Cases = struct {
        source: []const u8,
        body: []const Shape,
        class_body: ast.Span,
        diagnostics: []const Diagnostic,
        parens: usize = 0,
        declarations: usize = 0,
    };
    const cases: []const Cases = &.{
        .{ .source = "class C extends async => {} {}", .body = &.{.{ .tag = .class, .start = 0, .end = 30 }}, .class_body = .{ .start = 28, .end = 30 }, .diagnostics = &.{.{ .code = 1005, .start = 22, .end = 24 }} },
        .{ .source = "export default class extends async => {} {}", .body = &.{.{ .tag = .export_default_declaration, .start = 0, .end = 43 }}, .class_body = .{ .start = 41, .end = 43 }, .diagnostics = &.{.{ .code = 1005, .start = 35, .end = 37 }} },
        .{ .source = "(class extends async => {} {});", .body = &.{.{ .tag = .expression_statement, .start = 0, .end = 31 }}, .class_body = .{ .start = 27, .end = 29 }, .diagnostics = &.{.{ .code = 1005, .start = 21, .end = 23 }} },
        .{ .source = "x = class extends async => {} {};", .body = &.{.{ .tag = .expression_statement, .start = 0, .end = 33 }}, .class_body = .{ .start = 30, .end = 32 }, .diagnostics = &.{.{ .code = 1005, .start = 24, .end = 26 }} },
        .{ .source = "foo(class extends async => {} {});", .body = &.{.{ .tag = .expression_statement, .start = 0, .end = 34 }}, .class_body = .{ .start = 30, .end = 32 }, .diagnostics = &.{.{ .code = 1005, .start = 24, .end = 26 }} },
        .{ .source = "(class extends async x => x {});", .body = &.{.{ .tag = .expression_statement, .start = 0, .end = 32 }}, .class_body = .{ .start = 28, .end = 30 }, .diagnostics = &.{ .{ .code = 1005, .start = 21, .end = 22 }, .{ .code = 1005, .start = 23, .end = 25 } } },
        .{
            .source = "var C = class extends async => {} {};",
            .body = &.{
                .{ .tag = .variable_declaration, .start = 0, .end = 27 },
                .{ .tag = .block_statement, .start = 31, .end = 33 },
                .{ .tag = .block_statement, .start = 34, .end = 36 },
                .{ .tag = .empty_statement, .start = 36, .end = 37 },
            },
            .class_body = .{ .start = 27, .end = 27 },
            .diagnostics = &.{.{ .code = 1005, .start = 28, .end = 30 }},
            .declarations = 1,
        },
        .{
            .source = "var C = (class extends async => {} {});",
            .body = &.{
                .{ .tag = .variable_declaration, .start = 0, .end = 28 },
                .{ .tag = .block_statement, .start = 32, .end = 34 },
                .{ .tag = .block_statement, .start = 35, .end = 37 },
                .{ .tag = .empty_statement, .start = 38, .end = 39 },
            },
            .class_body = .{ .start = 28, .end = 28 },
            .diagnostics = &.{ .{ .code = 1005, .start = 29, .end = 31 }, .{ .code = 1128, .start = 37, .end = 38 } },
            .parens = 1,
            .declarations = 1,
        },
        .{
            .source = "var C = ((class extends async => {} {}));",
            .body = &.{
                .{ .tag = .variable_declaration, .start = 0, .end = 29 },
                .{ .tag = .block_statement, .start = 33, .end = 35 },
                .{ .tag = .block_statement, .start = 36, .end = 38 },
                .{ .tag = .empty_statement, .start = 40, .end = 41 },
            },
            .class_body = .{ .start = 29, .end = 29 },
            .diagnostics = &.{ .{ .code = 1005, .start = 30, .end = 32 }, .{ .code = 1128, .start = 38, .end = 39 }, .{ .code = 1128, .start = 39, .end = 40 } },
            .parens = 2,
            .declarations = 1,
        },
        .{
            .source = "var C = class extends async () => {} {};",
            .body = &.{
                .{ .tag = .variable_declaration, .start = 0, .end = 30 },
                .{ .tag = .block_statement, .start = 34, .end = 36 },
                .{ .tag = .block_statement, .start = 37, .end = 39 },
                .{ .tag = .empty_statement, .start = 39, .end = 40 },
            },
            .class_body = .{ .start = 30, .end = 30 },
            .diagnostics = &.{.{ .code = 1005, .start = 31, .end = 33 }},
            .declarations = 1,
        },
        .{
            .source = "var C = class extends async x => x {};",
            .body = &.{
                .{ .tag = .variable_declaration, .start = 0, .end = 29 },
                .{ .tag = .expression_statement, .start = 33, .end = 34 },
                .{ .tag = .block_statement, .start = 35, .end = 37 },
                .{ .tag = .empty_statement, .start = 37, .end = 38 },
            },
            .class_body = .{ .start = 29, .end = 29 },
            .diagnostics = &.{ .{ .code = 1005, .start = 28, .end = 29 }, .{ .code = 1005, .start = 30, .end = 32 }, .{ .code = 1434, .start = 33, .end = 34 } },
            .declarations = 1,
        },
        .{
            .source = "let a = 1, C = class extends async => {} {};",
            .body = &.{
                .{ .tag = .variable_declaration, .start = 0, .end = 34 },
                .{ .tag = .block_statement, .start = 38, .end = 40 },
                .{ .tag = .block_statement, .start = 41, .end = 43 },
                .{ .tag = .empty_statement, .start = 43, .end = 44 },
            },
            .class_body = .{ .start = 34, .end = 34 },
            .diagnostics = &.{.{ .code = 1005, .start = 35, .end = 37 }},
            .declarations = 2,
        },
        .{
            .source = "var C = class extends async => {} {\n};",
            .body = &.{
                .{ .tag = .variable_declaration, .start = 0, .end = 27 },
                .{ .tag = .block_statement, .start = 31, .end = 33 },
                .{ .tag = .block_statement, .start = 34, .end = 37 },
                .{ .tag = .empty_statement, .start = 37, .end = 38 },
            },
            .class_body = .{ .start = 27, .end = 27 },
            .diagnostics = &.{.{ .code = 1005, .start = 28, .end = 30 }},
            .declarations = 1,
        },
    };
    for (cases) |case| {
        for ([_]bool{ false, true }) |tokens| {
            var tree = try parser.parse(testing.allocator, case.source, .{ .tokens = tokens });
            defer tree.deinit();
            const body = tree.extra(tree.data(tree.root).program.body);
            try testing.expectEqual(case.body.len, body.len);
            for (body, case.body) |statement, shape| {
                try testing.expectEqual(shape.tag, std.meta.activeTag(tree.data(statement)));
                try testing.expectEqual(ast.Span{ .start = shape.start, .end = shape.end }, tree.span(statement));
            }
            try testing.expectEqual(@as(usize, 1), countTag(&tree, .class));
            for (tree.nodes.items(.data)) |node| {
                if (node == .class) try testing.expectEqual(case.class_body, tree.span(node.class.body));
            }
            if (case.declarations != 0) {
                const declarations = tree.extra(tree.data(body[0]).variable_declaration.declarators);
                try testing.expectEqual(case.declarations, declarations.len);
                var init = tree.data(declarations[declarations.len - 1]).variable_declarator.init;
                for (0..case.parens) |_| init = tree.data(init).parenthesized_expression.expression;
                try testing.expectEqual(ast.ClassType.class_expression, tree.data(init).class.type);
            }
            try testing.expectEqual(case.diagnostics.len, tree.diagnostics.items.len);
            for (tree.diagnostics.items, case.diagnostics) |d, want| {
                try testing.expectEqual(want.code, d.code);
                try testing.expectEqual(ast.Span{ .start = want.start, .end = want.end }, d.span);
                try testing.expect(d.parse_error);
            }
            if (tokens) for (tree.tokens) |token| {
                if (token.tag != .eof) try testing.expect(token.span.start < token.span.end);
            };
        }
    }
}

test "a parenthesized arrow can still be the superclass in an initializer" {
    const source = "var C = ((class extends (x => x) { m(){} })), D = 0;";
    var tree = try parseRecovering(source);
    defer tree.deinit();
    const body = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 1), body.len);
    const declarations = tree.extra(tree.data(body[0]).variable_declaration.declarators);
    try testing.expectEqual(@as(usize, 2), declarations.len);
    var init = tree.data(declarations[0]).variable_declarator.init;
    for (0..2) |_| init = tree.data(init).parenthesized_expression.expression;
    const class = tree.data(init).class;
    const superclass = tree.data(class.super_class).parenthesized_expression.expression;
    try testing.expectEqual(ast.NodeTag.arrow_function_expression, std.meta.activeTag(tree.data(superclass)));
    try testing.expectEqual(@as(usize, 1), tree.extra(tree.data(class.body).class_body.body).len);
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
}

test "single statement class diagnostics keep the class through each gate" {
    const class_placement = "'class' declarations can only be declared inside a block.";
    const class_name = "A class declaration without the 'default' modifier must have a name.";
    const label_placement = "A label is not allowed here.";
    const Want = struct { code: u16, start: u32, end: u32, message: []const u8 };
    const cases = [_]struct {
        source: []const u8,
        expect: []const Want,
        lang: ast.Lang = .ts,
        has_parse_error: bool = false,
        anonymous: bool = false,
    }{
        .{ .source = "if (true) class C {}", .expect = &.{.{ .code = 1156, .start = 16, .end = 17, .message = class_placement }} },
        .{ .source = "L: class C {}", .expect = &.{.{ .code = 1344, .start = 0, .end = 1, .message = label_placement }} },
        .{
            .source = "if (true) L: class C {}",
            .expect = &.{
                .{ .code = 1344, .start = 10, .end = 11, .message = label_placement },
                .{ .code = 1156, .start = 19, .end = 20, .message = class_placement },
            },
        },
        .{
            .source = "if (true) a: b: class C {}",
            .expect = &.{
                .{ .code = 1344, .start = 13, .end = 14, .message = label_placement },
                .{ .code = 1156, .start = 22, .end = 23, .message = class_placement },
            },
        },
        .{ .source = "with ({}) class C {}", .expect = &.{} },
        .{
            .source = "with ({}) class C {}",
            .lang = .js,
            .expect = &.{.{
                .code = 0,
                .start = 10,
                .end = 17,
                .message = "Classes can only be declared at the top level or inside a block",
            }},
        },
        .{ .source = "if (true) class C {}\nconst = ;", .expect = &.{}, .has_parse_error = true },
        .{
            .source = "if (true) class {}",
            .expect = &.{
                .{ .code = 1156, .start = 10, .end = 15, .message = class_placement },
                .{ .code = 1211, .start = 10, .end = 15, .message = class_name },
            },
            .anonymous = true,
        },
        .{
            .source = "L: class {}",
            .expect = &.{
                .{ .code = 1344, .start = 0, .end = 1, .message = label_placement },
                .{ .code = 1211, .start = 3, .end = 8, .message = class_name },
            },
            .anonymous = true,
        },
        .{ .source = "with ({}) class {}", .expect = &.{}, .anonymous = true },
    };
    for (cases) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{ .lang = case.lang, .source_type = .script });
        defer tree.deinit();
        var node = tree.extra(tree.data(tree.root).program.body)[0];
        while (true) node = switch (tree.data(node)) {
            .if_statement => |statement| statement.consequent,
            .labeled_statement => |statement| statement.body,
            .with_statement => |statement| statement.body,
            else => break,
        };
        try testing.expectEqual(ast.ClassType.class_declaration, tree.data(node).class.type);
        try testing.expectEqual(case.anonymous, tree.data(node).class.id == .null);
        try testing.expectEqual(case.expect.len + @intFromBool(case.has_parse_error), tree.diagnostics.items.len);
        if (case.has_parse_error) try testing.expect(tree.diagnostics.items[0].parse_error);
        for (tree.diagnostics.items[0..case.expect.len], case.expect) |d, want| {
            try testing.expectEqual(want.code, d.code);
            try testing.expectEqual(ast.Span{ .start = want.start, .end = want.end }, d.span);
            try testing.expectEqualStrings(want.message, d.message);
        }
    }
}

test "numeric suffixes keep both tokens and preserve class fields" {
    const cases = [_]struct { source: []const u8, suffix: ?ast.Span }{
        .{ .source = "class C { readonly 1suffix: number }", .suffix = .{ .start = 20, .end = 26 } },
        .{ .source = "class C { readonly 1; suffix: number }", .suffix = null },
    };
    for (cases) |case| {
        for ([_]bool{ false, true }) |tokens| {
            var tree = try parser.parse(testing.allocator, case.source, .{ .lang = .ts, .source_type = .script, .tokens = tokens });
            defer tree.deinit();
            const statements = tree.extra(tree.data(tree.root).program.body);
            try testing.expectEqual(@as(usize, 1), statements.len);
            const class = tree.data(statements[0]).class;
            const members = tree.extra(tree.data(class.body).class_body.body);
            try testing.expectEqual(@as(usize, 2), members.len);
            const first = tree.data(members[0]).property_definition;
            try testing.expect(first.readonly);
            try testing.expectEqual(ast.NodeTag.numeric_literal, std.meta.activeTag(tree.data(first.key)));
            const second = tree.data(members[1]).property_definition;
            try testing.expect(second.type_annotation != .null);
            try testing.expectEqualStrings("suffix", tree.string(tree.data(second.key).identifier_name.name));
            if (case.suffix) |span| {
                try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
                const d = tree.diagnostics.items[0];
                try testing.expectEqual(@as(u16, 1351), d.code);
                try testing.expectEqual(span, d.span);
                try testing.expectEqualStrings("An identifier or keyword cannot immediately follow a numeric literal.", d.message);
                try testing.expectEqual(ast.Layer.lexical, d.layer);
                try testing.expect(d.parse_error);
                if (tokens) {
                    var saw_suffix = false;
                    for (tree.tokens[1..], 1..) |token, i| {
                        if (token.span.start != span.start) continue;
                        try testing.expectEqual(ast.TokenTag.identifier, token.tag);
                        try testing.expectEqual(ast.TokenTag.numeric_literal, tree.tokens[i - 1].tag);
                        try testing.expectEqual(span.start, tree.tokens[i - 1].span.end);
                        saw_suffix = true;
                    }
                    try testing.expect(saw_suffix);
                }
            } else try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
        }
    }
}

test "an async arrow reserves await only in its own parenthesized head" {
    const source = "async({await}) => 1; async await => 1; async(await x); async (await) => 1;";
    for ([_]bool{ false, true }) |tokens| {
        var tree = try parser.parse(testing.allocator, source, .{ .source_type = .script, .tokens = tokens });
        defer tree.deinit();
        const statements = tree.extra(tree.data(tree.root).program.body);
        try testing.expectEqual(@as(usize, 4), statements.len);
        const bare = tree.data(tree.data(statements[1]).expression_statement.expression).arrow_function_expression;
        const param = tree.extra(tree.data(bare.params).formal_parameters.items)[0];
        const binding = tree.data(tree.data(param).formal_parameter.pattern).binding_identifier;
        try testing.expectEqualStrings("await", tree.string(binding.name));
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .await_expression));
        try testing.expectEqual(@as(usize, 3), tree.diagnostics.items.len);
        try testing.expectEqualSlices(u16, &.{ 1359, 1375, 1359 }, &.{
            tree.diagnostics.items[0].code,
            tree.diagnostics.items[1].code,
            tree.diagnostics.items[2].code,
        });
        for (tree.diagnostics.items) |d| {
            try testing.expect(d.checker_grammar);
            try testing.expect(!d.parse_error);
        }
    }
}

test "an unterminated escape string recovers as one statement without a token" {
    const cases = [_]struct { source: []const u8, report_end: bool }{
        .{ .source = "'\\x1   ", .report_end = true },
        .{ .source = "'\\x1", .report_end = false },
        .{ .source = "'\\x", .report_end = false },
        .{ .source = "\"\\u", .report_end = false },
        .{ .source = "'\\xQ\\u1", .report_end = false },
        .{ .source = "'\\x1\\", .report_end = false },
    };
    for (cases) |case| {
        for ([_]bool{ false, true }) |tokens| {
            var tree = try parser.parse(testing.allocator, case.source, .{ .tokens = tokens });
            defer tree.deinit();
            const end: u32 = @intCast(case.source.len);
            const span: ast.Span = .{ .start = 0, .end = end };
            const body = tree.extra(tree.data(tree.root).program.body);
            try testing.expectEqual(@as(usize, 1), body.len);
            try testing.expectEqual(span, tree.span(body[0]));
            const expr = tree.data(body[0]).expression_statement.expression;
            try testing.expectEqual(span, tree.span(expr));
            const literal = tree.data(expr).string_literal;
            try testing.expectEqualStrings(case.source, tree.string(literal.raw));
            try testing.expectEqualStrings(case.source[1..], tree.string(literal.value));
            try testing.expectEqual(@as(usize, if (case.report_end) 2 else 1), tree.diagnostics.items.len);
            try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);
            try testing.expectEqual(ast.Span{ .start = 2, .end = 3 }, tree.diagnostics.items[0].span);
            if (case.report_end) {
                const diagnostic = tree.diagnostics.items[1];
                try testing.expectEqual(@as(u16, 1002), diagnostic.code);
                try testing.expectEqual(ast.Span{ .start = end, .end = end }, diagnostic.span);
                try testing.expectEqualStrings("Unterminated string literal.", diagnostic.message);
            }
            if (tokens) {
                try testing.expectEqual(@as(usize, 1), tree.tokens.len);
                try testing.expectEqual(.eof, tree.tokens[0].tag);
            }
        }
    }
}

test "an unterminated escape string leaves the line break for the next statement" {
    const source = "/* lead */ '\\x1 \r\nnext;";
    var tree = try parser.parse(testing.allocator, source, .{ .tokens = true });
    defer tree.deinit();
    const body = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 2), body.len);
    try testing.expectEqual(.expression_statement, std.meta.activeTag(tree.data(body[0])));
    try testing.expectEqual(ast.Span{ .start = 11, .end = 16 }, tree.span(body[0]));
    try testing.expectEqual(ast.Span{ .start = 18, .end = 23 }, tree.span(body[1]));
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1002), tree.diagnostics.items[1].code);
    try testing.expectEqual(ast.Span{ .start = 16, .end = 16 }, tree.diagnostics.items[1].span);
    try testing.expectEqual(@as(usize, 3), tree.tokens.len);
    try testing.expectEqual(.identifier, tree.tokens[0].tag);
    try testing.expect(tree.tokens[0].hasLineTerminatorBefore());
}

// #9: a private name used as a type member / object literal key / enum member /
// declared name / parameter name is kept in the AST instead of failing the whole
// construct, and the placement is reported.
test "a private type member name is kept" {
    var tree = try parseRecovering("type A = { #foo: string; bar: number };\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .private_identifier));
    try expectDiagnosticLooksLike(&tree, "Private identifiers are not allowed outside class bodies.");
    // the member after the private one, and the statement after the type alias, still parse
    try testing.expect(countTag(&tree, .binding_identifier) >= 1);
}

test "a private object literal key is kept" {
    var tree = try parseRecovering("const o = { #foo: 1, bar: 2 };\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .private_identifier));
    try expectDiagnosticLooksLike(&tree, "Private identifiers are not allowed outside class bodies.");
}

test "a private enum member name is kept" {
    var tree = try parseRecovering("enum E { #x, y }\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .private_identifier));
    try expectDiagnosticLooksLike(&tree, "An enum member cannot be named with a private identifier");
}

test "a private declared name is kept" {
    var tree = try parseRecovering("const #foo = 3;\nconst after = 1;\n");
    defer tree.deinit();
    // the recovered private binding plus the `after` binding
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .binding_identifier));
    try expectDiagnosticLooksLike(&tree, "Private identifiers are not allowed in variable declarations.");
}

test "a private parameter name is kept" {
    var tree = try parseRecovering("class A { setFoo(#foo: string) {} }\nconst after = 1;\n");
    defer tree.deinit();
    try expectDiagnosticLooksLike(&tree, "Private identifiers cannot be used as parameters.");
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .function));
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
}

// #10: a misplaced `...` or `?` in a labeled tuple element keeps the tuple, its
// element names and the following type aliases instead of failing the file.
test "a misplaced tuple rest marker keeps the tuple" {
    var tree = try parseRecovering("type T = [first: string, rest: ...string[]];\ntype After = number;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_tuple_type));
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_named_tuple_member));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_rest_type));
    try expectDiagnosticLooksLike(&tree, "declared as rest with a '...' before the name");
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_type_alias_declaration));
}

test "a misplaced tuple optional marker keeps the tuple" {
    var tree = try parseRecovering("type T = [element: string?];\ntype After = number;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_tuple_type));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_named_tuple_member));
    try expectDiagnosticLooksLike(&tree, "declared as optional with a question mark after the name");
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_type_alias_declaration));
}

test "legal named tuples stay silent" {
    var tree = try parseRecovering(
        \\type A = [length: number, size: number];
        \\type B = [number, string];
        \\type C = [...rest: string[]];
        \\type D = [first: string, second?: number];
        \\
    );
    defer tree.deinit();
    if (tree.hasErrors()) {
        for (tree.diagnostics.items) |diagnostic| std.debug.print("  {s}\n", .{diagnostic.message});
        return error.UnexpectedParseErrors;
    }
    // `C` is the rest member the check reads: its label carries no `?` before the
    // colon, so the check runs and declines. `D` is the other half, an optional
    // member with no rest prefix, and it reports nothing either.
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_rest_type));
    try testing.expectEqual(@as(usize, 5), countTag(&tree, .ts_named_tuple_member));
    try testing.expectEqual(@as(usize, 1), countOptionalNamedTupleMembers(&tree));
}

// #24: `namedTupleMembersErrors.ts`'s OptRest is both rest and optional, and tsc
// reports it over the whole member (TS5085) instead of keeping the tuple silent.
test "a rest optional tuple member is reported" {
    var tree = try parseRecovering(
        "type T = [first: string, ...rest?: string[]];\ntype After = number;\n",
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const diagnostic = tree.diagnostics.items[0];
    try testing.expectEqual(@as(u32, 25), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 43), diagnostic.span.end);
    try testing.expectEqualStrings(
        "A tuple member cannot be both optional and rest.",
        diagnostic.message,
    );
    // the member stays a rest over a named member, and the alias after it survives
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_rest_type));
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_named_tuple_member));
    try testing.expectEqual(@as(usize, 1), countOptionalNamedTupleMembers(&tree));
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_type_alias_declaration));
}

// #24: the `?` after the type is the misplaced-marker face (TS5086), not the
// optional-and-rest one, so the element keeps only the marker diagnostic.
test "a postfix tuple optional marker is not both" {
    var tree = try parseRecovering("type T = [...rest: string[]?];\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqualStrings(
        "A labeled tuple element is declared as optional with a question mark after the name" ++
            " and before the colon, rather than after the type.",
        tree.diagnostics.items[0].message,
    );
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_named_tuple_member));

    // 同一条 TS5086 落在 `declare export default` 的表达式里：表达式自己那条 checker
    // 语法规则不让 TS1120 / TS2714 让位——tsc 那边三条一起报，让位只由整份文件的
    // 解析/词法错误触发（同一事实一条路径：文件收尾那道闸门）
    const default_export_source = "declare export default foo<[a: string?]>();\n";
    var default_export = try parser.parse(testing.allocator, default_export_source, .{
        .lang = .ts,
    });
    defer default_export.deinit();
    try testing.expectEqual(@as(usize, 3), default_export.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1120), default_export.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 0), default_export.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 7), default_export.diagnostics.items[0].span.end);
    try testing.expectEqual(@as(u16, 2714), default_export.diagnostics.items[1].code);
    try testing.expectEqual(@as(u32, 23), default_export.diagnostics.items[1].span.start);
    try testing.expectEqual(@as(u32, 42), default_export.diagnostics.items[1].span.end);
    try expectDiagnosticLooksLike(&default_export, "declared as optional with a question mark");

    // 负例自证：同一处判定换一个事实——文件里多一条解析错误，那两条就让位，剩下的
    // 只有表达式那条。正负两半只差这条解析错误，所以让位的是文件闸门，不是诊断层。
    var gated = try parser.parse(
        testing.allocator,
        "declare export default 7;\nconst tail = ;\n",
        .{ .lang = .ts },
    );
    defer gated.deinit();
    try testing.expectEqual(@as(usize, 1), gated.diagnostics.items.len);
    try testing.expectEqualStrings(
        "Expected an expression, but found ';'",
        gated.diagnostics.items[0].message,
    );
    // 另一半：同一条语句单独出现时两条照报
    var alone = try parser.parse(testing.allocator, "declare export default 7;\n", .{
        .lang = .ts,
    });
    defer alone.deinit();
    try testing.expectEqual(@as(usize, 2), alone.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1120), alone.diagnostics.items[0].code);
    try testing.expectEqual(@as(u16, 2714), alone.diagnostics.items[1].code);
}

test "legal rest and optional tuple members stay silent" {
    var tree = try parseRecovering(
        \\type C = [...rest: string[]];
        \\type D = [first: string, ...second: string[]];
        \\type E = [first: string, second?: number];
        \\
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    // same two constructs, each reached and declined: two rest members over a
    // name without a marker, and one optional member with no rest prefix
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_rest_type));
    try testing.expectEqual(@as(usize, 5), countTag(&tree, .ts_named_tuple_member));
    try testing.expectEqual(@as(usize, 1), countOptionalNamedTupleMembers(&tree));
}

// #26: a reserved word as an interface name. tsc parses the declaration and reports
// the name from its checker (TS2427), so the interface has to reach the tree for the
// name to be reported at all — and the rest of the file stays parseable.
test "a reserved interface name keeps the interface" {
    var tree = try parseRecovering("interface void {}\ninterface After {}\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_interface_declaration));
    // 名字位置留给类型检查：解析器只报 yuku 自己的保留字规则，锚在名字上
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const diagnostic = tree.diagnostics.items[0];
    try testing.expectEqual(@as(u32, 10), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 14), diagnostic.span.end);
    try testing.expectEqualStrings(
        "'void' is a reserved word and cannot be used as a binding identifier",
        diagnostic.message,
    );
}

// `in` / `instanceof` 是运算符，tsc 不把 `interface in {}` 恢复成声明，这里同样不。
test "a reserved operator is not an interface name" {
    var tree = try parseRecovering("interface in {}\ninterface After {}\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    // `interface in {}` 是表达式语句（`in` 是运算符），只有后面的 `After` 是声明
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_interface_declaration));
}

// #11: named imports after `defer` keep their declaration in the tree so the file
// stays parseable.
test "named imports after defer keep the import" {
    var tree = try parseRecovering("import defer { foo } from \"./a\";\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .import_declaration));
    try expectDiagnosticLooksLike(&tree, "Named imports are not allowed in a deferred import.");
    try testing.expect(countTag(&tree, .binding_identifier) >= 1);
}

/// 整段 `defer <clause>` 的相位，也证明语句真的走了 defer 分支。
fn deferPhaseOf(tree: *const ast.Tree) ast.ImportPhase {
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const data = tree.data(@fromBackingInt(i));
        if (std.meta.activeTag(data) == .import_declaration) {
            return data.import_declaration.phase orelse unreachable;
        }
    }
    unreachable;
}

// tsc 圈整段 `defer <clause>`（TS18059 / TS18058），从 `defer` 起到 clause 末尾。
test "a deferred import reports the clause span" {
    const cases = [_]struct { source: []const u8, end: u32, code: u16 }{
        .{ .source = "import defer { foo } from \"m\";\n", .end = 20, .code = 18059 },
        .{ .source = "import defer foo from \"m\";\n", .end = 16, .code = 18058 },
        .{ .source = "import defer foo, { a } from \"m\";\n", .end = 23, .code = 18058 },
    };
    for (cases) |case| {
        var tree = try parseRecovering(case.source);
        defer tree.deinit();
        // 语句确实带着 defer 相位，诊断是同一条判定给的
        try testing.expectEqual(ast.ImportPhase.@"defer", deferPhaseOf(&tree));
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const diagnostic = tree.diagnostics.items[0];
        try testing.expectEqual(@as(u32, 7), diagnostic.span.start);
        try testing.expectEqual(case.end, diagnostic.span.end);
        try testing.expectEqual(case.code, diagnostic.code);
    }

    // 负例：同一分支里的 namespace 形态，因 clause 是 `*` 而沉默
    var silent = try parseRecovering("import defer * as ns from \"m\";\n");
    defer silent.deinit();
    try testing.expectEqual(ast.ImportPhase.@"defer", deferPhaseOf(&silent));
    try testing.expectEqual(@as(usize, 0), silent.diagnostics.items.len);
}

test "heritage clauses report only the clause rules tsc reports" {
    var tree = try parseRecovering(
        \\interface Foo {}
        \\class C extends Object {}
        \\class D implements Foo {}
        \\import defer * as ns from "./a";
        \\import { named } from "./b";
        \\
    );
    defer tree.deinit();
    if (tree.hasErrors()) {
        for (tree.diagnostics.items) |diagnostic| std.debug.print("  {s}\n", .{diagnostic.message});
        return error.UnexpectedParseErrors;
    }

    // 第二条 `implements` 子句：tsc 的 `checkGrammarClassDeclarationHeritageClauses` 按源码
    // 顺序看子句，重复的子句报 TS1175 就返回 —— 后面那条错位的 `extends` 因此不再报
    // （第三条用例里 1173 让位给先出现的 1175）。锚点是第二个 `implements` 关键字。
    const repeats = [_]struct { source: []const u8, start: u32, end: u32 }{
        .{ .source = "class Mid implements I implements J {}\n", .start = 23, .end = 33 },
        .{
            .source = "class Base {} class Longer {} interface Shape {}\n" ++
                "class Mid extends Base implements Shape implements Other {}\n",
            .start = 89,
            .end = 99,
        },
        .{
            .source = "class Base {}\nclass Mid implements Base implements Base extends Base {}\n",
            .start = 40,
            .end = 50,
        },
    };
    for (repeats) |case| {
        var reported = try parseRecovering(case.source);
        defer reported.deinit();
        try testing.expectEqual(@as(usize, 1), reported.diagnostics.items.len);
        const diagnostic = reported.diagnostics.items[0];
        try testing.expectEqual(case.start, diagnostic.span.start);
        try testing.expectEqual(case.end, diagnostic.span.end);
        try testing.expectEqual(@as(u16, 1175), diagnostic.code);
        try testing.expectEqualStrings("'implements' clause already seen.", diagnostic.message);
    }

    // 重复的子句前面还有一条 `implements` 列表的尾逗号时两条都报：1009 不占 class 级
    // 那条的位置，tsc 的顺序是尾逗号在前
    var comma = try parseRecovering("interface I {}\nclass Mid implements I, implements I {}\n");
    defer comma.deinit();
    try testing.expectEqual(@as(usize, 2), comma.diagnostics.items.len);
    try testing.expectEqual(@as(u32, 37), comma.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u16, 1009), comma.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 39), comma.diagnostics.items[1].span.start);
    try testing.expectEqual(@as(u32, 49), comma.diagnostics.items[1].span.end);
    try testing.expectEqual(@as(u16, 1175), comma.diagnostics.items[1].code);

    // 负例：同一段重复子句放进 `with` 的 body 后一条都不报（tsc 的 binder 在那里不跑）。
    // 上面三条是同一道闸门的正向一侧：同样的子句，只因容器换成 `with` 而沉默。
    var body = try parseRecovering("with ({}) { class Mid implements I implements J {} }\n");
    defer body.deinit();
    try testing.expectEqual(@as(usize, 0), body.diagnostics.items.len);
    // 类照样进树，body 与绑定都还在
    try testing.expectEqual(@as(usize, 1), countTag(&body, .class_body));
    try testing.expect(countTag(&body, .binding_identifier) >= 1);

    // 负例：单条 `implements` 是合法写法，零诊断
    var one = try parseRecovering("class Mid implements I {}\n");
    defer one.deinit();
    try testing.expectEqual(@as(usize, 0), one.diagnostics.items.len);

    // 单条子句的错位照旧报 TS1173：1175 加进来不改变「先成立的那条」
    var misplaced = try parseRecovering("class Mid implements I extends Base {}\n");
    defer misplaced.deinit();
    try testing.expectEqual(@as(usize, 1), misplaced.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1173), misplaced.diagnostics.items[0].code);
    try testing.expectEqualStrings(
        "'extends' clause must precede 'implements' clause.",
        misplaced.diagnostics.items[0].message,
    );
}

// tsc 把整条 postfix 链读进 heritage 表达式，再整段报一次 TS2499 / TS2500：下标
// 表达式里可以有逗号，链上还可以接 `.X`、调用与可选链。span 覆盖整段表达式。
test "a heritage postfix chain reports once over the whole expression" {
    const cases = [_]struct { source: []const u8, start: u32, end: u32, code: u16 }{
        .{ .source = "interface I extends ns.A[0].X {}\n", .start = 20, .end = 29, .code = 2499 },
        .{ .source = "class C implements ns.A[0].X {}\n", .start = 19, .end = 28, .code = 2500 },
        .{ .source = "interface I extends ns.A?.[0] {}\n", .start = 20, .end = 29, .code = 2499 },
        .{ .source = "interface I extends ns.A[0, 1] {}\n", .start = 20, .end = 30, .code = 2499 },
        .{ .source = "interface I extends ns.A[0][1] {}\n", .start = 20, .end = 30, .code = 2499 },
        .{ .source = "interface I extends ns.A[0] {}\n", .start = 20, .end = 27, .code = 2499 },
        .{ .source = "interface I extends A?.B {}\n", .start = 20, .end = 24, .code = 2499 },
    };
    for (cases) |case| {
        var tree = try parseRecovering(case.source);
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const diagnostic = tree.diagnostics.items[0];
        try testing.expectEqual(case.start, diagnostic.span.start);
        try testing.expectEqual(case.end, diagnostic.span.end);
        try testing.expectEqual(case.code, diagnostic.code);
        // 链读完，接口体还在树上
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_interface_body) +
            countTag(&tree, .class_body));
    }
}

// 下标的参数缺了 tsc 也把 `]` 读进整段 heritage 表达式：空下标是零宽的 TS1011，
// 逗号两侧缺参数是 TS1109，2499 / 2500 的 span 因此盖住 `]`，接口体照常解析。
test "an empty heritage index recovers as tsc reads it" {
    const Case = struct {
        source: []const u8,
        diags: []const [3]u32,
        heritage: [3]u32,
    };
    const cases = [_]Case{
        .{
            .source = "interface I extends ns.A[] {}\n",
            .diags = &.{.{ 25, 25, 1011 }},
            .heritage = .{ 20, 26, 2499 },
        },
        .{
            .source = "class C implements ns.A[] {}\n",
            .diags = &.{.{ 24, 24, 1011 }},
            .heritage = .{ 19, 25, 2500 },
        },
        .{
            .source = "interface I extends ns.A[1,] {}\n",
            .diags = &.{.{ 27, 28, 1109 }},
            .heritage = .{ 20, 28, 2499 },
        },
        .{
            .source = "interface I extends ns.A[,] {}\n",
            .diags = &.{ .{ 25, 26, 1109 }, .{ 26, 27, 1109 } },
            .heritage = .{ 20, 27, 2499 },
        },
        .{
            .source = "interface I extends ns.A[0 +] {}\n",
            .diags = &.{.{ 28, 29, 1109 }},
            .heritage = .{ 20, 29, 2499 },
        },
    };
    for (cases) |case| {
        var tree = try parseRecovering(case.source);
        defer tree.deinit();
        try testing.expectEqual(@as(usize, case.diags.len + 1), tree.diagnostics.items.len);
        for (case.diags, tree.diagnostics.items[0..case.diags.len]) |expect, diagnostic| {
            try testing.expectEqual(expect[0], diagnostic.span.start);
            try testing.expectEqual(expect[1], diagnostic.span.end);
            try testing.expectEqual(@as(u16, @intCast(expect[2])), diagnostic.code);
        }
        const heritage = tree.diagnostics.items[case.diags.len];
        try testing.expectEqual(case.heritage[0], heritage.span.start);
        try testing.expectEqual(case.heritage[1], heritage.span.end);
        try testing.expectEqual(@as(u16, @intCast(case.heritage[2])), heritage.code);
        // 段读完了，body 留在树上
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_interface_body) +
            countTag(&tree, .class_body));
    }

    // 负例：下标里有参数时同一条判定沉默，唯一那条仍是 2499
    var tree = try parseRecovering("interface I extends ns.A[0] { x: number }\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2499), tree.diagnostics.items[0].code);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_interface_body));
}

/// 第一个接口体的 span：缺 body 时是零宽，真读到了 `{` 才有宽度。
fn firstInterfaceBodySpan(tree: *const ast.Tree) ast.Span {
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const node: ast.NodeIndex = @fromBackingInt(i);
        if (std.meta.activeTag(tree.data(node)) == .ts_interface_body) return tree.span(node);
    }
    return .{ .start = 0, .end = 0 };
}

// `[` 后面是 `}` 时 tsc 把那个标记留给外层：只报一条 TS1109，2499 的 span 盖到
// `[` 为止，下一条声明照常解析。第三轮曾把下一行的声明当成下标参数吃掉。
test "a heritage index stopped at a closing brace keeps the next declaration" {
    var tree = try parseRecovering(
        \\interface I extends A[}
        \\interface Tail {}
        \\const keep = 1;
        \\
    );
    defer tree.deinit();
    // 只有 tsc 的两条：1109 与 2499。停在 `}` 上的那个标记已经被接口自己解释过，
    // 语句层不再为同一个位置补一条通用错误（tsc 的 parseErrorAtPosition 同样只留第一条）
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u32, 22), tree.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 23), tree.diagnostics.items[0].span.end);
    try testing.expectEqual(@as(u16, 1109), tree.diagnostics.items[0].code);
    const heritage = tree.diagnostics.items[1];
    try testing.expectEqual(@as(u32, 20), heritage.span.start);
    try testing.expectEqual(@as(u32, 22), heritage.span.end);
    try testing.expectEqual(@as(u16, 2499), heritage.code);
    // 接口自己留在树上（body 零宽），后面两条声明也在
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_interface_declaration));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .variable_declaration));
    const body = firstInterfaceBodySpan(&tree);
    try testing.expectEqual(body.start, body.end);
}

// 同一个 `}` 落进 block / namespace 时是容器的足符，接口不替它做主：容器照旧在那里
// 收尾，后面那个 `}` 仍由语句层报（tsc 在它上面报 TS1128）。消费只发生在文件顶层——
// 那里没有容器会收下这个标记。
test "a heritage index stopped at a container brace leaves the container alone" {
    const cases = [_]struct { source: []const u8, container_end: u32 }{
        .{ .source = "{ interface I extends A[} }\n", .container_end = 25 },
        .{ .source = "namespace N { interface I extends A[} }\n", .container_end = 37 },
    };
    for (cases) |case| {
        var tree = try parseRecovering(case.source);
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 3), tree.diagnostics.items.len);
        try testing.expectEqual(@as(u16, 1109), tree.diagnostics.items[0].code);
        try testing.expectEqual(@as(u16, 2499), tree.diagnostics.items[1].code);
        // 第三条落在容器后面那个 `}` 上：容器没有把它的足符让出去
        try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[2].code);
        try testing.expectEqual(case.container_end, tree.diagnostics.items[2].span.start - 1);
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_interface_declaration));
    }

    // 负例自证：body 读到了就没有「停在 `}` 上」这回事，文件顶层那个 `}` 照旧由语句层
    // 报——闸门判的是缺 body，不是「接口后面任何 `}`」。
    var tree = try parseRecovering(
        \\interface I extends A {}
        \\}
        \\
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 25), tree.diagnostics.items[0].span.start);
    const body = firstInterfaceBodySpan(&tree);
    try testing.expect(body.end > body.start);
}

test "a heritage index stopped at a closing brace keeps a class and a function after it" {
    var tree = try parseRecovering(
        \\interface I extends A[}
        \\class Tail {}
        \\function after() {}
        \\const keep = 1;
        \\
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_interface_declaration));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .class));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .function));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .variable_declaration));
}

// 负例自证：参数真的读到了的时候走的是另一条路——报的是缺 `]`（没有 1109），2499 的
// span 盖住参数；接口体照常读 `{`，不合成空 body。
test "a heritage index with an argument still expects its closing bracket" {
    var tree = try parseRecovering("interface I extends A[0}\ninterface Tail {}\n");
    defer tree.deinit();
    // 停下的 `}` 上也只留 `]` 的那条期望：语句层不再为同一个位置补通用错误
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u32, 23), tree.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 24), tree.diagnostics.items[0].span.end);
    try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);
    try expectDiagnosticLooksLike(&tree, "Expected ']' to close the index access");
    const heritage = tree.diagnostics.items[1];
    try testing.expectEqual(@as(u32, 20), heritage.span.start);
    try testing.expectEqual(@as(u32, 23), heritage.span.end);
    try testing.expectEqual(@as(u16, 2499), heritage.code);
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_interface_declaration));
}

test "an empty heritage index keeps the interface after its body goes missing" {
    var tree = try parseRecovering("interface I extends A[]}\ninterface Tail {}\nconst keep = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(u32, 22), tree.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 22), tree.diagnostics.items[0].span.end);
    try testing.expectEqual(@as(u16, 1011), tree.diagnostics.items[0].code);
    const heritage = tree.diagnostics.items[1];
    try testing.expectEqual(@as(u32, 20), heritage.span.start);
    try testing.expectEqual(@as(u32, 23), heritage.span.end);
    try testing.expectEqual(@as(u16, 2499), heritage.code);
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_interface_declaration));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .variable_declaration));
}

// 嵌套与 ambient：`}` 关掉容器后剩下的那个 `}` 落在语句层，后一条声明照常解析。
test "a heritage index stopped at a closing brace keeps the statement after the body" {
    var tree = try parseRecovering(
        \\function f() {
        \\  interface I extends A[}
        \\}
        \\const keep = 1;
        \\
    );
    defer tree.deinit();
    try testing.expectEqual(@as(u32, 39), tree.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u16, 1109), tree.diagnostics.items[0].code);
    const heritage = tree.diagnostics.items[1];
    try testing.expectEqual(@as(u32, 37), heritage.span.start);
    try testing.expectEqual(@as(u32, 39), heritage.span.end);
    try testing.expectEqual(@as(u32, 41), tree.diagnostics.items[2].span.start);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .function));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .variable_declaration));

    var ambient = try parseRecovering(
        \\declare namespace N {
        \\  interface I extends A[}
        \\}
        \\const keep = 1;
        \\
    );
    defer ambient.deinit();
    try testing.expectEqual(@as(u32, 46), ambient.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u16, 1109), ambient.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 44), ambient.diagnostics.items[1].span.start);
    try testing.expectEqual(@as(u16, 2499), ambient.diagnostics.items[1].code);
    try testing.expectEqual(@as(usize, 1), countTag(&ambient, .ts_module_declaration));
    try testing.expectEqual(@as(usize, 1), countTag(&ambient, .variable_declaration));
}

// `with` 的 body 里 tsc 的 binder 不跑：2499 / 2500 一条都不报，parser 自己的 1109
// 照报。同一形态移出 `with` 立刻回到 2499，负例因此确实走到了那条判定。
test "a heritage index in a with body reports only the parse error" {
    var tree = try parseRecovering("with ({}) { interface I extends A[0] {} }\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);

    var outside = try parseRecovering("interface I extends A[0] {}\n");
    defer outside.deinit();
    try testing.expectEqual(@as(usize, 1), outside.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2499), outside.diagnostics.items[0].code);

    var recovered = try parseRecovering("with ({}) { interface I extends A[0] {} }\nconst keep = 1;\n");
    defer recovered.deinit();
    try testing.expectEqual(@as(usize, 0), recovered.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), countTag(&recovered, .variable_declaration));
}

/// 第一个 class 体的 span：缺 body 时是零宽，真读到了 `{` 才有宽度。
fn firstClassBodySpan(tree: *const ast.Tree) ast.Span {
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const node: ast.NodeIndex = @fromBackingInt(i);
        if (std.meta.activeTag(tree.data(node)) == .class_body) return tree.span(node);
    }
    return .{ .start = 0, .end = 0 };
}

// implements 的下标停在 `}` 上时，类与接口走同一条恢复：只报 tsc 那两条（1109 与
// 2500），类留在树上、body 零宽，文件顶层那个 `}` 由语句层替它吃掉，后面的声明照常解析。
test "a class implements index stopped at a closing brace keeps the class" {
    var tree = try parseRecovering(
        \\class C implements A[}
        \\class Tail {}
        \\const keep = 1;
        \\
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u32, 21), tree.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 22), tree.diagnostics.items[0].span.end);
    try testing.expectEqual(@as(u16, 1109), tree.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 19), tree.diagnostics.items[1].span.start);
    try testing.expectEqual(@as(u32, 21), tree.diagnostics.items[1].span.end);
    try testing.expectEqual(@as(u16, 2500), tree.diagnostics.items[1].code);
    // 两个类都在树上，第一个的 body 是合成的零宽节点
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .class));
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .class_body));
    const body = firstClassBodySpan(&tree);
    try testing.expectEqual(body.start, body.end);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .variable_declaration));
}

// 同一个 `}` 落进 block / namespace 时是容器的足符，类不替它做主：容器照旧在那里
// 收尾，后面那个 `}` 仍由语句层报（tsc 在它上面报 TS1128）。
test "a class implements index stopped at a container brace leaves the container alone" {
    const cases = [_]struct { source: []const u8, container_end: u32 }{
        .{ .source = "{ class C implements A[} }\n", .container_end = 26 },
        .{ .source = "namespace N { class C implements A[} }\n", .container_end = 38 },
    };
    for (cases) |case| {
        var tree = try parseRecovering(case.source);
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 3), tree.diagnostics.items.len);
        try testing.expectEqual(@as(u16, 1109), tree.diagnostics.items[0].code);
        try testing.expectEqual(@as(u16, 2500), tree.diagnostics.items[1].code);
        // 第三条落在容器后面那个 `}` 上：容器没有把它的足符让出去
        try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[2].code);
        try testing.expectEqual(case.container_end, tree.diagnostics.items[2].span.start + 1);
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .class));
    }

    // 负例自证：body 读到了就没有「停在 `}` 上」这回事，文件顶层那个 `}` 照旧由语句层
    // 报——闸门判的是缺 body，不是「类后面任何 `}`」。
    var tree = try parseRecovering(
        \\class C implements A {}
        \\}
        \\
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 24), tree.diagnostics.items[0].span.start);
    const body = firstClassBodySpan(&tree);
    try testing.expect(body.end > body.start);
}

// `with` 的 body 里 2500 一条都不报，停下的 `}` 上只剩 parser 自己的 1109；类照样
// 进树。同一形态移出 `with` 立刻回到 2500，负例因此确实走到了那条判定。
test "a class implements index in a with body reports only the parse error" {
    var tree = try parseRecovering("with ({}) { class C implements A[} }\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1109), tree.diagnostics.items[0].code);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .class));

    var outside = try parseRecovering("class C implements A[}\n");
    defer outside.deinit();
    try testing.expectEqual(@as(usize, 2), outside.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2500), outside.diagnostics.items[1].code);
}

// `.js` 里 implements 子句照读（tsc 的 parser 不看文件类型），读不下去时下标停在 `}`
// 上报自己的错误。TS8005 之外那条是解析错误：类留在树上，后面的语句照常进树。
test "a class implements index in a js file keeps the class" {
    var tree = try parser.parse(testing.allocator, "class C implements A[}\nconst keep = 1;\n", .{
        .lang = .js,
    });
    defer tree.deinit();
    try expectDiagnosticLooksLike(&tree, "Expression expected.");
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .class));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .variable_declaration));

    // 装饰器后面读不成声明头时 tsc 报 TS1146（`Declaration expected.`），锚装饰器末尾
    // 那个零宽位置；那条语句照常读成 `if`。
    var if_statement = try parser.parse(testing.allocator, "@dec if (true) {}\n", .{ .lang = .js });
    defer if_statement.deinit();
    try testing.expectEqual(@as(usize, 1), if_statement.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1146), if_statement.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 4), if_statement.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 4), if_statement.diagnostics.items[0].span.end);
    try testing.expectEqualStrings("Declaration expected.", if_statement.diagnostics.items[0].message);
    try testing.expectEqual(@as(usize, 1), countTag(&if_statement, .if_statement));

    var declares = try parser.parse(testing.allocator, "@dec var x = 1;\n", .{ .lang = .js });
    defer declares.deinit();
    try testing.expectEqual(@as(usize, 0), declares.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), countTag(&declares, .variable_declaration));
    try testing.expectEqual(@as(usize, 1), countTag(&declares, .decorator));

    // 负例：class 头一条都不报
    var decorated_class = try parser.parse(testing.allocator, "@dec class C {}\n", .{ .lang = .js });
    defer decorated_class.deinit();
    try testing.expectEqual(@as(usize, 0), decorated_class.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), countTag(&decorated_class, .class));

    // 码口径按文件语言判，不读 `Tree.isTs`：`.js` 的 `declare` 会把树的语言临时改成 ts，
    // 同一个 `import.oops` 在这里是 code 0，同源文件换成 `.ts` 才带 17012（正负只差语言）
    var declared = try parser.parse(
        testing.allocator,
        "declare const k = import.oops;\n",
        .{ .lang = .js },
    );
    defer declared.deinit();
    try testing.expectEqual(@as(usize, 2), declared.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 8009), declared.diagnostics.items[0].code);
    try testing.expectEqual(@as(u16, 0), declared.diagnostics.items[1].code);
    try testing.expectEqual(@as(u32, 25), declared.diagnostics.items[1].span.start);
    try testing.expectEqual(@as(u32, 29), declared.diagnostics.items[1].span.end);
    try testing.expectEqualStrings(
        "'oops' is not a valid meta-property for keyword 'import'",
        declared.diagnostics.items[1].message,
    );

    var typed = try parser.parse(
        testing.allocator,
        "declare const k = import.oops;\n",
        .{ .lang = .ts },
    );
    defer typed.deinit();
    var meta_code: ?u16 = null;
    for (typed.diagnostics.items) |diagnostic| {
        if (std.mem.indexOf(u8, diagnostic.message, "is not a valid meta-property") != null) {
            meta_code = diagnostic.code;
        }
    }
    try testing.expectEqual(@as(?u16, 17012), meta_code);

    // 注释和空白不应把锚点推到 `if`。
    var ts_statement = try parser.parse(testing.allocator, "@dec  /* 间隔 */ if (true) {}\n", .{
        .lang = .ts,
    });
    defer ts_statement.deinit();
    try testing.expectEqual(@as(usize, 1), ts_statement.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1146), ts_statement.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 4), ts_statement.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 4), ts_statement.diagnostics.items[0].span.end);
    try testing.expectEqual(@as(usize, 1), countTag(&ts_statement, .if_statement));

    var ts_declaration = try parser.parse(testing.allocator, "@dec var x;\n", .{
        .lang = .ts,
    });
    defer ts_declaration.deinit();
    try testing.expectEqual(@as(usize, 0), ts_declaration.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), countTag(&ts_declaration, .variable_declaration));
    try testing.expectEqual(@as(usize, 1), countTag(&ts_declaration, .decorator));

    // `with` 的 body 里 tsc 的 binder 不跑，但 TS1146 是 parser 的规则：body 里照报
    var with_body = try parser.parse(
        testing.allocator,
        "with (obj) { @dec if (true) {} }\n",
        .{ .lang = .ts, .source_type = .script },
    );
    defer with_body.deinit();
    try testing.expectEqual(@as(usize, 1), with_body.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1146), with_body.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 17), with_body.diagnostics.items[0].span.start);

    // 两种语言都在 `@` 处恢复，整个函数仍进树。
    var after_error = try parser.parse(
        testing.allocator,
        "const tail = ;\n@tag function f() {}\n",
        .{ .lang = .js },
    );
    defer after_error.deinit();
    try testing.expectEqual(@as(usize, 1), after_error.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), countTag(&after_error, .function));
    try testing.expectEqual(@as(usize, 1), countTag(&after_error, .decorator));

    var after_error_ts = try parser.parse(
        testing.allocator,
        "const tail = ;\n@tag function f() {}\n",
        .{ .lang = .ts },
    );
    defer after_error_ts.deinit();
    try testing.expectEqual(@as(usize, 1), after_error_ts.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), countTag(&after_error_ts, .function));
}

test "decorated exports keep non-class declarations and following statements" {
    const source =
        \\@a export const x = 1;
        \\export @b function f() {}
        \\@c export interface I {}
        \\@d export { x };
        \\export @e class C {}
    ;
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    const body = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 5), body.len);
    for (body[0..3], [_]ast.NodeTag{ .variable_declaration, .function, .ts_interface_declaration }) |index, tag| {
        const exported = tree.data(index).export_single_declaration;
        try testing.expectEqual(tag, std.meta.activeTag(tree.data(exported.declaration)));
        try testing.expectEqual(@as(u32, 1), exported.decorators.len);
        try testing.expectEqual(ast.NodeTag.decorator, std.meta.activeTag(tree.data(tree.extra(exported.decorators)[0])));
    }
    try testing.expectEqual(@as(u32, 1), tree.data(body[3]).export_named_declaration.specifiers.len);
    const exported_class = tree.data(body[4]).export_single_declaration;
    try testing.expectEqual(@as(u32, 0), exported_class.decorators.len);
    try testing.expectEqual(@as(u32, 1), tree.data(exported_class.declaration).class.decorators.len);
    try testing.expectEqual(@as(usize, 5), countTag(&tree, .decorator));

    var recovered = try parser.parse(testing.allocator, "export @d if (true) {}\nconst keep = 1;", .{ .lang = .ts });
    defer recovered.deinit();
    const diagnostics = recovered.diagnostics.items;
    try testing.expectEqual(@as(usize, 1), diagnostics.len);
    try testing.expectEqual(@as(u16, 1146), diagnostics[0].code);
    try testing.expectEqual(ast.Span{ .start = 9, .end = 9 }, diagnostics[0].span);
    try testing.expectEqualStrings("Declaration expected.", diagnostics[0].message);
    try testing.expectEqual(@as(usize, 1), countTag(&recovered, .if_statement));
    try testing.expectEqual(@as(usize, 1), countTag(&recovered, .variable_declaration));
}

// 负例：下标正常收在 `]` 上时接口体照常读 `{`，空 body 的合成不触发。
test "a heritage index that closes normally keeps a real body" {
    var tree = try parseRecovering("interface I extends A[0] { x: number }\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2499), tree.diagnostics.items[0].code);
    const body = firstInterfaceBodySpan(&tree);
    try testing.expect(body.start < body.end);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_interface_body));
}
// #11: a heritage expression, an object rest property name and a statement-level
// destructuring assignment keep their declarations and the statements after them.
test "a heritage call or optional chain keeps the declaration" {
    var tree = try parseRecovering(
        \\interface A extends color() {}
        \\class C implements ns?.B {}
        \\interface D extends (typeof C) {}
        \\interface After {}
        \\
    );
    defer tree.deinit();
    try testing.expect(countTag(&tree, .ts_interface_declaration) >= 3);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .class));
    try testing.expect(countTag(&tree, .member_expression) >= 1); // `ns?.B` kept
    try expectDiagnosticLooksLike(&tree, "An interface can only extend an identifier/qualified-name");
}

test "an object rest property name keeps the object" {
    var tree = try parseRecovering("const { ...a: b } = {};\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .object_pattern));
    try expectDiagnosticLooksLike(&tree, "A rest element cannot have a property name.");
    try testing.expect(countTag(&tree, .binding_identifier) >= 1);
}

test "a statement-level destructuring assignment keeps the statements after it" {
    var tree = try parseRecovering("let a: number, b: number;\n{ a, b } = fn();\nconst after = 1;\n");
    defer tree.deinit();
    try expectDiagnosticLooksLike(&tree, "This '=' follows a block of statements");
    try testing.expect(countTag(&tree, .variable_declaration) >= 2);

    // 缺分号的默认导出照样进树：`export default declare class C {}` 是默认导出的表达式
    // 加后半条语句，模块 block 的 TS1319 要在这条语句上报。丢节点会让 recovery 停在
    // 那条未收尾的语句上，容器的 `}` 再报一次（改前这里是两条 code 0、没有 TS1319）
    var default_export = try parser.parse(
        testing.allocator,
        "namespace Outer { export default declare class C {} }\n",
        .{ .lang = .ts },
    );
    defer default_export.deinit();
    try testing.expectEqual(@as(usize, 2), default_export.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1319), default_export.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 18), default_export.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 40), default_export.diagnostics.items[0].span.end);
    try testing.expectEqualStrings(
        "A default export can only be used in an ECMAScript-style module.",
        default_export.diagnostics.items[0].message,
    );
    try testing.expectEqual(@as(u32, 41), default_export.diagnostics.items[1].span.start);
    try testing.expectEqualStrings(
        "Expected ';' after the statement, but found 'class'",
        default_export.diagnostics.items[1].message,
    );
    try testing.expectEqual(@as(usize, 1), countTag(&default_export, .export_default_declaration));

    // 负例：分号在的时候缺分号的回退不触发，只剩位置规则那一条
    var terminated = try parser.parse(
        testing.allocator,
        "namespace Outer { export default declare; }\n",
        .{ .lang = .ts },
    );
    defer terminated.deinit();
    try testing.expectEqual(@as(usize, 1), terminated.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1319), terminated.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 41), terminated.diagnostics.items[0].span.end);

    // 表达式缺失的默认导出（`namespace M { export default }`）：tsc 只报表达式那条，
    // 语句本身仍进树，块级的 TS1319 照报（表达式形态不让位给解析错误），容器的 `}`
    // 归容器。这条语句到此为止：`export` 到 `default`，不多报「缺 `}` 收尾」
    var missing_expression = try parser.parse(
        testing.allocator,
        "namespace M { export default }\n",
        .{ .lang = .ts },
    );
    defer missing_expression.deinit();
    try testing.expectEqual(@as(usize, 2), missing_expression.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1319), missing_expression.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 14), missing_expression.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 28), missing_expression.diagnostics.items[0].span.end);
    try testing.expectEqual(@as(u32, 29), missing_expression.diagnostics.items[1].span.start);
    try testing.expectEqual(@as(u32, 30), missing_expression.diagnostics.items[1].span.end);
    try testing.expectEqual(
        @as(usize, 1),
        countTag(&missing_expression, .export_default_declaration),
    );

    // 负例自证：分号在的时候语句把它并进 span（TS1319 覆盖到分号），走的仍是同一条
    // 表达式形态；两半只差分号
    var missing_with_semicolon = try parser.parse(
        testing.allocator,
        "namespace M { export default ; }\n",
        .{ .lang = .ts },
    );
    defer missing_with_semicolon.deinit();
    try testing.expectEqual(@as(usize, 2), missing_with_semicolon.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1319), missing_with_semicolon.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 14), missing_with_semicolon.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 30), missing_with_semicolon.diagnostics.items[0].span.end);

    // 缺分号收尾的嵌套默认导出：位置规则是 checker grammar，报出来之后由文件收尾的
    // 闸门让位（本地不再按语句记一份「刚才缺分号」）。负例补上分号，同一条规则就留下
    var unterminated_export = try parser.parse(
        testing.allocator,
        "function f() { export default 1 const y = 2 }\n",
        .{ .lang = .ts },
    );
    defer unterminated_export.deinit();
    try testing.expectEqual(@as(usize, 1), unterminated_export.diagnostics.items.len);
    try testing.expectEqualStrings(
        "Expected ';' after the statement, but found 'const'",
        unterminated_export.diagnostics.items[0].message,
    );

    var terminated_export = try parser.parse(
        testing.allocator,
        "function f() { export default 1; }\n",
        .{ .lang = .ts },
    );
    defer terminated_export.deinit();
    try testing.expectEqual(@as(usize, 1), terminated_export.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1258), terminated_export.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 15), terminated_export.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 21), terminated_export.diagnostics.items[0].span.end);
}

test "legal heritage and destructuring stay silent" {
    var tree = try parseRecovering(
        \\namespace ns { export class B {} }
        \\interface I extends ns.B {}
        \\class C extends ns.B implements I {}
        \\const { a, ...rest } = { a: 1 };
        \\({ a } = { a: 1 });
        \\
    );
    defer tree.deinit();
    if (tree.hasErrors()) {
        for (tree.diagnostics.items) |diagnostic| std.debug.print("  {s}\n", .{diagnostic.message});
        return error.UnexpectedParseErrors;
    }
}

// #19: an implementation that is not allowed inside an ambient body is still that
// function's body, so it is consumed rather than left to close the ambient block.
test "an ambient function implementation keeps its braces" {
    const shapes = [_]struct { source: []const u8, at: u32 }{
        .{
            .source = "declare module \"x\" {\n  function f(): void {}\n}\nconst after: number = 1;\n",
            .at = 42,
        },
        .{
            .source = "declare namespace N { function f(): void {} }\nconst after: number = 1;\n",
            .at = 41,
        },
        .{
            .source = "export {};\ndeclare global { function f(): void {} }\nconst after: number = 1;\n",
            .at = 47,
        },
    };
    for (shapes) |shape| {
        var tree = try parseRecovering(shape.source);
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const diagnostic = tree.diagnostics.items[0];
        try testing.expectEqual(shape.at, diagnostic.span.start);
        try testing.expectEqual(shape.at + 1, diagnostic.span.end);
        try testing.expectEqual(@as(u16, 1183), diagnostic.code);
        try testing.expectEqualStrings(
            "An implementation cannot be declared in ambient contexts.",
            diagnostic.message,
        );
        // the body closes itself, so the ambient block and the statement after it
        // stay whole instead of the block's `}` being taken for the body's
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .function_body));
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_module_block));
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .variable_declaration));
    }
}

// 顶层的 `declare function` 自己就开了 ambient，不用包在 block 里：TS1183 锚在 `{`。
test "a top-level declare function reports TS1183" {
    var tree = try parseRecovering("declare function f(): void {}\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const diagnostic = tree.diagnostics.items[0];
    try testing.expectEqual(@as(u32, 27), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 28), diagnostic.span.end);
    try testing.expectEqual(@as(u16, 1183), diagnostic.code);
    try testing.expectEqualStrings(
        "An implementation cannot be declared in ambient contexts.",
        diagnostic.message,
    );
}

// #19: two ambient implementations both stay declarations, the input maat's
// duplicate-implementation rule needs (two TS2393 on tsc's side).
test "two ambient implementations both stay in the tree" {
    var tree = try parseRecovering(
        "declare module \"x\" {\n  function f(): void {}\n  function f(): void {}\n}\n",
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u32, 42), tree.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 66), tree.diagnostics.items[1].span.start);
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .function));
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .function_body));
}

test "an ambient body without an implementation stays silent" {
    var tree = try parseRecovering(
        \\declare module "x" {
        \\  const q: number;
        \\  function f(): void;
        \\}
        \\export {};
        \\declare global { const g: number; }
        \\
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    // both bodies are ambient, and the bodiless declaration inside one reached the
    // check with no `{` to report and no implementation to consume
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_module_block));
    try testing.expectEqual(@as(usize, 1), countDeclareFunctions(&tree));
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .variable_declaration));
}

test "an implementation outside ambient contexts stays silent" {
    var tree = try parseRecovering("function f(): void {}\nfunction g(): void {}\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .function_body));

    // 参数模式自己报过那条时，缺 `)` 的期望在同一位置让位：tsc 的
    // `parseErrorAtPosition` 不接受起点相同的第二条解析错误（`m(;)` 在 tsc 侧只有
    // 参数那条 TS1138）。这里换成 ambient 类是因为两条诊断原本都在 `;` 上。
    var member = try parseRecovering("{ declare class C { method(;) {} } }\n");
    defer member.deinit();
    try testing.expectEqual(@as(usize, 1), member.diagnostics.items.len);
    try testing.expectEqual(@as(u32, 27), member.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 28), member.diagnostics.items[0].span.end);
    try testing.expectEqualStrings(
        "Expected an identifier or a destructuring pattern, but found ';'",
        member.diagnostics.items[0].message,
    );

    // 负例：同一个 `;` 上没有上一条诊断时，缺 `)` 的期望照报 —— 上面那条是同一个
    // 判定按位置让位，不是把这条错误整条删掉（tsc 侧同样只留一条：TS1005）。
    var no_comma = try parseRecovering("class C { method(a;) {} }\n");
    defer no_comma.deinit();
    try testing.expectEqual(@as(usize, 1), no_comma.diagnostics.items.len);
    try testing.expectEqual(@as(u32, 18), no_comma.diagnostics.items[0].span.start);
    try testing.expectEqualStrings(
        "Expected ')' to close the parameter list, but found ';'",
        no_comma.diagnostics.items[0].message,
    );

    // 负例：参数列表正常时同一条路径零诊断
    var legal = try parseRecovering("class C { method(a, b) {} }\n");
    defer legal.deinit();
    try testing.expectEqual(@as(usize, 0), legal.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), countTag(&legal, .function_body));
}

// #22: a tagged template whose placeholder fails leaves the expression at the `<`,
// not at a binary operator read from the token before it. The pre-#335 loop kept
// the stale `<` and aborted in `BinaryOperator.fromToken`.
test "a failed tagged template after type arguments ends the expression" {
    var tree = try parseRecoveringTsx("coc<>`${}`onst o = ");
    defer tree.deinit();
    // 空类型实参那条是 checker 的 grammar 规则：这份文件有解析错误时让位（实测
    // `class C<> {}` + 坏语句同样只剩坏语句那条）
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u32, 8), tree.diagnostics.items[0].span.start);
    try testing.expectEqualStrings("Expected an expression, but found '}'", tree.diagnostics.items[0].message);
    // the type arguments were read and the template failed, so no tagged template
    // survives; the file still parses to a program
    try testing.expectEqual(@as(usize, 0), countTag(&tree, .tagged_template_expression));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .program));
}

test "a tagged template with type arguments stays silent" {
    var tree = try parseRecoveringTsx("const s = f<number>`${x}`;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    // the same type-argument-then-template path, this time parsed through: one
    // tagged template carrying its type arguments
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .tagged_template_expression));
    var with_type_arguments: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const data = tree.data(@fromBackingInt(i));
        if (std.meta.activeTag(data) == .tagged_template_expression and
            data.tagged_template_expression.type_arguments != .null) with_type_arguments += 1;
    }
    try testing.expectEqual(@as(usize, 1), with_type_arguments);
}

fn findDiagnostic(tree: *const ast.Tree, message: []const u8) ?ast.Diagnostic {
    for (tree.diagnostics.items) |diagnostic| {
        if (std.mem.eql(u8, diagnostic.message, message)) return diagnostic;
    }
    return null;
}

// 第十轮 P1-2：`{ ...a: b }` 在 tsc 的两条对象产生式上是两条规则 ——
// `parseObjectLiteralExpression` 在 `:` 上报解析错误（`,` 期望），
// `parseObjectBindingPattern` 在名字上报 checker 的 grammar 规则（TS2566）。
test "an object rest property name in an expression is a parse error at the colon" {
    var tree = try parseRecovering("const c = {...namevalue: v};\n");
    defer tree.deinit();
    const diagnostic = findDiagnostic(&tree, "A rest element cannot have a property name.").?;
    try testing.expectEqual(@as(u32, 23), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 24), diagnostic.span.end);
    try testing.expect(diagnostic.parse_error);
    try testing.expect(!diagnostic.checker_grammar);
    // 对象本身留在树里
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .object_expression));
}

test "an object rest property name in a binding pattern is a grammar error at the name" {
    var tree = try parseRecovering("let {...namevalue: v} = {};\n");
    defer tree.deinit();
    const diagnostic = findDiagnostic(&tree, "A rest element cannot have a property name.").?;
    try testing.expectEqual(@as(u32, 19), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 20), diagnostic.span.end);
    try testing.expect(diagnostic.checker_grammar);
    try testing.expect(!diagnostic.parse_error);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .object_pattern));
}

// 负例自证：绑定图案那条走的是 checker 的 grammar 路径，文件里出现真解析错时整条让位；
// 对照的表达式位那条是解析错误，不会让位。两条都走到 `checker_grammar` 闸门才有的行为。
test "only the expression form of an object rest property name survives a parse error" {
    var binding = try parseRecovering("let {...a: b} = {};\nconst tail = ;\n");
    defer binding.deinit();
    try testing.expect(findDiagnostic(&binding, "A rest element cannot have a property name.") == null);
    try testing.expect(findDiagnostic(&binding, "Expected an expression, but found ';'") != null);

    var expression = try parseRecovering("const c = {...a: b};\nconst tail = ;\n");
    defer expression.deinit();
    const kept = findDiagnostic(&expression, "A rest element cannot have a property name.").?;
    try testing.expectEqual(@as(u32, 15), kept.span.start);
    try testing.expect(kept.parse_error);
    try testing.expect(findDiagnostic(&expression, "Expected an expression, but found ';'") != null);
}

// 嵌套在绑定图案里（数组元素、属性值）的对象同样只按表达式读一遍，判档要等转换；
// 绑定图案那侧既不能报解析错，也不能把别的 grammar 规则一起压掉。
test "an object rest property name nested in a binding pattern stays a grammar error" {
    var tree = try parseRecovering(
        \\let x: any;
        \\let [{...a: b}] = x;
        \\let {p: {...c: d} = {}} = x;
        \\class C extends Object, Object {}
        \\
    );
    defer tree.deinit();
    for (tree.diagnostics.items) |diagnostic| {
        if (!std.mem.eql(u8, diagnostic.message, "A rest element cannot have a property name.")) continue;
        try testing.expect(diagnostic.checker_grammar);
        try testing.expect(!diagnostic.parse_error);
    }
    try testing.expectEqual(@as(usize, 3), countTag(&tree, .variable_declaration));
    // 两条 grammar 规则都留在原地：1174 没被误判出来的解析错误压掉
    try testing.expect(findDiagnostic(&tree, "Classes can only extend a single class.") != null);
}

// 括号 cover 在 JS 里先是表达式，`=>` 之后才按绑定图案转换：判档跟着最后那次转换。
test "a js arrow parameter cover keeps the binding rule" {
    var tree = try parser.parse(testing.allocator, "const f = ({...a: b}) => 0;\n", .{ .lang = .js });
    defer tree.deinit();
    const diagnostic = findDiagnostic(&tree, "A rest element cannot have a property name.").?;
    try testing.expectEqual(@as(u32, 18), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 19), diagnostic.span.end);
    try testing.expect(diagnostic.checker_grammar);
    try testing.expect(!diagnostic.parse_error);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .arrow_function_expression));
}

test "an object rest property name in an assignment target is a parse error at the colon" {
    var tree = try parseRecovering("let z: any;\n({...namevalue: v} = z);\n");
    defer tree.deinit();
    const diagnostic = findDiagnostic(&tree, "A rest element cannot have a property name.").?;
    try testing.expectEqual(@as(u32, 26), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 27), diagnostic.span.end);
    try testing.expect(diagnostic.parse_error);
    try testing.expect(!diagnostic.checker_grammar);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .object_pattern));
}

// 复评红线检查里那两条 TS1492：码要带上，`using {y}` 要按绑定列表读成声明。
test "a using declaration with a binding pattern reports TS1492" {
    var single = try parseRecovering("using {y} = {} as any;\n");
    defer single.deinit();
    const diagnostic = findDiagnostic(&single, "'using' declarations may not have binding patterns.").?;
    try testing.expectEqual(@as(u16, 1492), diagnostic.code);
    try testing.expectEqual(@as(u32, 6), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 9), diagnostic.span.end);
    try testing.expectEqual(@as(usize, 1), countTag(&single, .variable_declaration));

    var second = try parseRecovering("using x = {} as any, {y} = {} as any;\n");
    defer second.deinit();
    const later = findDiagnostic(&second, "'using' declarations may not have binding patterns.").?;
    try testing.expectEqual(@as(u16, 1492), later.code);
    try testing.expectEqual(@as(u32, 21), later.span.start);
    try testing.expectEqual(@as(u32, 24), later.span.end);
}

test "a using declaration whose next token is a binding list stays silent" {
    var tree = try parseRecovering(
        \\using x = {} as any;
        \\await using y = {} as any;
        \\
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .variable_declaration));
}

// 第十一轮 P1-1：`using` 起始位上的 `[` 不是绑定列表的开头 —— `using[0]` 在 tsc
// 是元素访问（CLI / sync 都无诊断），按声明读会把 `0` 当绑定元素报解析错。
// 判据与 `let` 共用，只有 `[` 这一项按声明种类分。
test "a subscript after using is an element access, not a binding list" {
    var tree = try parseRecovering("const using = [4]; using[0];\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    // 负例自证：第二条真按表达式读成了成员访问，不是被丢掉；`using` 仍是引用
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .variable_declaration));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .expression_statement));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .member_expression));

    var awaited = try parseRecovering("const using = [4];\nawait using[0];\n");
    defer awaited.deinit();
    try testing.expectEqual(@as(usize, 0), awaited.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), countTag(&awaited, .expression_statement));
    try testing.expectEqual(@as(usize, 1), countTag(&awaited, .member_expression));
}

// 闸门证据：错读成声明会在 `0` 上报解析错，把后面语句的 1174 一起压掉（基线即如此）。
test "a using subscript leaves the file out of the parse error gate" {
    var tree = try parseRecovering(
        \\const using = [4];
        \\using[0];
        \\class C extends Object, Object {}
        \\
    );
    defer tree.deinit();
    const diagnostic = findDiagnostic(&tree, "Classes can only extend a single class.").?;
    try testing.expectEqual(@as(u32, 53), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 59), diagnostic.span.end);
}

test "only let takes a bracket as the start of a binding list" {
    // `{` 两侧都算：`using {y}` 仍是带图案的声明，TS1492 照报
    var object = try parseRecovering("using {y} = {} as any;\n");
    defer object.deinit();
    try testing.expect(findDiagnostic(&object, "'using' declarations may not have binding patterns.") != null);

    // `[` 只有 `let` 算：`using [y] = x` 是元素访问赋值，没有任何诊断
    var using_bracket = try parseRecovering("using [y] = {} as any;\n");
    defer using_bracket.deinit();
    try testing.expectEqual(@as(usize, 0), using_bracket.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 0), countTag(&using_bracket, .variable_declaration));

    var let_bracket = try parseRecovering("let [y] = [] as any;\n");
    defer let_bracket.deinit();
    try testing.expectEqual(@as(usize, 0), let_bracket.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), countTag(&let_bracket, .variable_declaration));
    try testing.expectEqual(@as(usize, 1), countTag(&let_bracket, .array_pattern));
}

// 第十一轮 P1-2（漏收回）：`:` 右侧的名字可以是嵌套图案，内层那条规则要跟着收回。
// 漏一条就把文件推进解析错误闸门，把两条 2566 和后面的 1174 全压掉。
test "a nested object as the rest property name keeps every binding rule" {
    var tree = try parseRecovering(
        \\let x: any;
        \\let {...a: {...c: d}} = x;
        \\class C extends Object, Object {}
        \\
    );
    defer tree.deinit();
    var starts: [2]u32 = undefined;
    var named: usize = 0;
    for (tree.diagnostics.items) |diagnostic| {
        if (!std.mem.eql(u8, diagnostic.message, "A rest element cannot have a property name.")) continue;
        try testing.expect(diagnostic.checker_grammar);
        try testing.expect(!diagnostic.parse_error);
        try testing.expect(named < starts.len);
        starts[named] = diagnostic.span.start;
        named += 1;
    }
    try testing.expectEqual(@as(usize, 2), named);
    // 名字分别是 `d` 与整个内层图案：内层那条在解析期先发射
    try testing.expectEqual(@as(u32, 30), starts[0]);
    try testing.expectEqual(@as(u32, 23), starts[1]);
    try testing.expect(findDiagnostic(&tree, "Classes can only extend a single class.") != null);
}

// 第十一轮 P1-2（误收回）：名字位置不是绑定名时这个对象不是绑定图案。tsc 在同一位
// 置报解析错（`0` 是 1003、`b.c` 停在 `.`），规则整批让位。
test "a rest property whose name is not a binding name stays a parse error" {
    var literal = try parseRecovering(
        \\let x: any;
        \\let {...a: 0} = x;
        \\class C extends Object, Object {}
        \\
    );
    defer literal.deinit();
    // 负例自证：名字真按绑定名转换过（图案元素那条规则报在 `0` 上）
    const invalid = findDiagnostic(&literal, "Binding patterns can only contain identifiers and nested patterns").?;
    try testing.expectEqual(@as(u32, 23), invalid.span.start);
    try testing.expect(invalid.parse_error);
    // 它让整个文件进了闸门：2566 与 1174 都让位
    try testing.expect(findDiagnostic(&literal, "A rest element cannot have a property name.") == null);
    try testing.expect(findDiagnostic(&literal, "Classes can only extend a single class.") == null);

    var member = try parseRecovering(
        \\let x: any;
        \\let {...a: b.c} = x;
        \\class C extends Object, Object {}
        \\
    );
    defer member.deinit();
    try testing.expect(findDiagnostic(&member, "Member expressions are not allowed in binding patterns") != null);
    try testing.expect(findDiagnostic(&member, "A rest element cannot have a property name.") == null);
    try testing.expect(findDiagnostic(&member, "Classes can only extend a single class.") == null);
}

// 第十一轮 P2-3：`{ ...a: b }` 的记录是解析期脚手架 —— 不进公开 `Tree`，随
// checkpoint/rewind 回退，解析结束时在诊断表压缩之前清空。
test "the rest property records stay off the public tree" {
    try testing.expect(!@hasField(ast.Tree, "rest_property_names"));
    try testing.expect(!@hasDecl(ast, "RestPropertyName"));

    // 每次 cover 回退只留一条诊断：重复计数的残留会让同一对象报两次
    const source = comptime blk: {
        const line = "const f = ({...a: b});\n";
        var repeated: [line.len * 64]u8 = undefined;
        for (0..64) |i| @memcpy(repeated[i * line.len ..][0..line.len], line);
        break :blk repeated;
    };
    var tree = try parser.parse(testing.allocator, &source, .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 64), tree.diagnostics.items.len);
    for (tree.diagnostics.items, 0..) |diagnostic, i| {
        try testing.expect(diagnostic.parse_error);
        // 每行 `const f = ({...a: b});\n`：表达式位的解析错误报在 `:` 上
        try testing.expectEqual(@as(u32, 16), diagnostic.span.start - @as(u32, @intCast(i)) * 23);
        try testing.expectEqual(@as(u32, 17), diagnostic.span.end - @as(u32, @intCast(i)) * 23);
    }
}

// 第十二轮 P1-4：`await using[0] = 1`。AssignmentExpression 只允许
// LeftHandSideExpression 站在赋值符左边，`await using[0]` 不是，tsc 的 parser 于是
// 不吃这个赋值符、在赋值符上报 parse 级的 1005，文件进解析错误闸门。写位原先按
// 「不是声明」降成 binder 那条，就放出了同文件本应让位的 1174。
test "a write on a non-left-hand-side operand opens the parse error gate" {
    var tree = try parseRecovering(
        \\let using = [0];
        \\await using[0] = 1;
        \\class C extends Object, Object {}
        \\
    );
    defer tree.deinit();
    const write = findDiagnostic(
        &tree,
        "The left-hand side of an assignment expression must be a variable or a property access.",
    ).?;
    try testing.expectEqual(ast.Span{ .start = 17, .end = 31 }, write.span);
    try testing.expect(write.parse_error);
    try testing.expect(!write.checker_grammar);
    // 负例自证：这一条真进了闸门 —— 同文件的 1174 让位
    try testing.expect(findDiagnostic(&tree, "Classes can only extend a single class.") == null);
    // 写位读成元素访问，不是被丢掉的声明
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .variable_declaration));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .expression_statement));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .member_expression));

    // `.js` 同一条规则：`await` 与 `using` 在那里都是普通名字，写位同样是解析错
    var js = try parser.parse(
        testing.allocator,
        "let using = [0]; await using[0] = 1;\nclass C extends Object, Object {}\n",
        .{ .lang = .js },
    );
    defer js.deinit();
    const js_write = findDiagnostic(
        &js,
        "The left-hand side of an assignment expression must be a variable or a property access.",
    ).?;
    try testing.expect(js_write.parse_error);
    try testing.expect(findDiagnostic(&js, "Classes can only extend a single class.") == null);
}

// `with` 的 body 里 tsc 的 binder 不跑，写位那条的 binder 版在那里不报；parse 级那条
// 照报（body 里仍有 1005），所以这条判档不跟 `skipsWriteReport` 走。
test "a non-left-hand-side write inside a with body keeps its parse error" {
    var tree = try parseRecovering(
        \\let o: any;
        \\let x = 1;
        \\with (o) { x + 1 = 2; }
        \\class C extends Object, Object {}
        \\
    );
    defer tree.deinit();
    const write = findDiagnostic(
        &tree,
        "The left-hand side of an assignment expression must be a variable or a property access.",
    ).?;
    try testing.expectEqual(ast.Span{ .start = 34, .end = 39 }, write.span);
    try testing.expect(write.parse_error);
    try testing.expect(findDiagnostic(&tree, "Classes can only extend a single class.") == null);
}

// 左值本来就是 LeftHandSideExpression 时 tsc 照吃赋值符：写位那条归 binder 的
// 2364，与解析错不一同让位，同文件的 1174 保留。
test "a left-hand-side write target keeps the binder rule" {
    var literal = try parseRecovering(
        \\1 = 2;
        \\class C extends Object, Object {}
        \\
    );
    defer literal.deinit();
    const number = findDiagnostic(
        &literal,
        "The left-hand side of an assignment expression must be a variable or a property access.",
    ).?;
    try testing.expect(!number.parse_error);
    try testing.expect(findDiagnostic(&literal, "Classes can only extend a single class.") != null);

    var call = try parseRecovering(
        \\function f() { return 1; }
        \\f() = 1;
        \\class C extends Object, Object {}
        \\
    );
    defer call.deinit();
    const invoked = findDiagnostic(
        &call,
        "The left-hand side of an assignment expression must be a variable or a property access.",
    ).?;
    try testing.expectEqual(ast.Span{ .start = 27, .end = 30 }, invoked.span);
    try testing.expect(!invoked.parse_error);
    try testing.expect(findDiagnostic(&call, "Classes can only extend a single class.") != null);
}

// 图案元素与 for 头走同一个入口，但不是赋值符的左操作数：tsc 这两处分别是 binder 的
// 2364 与 for 头那条，都不让位；括号让 `await x` 重新成为 LeftHandSideExpression。
test "a pattern element and a for head keep the binder rule" {
    var element = try parseRecovering(
        \\let x: any;
        \\[x + 1] = x;
        \\class C extends Object, Object {}
        \\
    );
    defer element.deinit();
    const pattern = findDiagnostic(
        &element,
        "The left-hand side of an assignment expression must be a variable or a property access.",
    ).?;
    try testing.expectEqual(ast.Span{ .start = 13, .end = 18 }, pattern.span);
    try testing.expect(!pattern.parse_error);
    try testing.expect(findDiagnostic(&element, "Classes can only extend a single class.") != null);

    var head = try parseRecovering(
        \\let x: any;
        \\for (x + 1 of []) {}
        \\class C extends Object, Object {}
        \\
    );
    defer head.deinit();
    const loop = findDiagnostic(
        &head,
        "The left-hand side of an assignment expression must be a variable or a property access.",
    ).?;
    try testing.expectEqual(ast.Span{ .start = 17, .end = 22 }, loop.span);
    try testing.expect(!loop.parse_error);
    try testing.expect(findDiagnostic(&head, "Classes can only extend a single class.") != null);

    var paren = try parseRecovering(
        \\async function g() {
        \\    let x = 1;
        \\    (await x) = 2;
        \\}
        \\class C extends Object, Object {}
        \\
    );
    defer paren.deinit();
    const wrapper = findDiagnostic(
        &paren,
        "A parenthesized assignment target must be a variable or a property access",
    ).?;
    try testing.expectEqual(ast.Span{ .start = 40, .end = 49 }, wrapper.span);
    try testing.expect(!wrapper.parse_error);
    try testing.expect(findDiagnostic(&paren, "Classes can only extend a single class.") != null);
}

// 左值种类只有一份（`expressions.zig` 的 `maxLeftPrecedence`），grammar 侧复用它。
// 这里守位于列表两边不能各写一份：复合赋值符与普通赋值符进同一闸门（`a + b += c`
// 是解析错），断言写位由断言自己报、闸门不得再叠一条。
test "the write gate reads one left-hand-side table for compound and asserted writes" {
    var compound = try parseRecovering(
        \\let a: any, b: any, c: any;
        \\a + b += c;
        \\class C extends Object, Object {}
        \\
    );
    defer compound.deinit();
    try testing.expectEqual(@as(usize, 1), compound.diagnostics.items.len);
    const write = compound.diagnostics.items[0];
    try testing.expectEqualStrings(
        "The left-hand side of an assignment expression must be a variable or a property access.",
        write.message,
    );
    try testing.expectEqual(ast.Span{ .start = 28, .end = 33 }, write.span);
    try testing.expect(write.parse_error);

    var asserted = try parseRecovering(
        \\declare let x: any;
        \\x as any = 1;
        \\class C extends Object, Object {}
        \\
    );
    defer asserted.deinit();
    try testing.expectEqual(@as(usize, 1), asserted.diagnostics.items.len);
    const cast = asserted.diagnostics.items[0];
    try testing.expectEqualStrings("';' expected.", cast.message);
    try testing.expectEqual(@as(u16, 1005), cast.code);
    try testing.expectEqual(ast.Span{ .start = 29, .end = 30 }, cast.span);
    try testing.expect(cast.parse_error);
}

test "assertion writes report TS1005 but writing a property of the asserted value does not" {
    var asserted = try parseRecovering("let x: unknown; <string>x = 'a';\n");
    defer asserted.deinit();
    try testing.expectEqual(@as(usize, 1), asserted.diagnostics.items.len);
    const diagnostic = asserted.diagnostics.items[0];
    try testing.expectEqual(@as(u16, 1005), diagnostic.code);
    try testing.expectEqual(ast.Span{ .start = 26, .end = 27 }, diagnostic.span);
    try testing.expectEqualStrings("';' expected.", diagnostic.message);
    try testing.expect(diagnostic.parse_error);

    var property = try parseRecovering("let x: unknown; (x as {a: number}).a = 1;\n");
    defer property.deinit();
    try testing.expectEqual(@as(usize, 0), property.diagnostics.items.len);
    // 赋值确实建立了属性访问作目标，未因恢复而丢掉整个表达式。
    const body = property.extra(property.data(property.root).program.body);
    const assignment = property.data(body[1]).expression_statement.expression;
    try testing.expect(property.data(property.data(assignment).assignment_expression.left) == .member_expression);
}

test "rewinding an async call with many fresh strings preserves earlier ids" {
    const source =
        \\function async(x: unknown) {}
        \\let a: unknown;
        \\const before = "X\x26";
        \\async(a = ["\x41", "\x42", "\x43", "\x44", "\x45", "\x46", "\x47",
        \\           "\x48", "\x49", "\x4A", "\x4B", "\x4C", "\x4D", "\x4E",
        \\           "\x4F", "\x50", "\x51", "\x52", "\x53", "\x54", "\x55",
        \\           "\x56", "\x57", "\x58", "\x59", "\x5A", "\x30", "\x31",
        \\           "\x32", "\x33", "\x34", "\x35", "\x36"]);
        \\const after = "X\u0026";
    ;
    var tree = try parseRecovering(source);
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    const retained: ast.String = .{ .start = source.len, .end = source.len + 2 };
    var references: usize = 0;
    for (tree.nodes.items(.data)) |data| {
        if (data != .string_literal or !std.mem.eql(u8, tree.string(data.string_literal.value), "X&")) continue;
        try testing.expectEqual(retained, data.string_literal.value);
        references += 1;
    }
    try testing.expectEqual(@as(usize, 2), references);
    try testing.expectEqualStrings("X&ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456", tree.strings.extra.items);
}

test "a line break before an arrow preserves the parenthesized arrow declaration" {
    const cases = [_]struct { source: []const u8, line_break: bool }{
        .{ .source = "const f = (a) /*\n*/ => a; const tail = 1;", .line_break = true },
        .{ .source = "const f = (a) /*  */ => a; const tail = 1;", .line_break = false },
    };
    for (cases) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{ .lang = .ts, .tokens = true });
        defer tree.deinit();
        const body = tree.extra(tree.data(tree.root).program.body);
        try testing.expectEqual(@as(usize, 2), body.len);
        const declaration = tree.data(body[0]).variable_declaration;
        const declarator = tree.data(tree.extra(declaration.declarators)[0]).variable_declarator;
        try testing.expect(tree.data(declarator.init) == .arrow_function_expression);
        try testing.expect(tree.data(body[1]) == .variable_declaration);

        const arrow = for (tree.tokens) |token| {
            if (token.tag == .arrow) break token;
        } else return error.MissingArrowToken;
        try testing.expectEqual(case.line_break, arrow.hasLineTerminatorBefore());
        try testing.expectEqual(@as(usize, @intFromBool(case.line_break)), tree.diagnostics.items.len);
        if (case.line_break) {
            const diagnostic = tree.diagnostics.items[0];
            try testing.expectEqual(arrow.span, diagnostic.span);
            try testing.expectEqual(@as(u16, 1200), diagnostic.code);
            try testing.expectEqualStrings("Line terminator not permitted before arrow.", diagnostic.message);
        }
    }
}

test "a broken arrow head or missing body keeps the existing line break diagnostic" {
    for ([_][]const u8{ "const f = ({x: y.z})\n=> 0;", "const f = (a)\n=>;" }) |source| {
        var tree = try parseRecovering(source);
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        try testing.expectEqual(@as(u16, 1200), tree.diagnostics.items[0].code);
        try testing.expectEqualStrings("Line terminator not permitted before arrow.", tree.diagnostics.items[0].message);
    }
}

test "discarded JSX strings do not publish bytes or block later interning" {
    const rejected = "const e=<div a= b=\"X&amp;\" @ c />;";
    var discarded = try parseRecoveringTsx(rejected);
    defer discarded.deinit();
    try testing.expect(discarded.hasErrors());
    try testing.expectEqualStrings("", discarded.strings.extra.items);

    const source = rejected ++ " const f=<div d=\"X&amp;\" />; const g=<div d=\"X&#38;\" />;";
    var retained = try parseRecoveringTsx(source);
    defer retained.deinit();
    try testing.expectEqualStrings("X&", retained.strings.extra.items);
    const id: ast.String = .{ .start = source.len, .end = source.len + 2 };
    var references: usize = 0;
    for (retained.nodes.items(.data)) |data| {
        if (data != .string_literal) continue;
        try testing.expectEqual(id, data.string_literal.value);
        try testing.expectEqualStrings("X&", retained.string(data.string_literal.value));
        references += 1;
    }
    try testing.expectEqual(@as(usize, 2), references);
}
