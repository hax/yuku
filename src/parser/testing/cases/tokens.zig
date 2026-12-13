const std = @import("std");
const parser = @import("parser");
const helpers = @import("../helpers.zig");

const ast = parser.ast;
const Token = ast.Token;

fn checkAlignment(path: []const u8, tree: *const ast.Tree) !void {
    var with_tokens = try parser.parse(std.testing.allocator, tree.source, .{
        .lang = tree.lang,
        .source_type = tree.source_type,
        .tokens = true,
    });
    defer with_tokens.deinit();

    const tokens = with_tokens.tokens;
    var i: u32 = 0;
    while (i < with_tokens.nodes.len) : (i += 1) {
        const index: ast.NodeIndex = @fromBackingInt(i);
        switch (with_tokens.data(index)) {
            // the program starts before leading trivia, the other two sit inside one token
            .program, .template_element, .jsx_empty_expression => continue,
            else => {},
        }
        const span = with_tokens.span(index);
        if (!boundary(tokens, .start, span.start) or !boundary(tokens, .end, span.end)) {
            std.debug.print("{s}: {t} at {d}..{d} is not token aligned\n", .{
                path, with_tokens.data(index), span.start, span.end,
            });
            return error.NodeNotTokenAligned;
        }
    }
}

fn boundary(tokens: []const Token, comptime edge: enum { start, end }, offset: u32) bool {
    var lo: usize = 0;
    var hi: usize = tokens.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (@field(tokens[mid].span, @tagName(edge)) < offset) lo = mid + 1 else hi = mid;
    }
    return lo < tokens.len and @field(tokens[lo].span, @tagName(edge)) == offset;
}

test "node spans align to token boundaries across the parser corpus" {
    try helpers.forEachCorpusTree(checkAlignment);
}

test "tokensIn returns the tokens wholly within a span" {
    var tree = try parser.parse(std.testing.allocator, "let x = f(a, b);", .{ .tokens = true });
    defer tree.deinit();

    try expectTexts(&tree, .{ .start = 8, .end = 15 }, &.{ "f", "(", "a", ",", "b", ")" });
    try expectTexts(&tree, .{ .start = 15, .end = 16 }, &.{ ";", "" });
    // `let` and `b` cross the edges
    try expectTexts(&tree, .{ .start = 1, .end = 13 }, &.{ "x", "=", "f", "(", "a", "," });
    try expectTexts(&tree, .{ .start = 10, .end = 10 }, &.{});
    try expectTexts(&tree, .{ .start = 1, .end = 2 }, &.{});
    const before_call = tree.tokensIn(.{ .start = 0, .end = 8 });
    try std.testing.expectEqual(.assign, before_call[before_call.len - 1].tag);

    var untokenized = try parser.parse(std.testing.allocator, "let x;", .{});
    defer untokenized.deinit();
    try std.testing.expectEqual(0, untokenized.tokensIn(.{ .start = 0, .end = 6 }).len);
}

test "discarded jsx groups keep each original token" {
    const source = "const x=<D a=1 {2/3} />;";
    var tree = try parser.parse(std.testing.allocator, source, .{ .lang = .tsx, .tokens = true });
    defer tree.deinit();

    const span: ast.Span = .{ .start = 15, .end = 20 };
    try expectTexts(&tree, span, &.{ "{", "2", "/", "3", "}" });
    const tokens = tree.tokensIn(span);
    try std.testing.expectEqual(.left_brace, tokens[0].tag);
    try std.testing.expectEqual(.slash, tokens[2].tag);
    try std.testing.expectEqual(.right_brace, tokens[4].tag);
}

test "string recovery shares quote termination with the normal scanner" {
    const cases = [_]struct { raw: []const u8, broken: bool }{
        .{ .raw = "\"\\xQ\\\"}<>\"", .broken = true },
        .{ .raw = "\"\\x41\\\"}<>\"", .broken = false },
        .{ .raw = "'\\u{Q\\'}<>'", .broken = true },
        .{ .raw = "'\\u{41}\\'}<>'", .broken = false },
    };
    inline for (cases) |case| {
        const prefix = "const x = ";
        const source = prefix ++ case.raw ++ ";\nlet tail;";
        var tree = try parser.parse(std.testing.allocator, source, .{ .lang = .ts, .tokens = true });
        defer tree.deinit();
        const range: ast.Span = .{ .start = prefix.len, .end = prefix.len + case.raw.len };
        try expectTexts(&tree, range, &.{case.raw});
        const token = tree.tokensIn(range)[0];
        try std.testing.expectEqual(.string_literal, token.tag);
        try std.testing.expectEqual(case.broken, token.hasInvalidEscape());
        try std.testing.expect(token.isEscaped());
        try std.testing.expectEqual(@as(usize, @intFromBool(case.broken)), tree.diagnostics.items.len);
        const body = tree.extra(tree.data(tree.root).program.body);
        try std.testing.expectEqual(@as(usize, 2), body.len);
        const decl = tree.extra(tree.data(body[0]).variable_declaration.declarators)[0];
        const value = tree.data(tree.data(decl).variable_declarator.init).string_literal.value;
        try std.testing.expectEqualStrings(if (case.broken)
            case.raw[1 .. case.raw.len - 1]
        else if (case.raw[0] == '"')
            "A\"}<>"
        else
            "A'}<>", tree.string(value));
    }
}

fn expectTexts(tree: *const ast.Tree, range: ast.Span, expected: []const []const u8) !void {
    const tokens = tree.tokensIn(range);
    try std.testing.expectEqual(expected.len, tokens.len);
    for (tokens, expected) |token, text| {
        try std.testing.expectEqualStrings(text, token.text(tree.source));
    }
}
