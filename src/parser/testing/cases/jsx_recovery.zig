const std = @import("std");
const parser = @import("parser");
const ast = parser.ast;
const helpers = @import("../helpers.zig");
const testing = std.testing;

fn body(tree: *const ast.Tree) []const ast.NodeIndex {
    return tree.extra(tree.data(tree.root).program.body);
}

fn attributes(tree: *const ast.Tree, statement: ast.NodeIndex) []const ast.NodeIndex {
    const declaration = tree.extra(tree.data(statement).variable_declaration.declarators)[0];
    const element = tree.data(declaration).variable_declarator.init;
    const opening = tree.data(element).jsx_element.opening_element;
    return tree.extra(tree.data(opening).jsx_opening_element.attributes);
}

fn name(tree: *const ast.Tree, attribute: ast.NodeIndex) []const u8 {
    const id = tree.data(attribute).jsx_attribute.name;
    return tree.string(tree.data(id).jsx_identifier.name);
}

test "a rejected nested jsx value keeps its own tokens and not its attributes" {
    const source = "const e=<div a=1 b=<D k=\"&amp;\"/> @ keep />; let tail;";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .tsx, .tokens = true });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), body(&tree).len);
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(ast.Span{ .start = 15, .end = 16 }, tree.diagnostics.items[0].span);
    const kept = attributes(&tree, body(&tree)[0]);
    try testing.expectEqual(@as(usize, 2), kept.len);
    try testing.expectEqualStrings("a", name(&tree, kept[0]));
    try testing.expectEqualStrings("keep", name(&tree, kept[1]));
    try testing.expectEqualStrings("", tree.strings.extra.items);
    const discarded = tree.tokensIn(.{ .start = 19, .end = 33 });
    try testing.expect(discarded.len > 0);
    try testing.expectEqualStrings("<", discarded[0].text(source));
    try testing.expectEqualStrings(">", discarded[discarded.len - 1].text(source));
}

test "a spread candidate after a missing jsx value is kept at an attribute boundary" {
    const source = "const x=<D a=1 {...<E k=\"&amp;\" />} keep />; let tail;";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .tsx });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), body(&tree).len);
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const kept = attributes(&tree, body(&tree)[0]);
    try testing.expectEqual(@as(usize, 3), kept.len);
    try testing.expectEqualStrings("a", name(&tree, kept[0]));
    const argument = tree.data(kept[1]).jsx_spread_attribute.argument;
    try testing.expect(tree.data(argument) == .jsx_element);
    try testing.expectEqualStrings("keep", name(&tree, kept[2]));
    try testing.expectEqualStrings("&", tree.strings.extra.items);
}

test "a chain of rejected jsx spread candidates keeps real group boundaries" {
    const depth = 10;
    const source = "const x=" ++ helpers.repeat("<D a=1 {...", depth) ++ "<D />" ++
        helpers.repeat("} @ />", depth) ++ "; let tail;";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .tsx, .tokens = true });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), body(&tree).len);
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), attributes(&tree, body(&tree)[0]).len);
    var open: usize = 0;
    var close: usize = 0;
    for (tree.tokens) |token| switch (token.tag) {
        .left_brace => {
            try testing.expectEqualStrings("{", token.text(source));
            open += 1;
        },
        .right_brace => close += 1,
        else => {},
    };
    try testing.expectEqual(@as(usize, depth), open);
    try testing.expectEqual(open, close);
}

test "failed jsx group expressions retain their original closing brace" {
    const cases = [_][]const u8{
        "const x=<D a=1 {/[{]/+} keep />; let tail;",
        "const x=<D a=1 {({ x: /[}]/ + })} keep />; let tail;",
        "const x=<D a=1 {`t${/[{]/ + }x`} keep />; let tail;",
        "const x=<D a=1 `t${/[{]/ + }x` keep />; let tail;",
        "const x=<D a=1 {({ x: <E>}</E> + }), /[}]/} keep />; let tail;",
        // 父元素尚未闭合，不能靠它的 AST span 跳过两个已回收子元素的裸 `}`。
        "const x=<D a=1 {({ x: <E><F>}</F><F>}</F>{x + }})} keep />; let tail;",
    };
    for (cases) |source| {
        // 不要求公开 token 时，恢复的临时记录也不能改变结果。
        for ([_]bool{ false, true }) |with_tokens| {
            var tree = try parser.parse(testing.allocator, source, .{ .lang = .tsx, .tokens = with_tokens });
            defer tree.deinit();
            try testing.expectEqual(@as(usize, 2), body(&tree).len);
            try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
            try testing.expectEqual(ast.Span{ .start = 13, .end = 14 }, tree.diagnostics.items[0].span);
            const kept = attributes(&tree, body(&tree)[0]);
            try testing.expectEqual(@as(usize, 2), kept.len);
            try testing.expectEqualStrings("keep", name(&tree, kept[1]));
        }
    }
}

test "a bad escape in rejected jsx junk retains the lexical error and the tag boundary" {
    const source = "const x=<D a=1 {\"\\u00QX\"} keep />;\nlet tail;";
    for ([_]bool{ false, true }) |with_tokens| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .tsx, .tokens = with_tokens });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 2), body(&tree).len);
        const kept = attributes(&tree, body(&tree)[0]);
        try testing.expectEqual(@as(usize, 2), kept.len);
        try testing.expectEqualStrings("keep", name(&tree, kept[1]));
        try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
        const lexical = tree.diagnostics.items[1];
        try testing.expect(lexical.parse_error);
        try testing.expectEqual(.lexical, lexical.layer);
        try testing.expectEqualStrings("u", source[lexical.span.start..lexical.span.end]);
        try testing.expectEqualStrings("", tree.strings.extra.items);
        if (with_tokens) {
            const tokens = tree.tokensIn(.{ .start = 15, .end = 25 });
            try testing.expectEqual(@as(usize, 3), tokens.len);
            try testing.expectEqual(.left_brace, tokens[0].tag);
            try testing.expectEqual(.string_literal, tokens[1].tag);
            try testing.expect(tokens[1].hasInvalidEscape());
            try testing.expectEqualStrings("\"\\u00QX\"", tokens[1].text(source));
            try testing.expectEqual(.right_brace, tokens[2].tag);
        }
    }
}

test "an unclosed regex in a rejected jsx group does not own the next line" {
    const source = "const x=<D a=1 {/[ } keep />;\nlet tail;";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .tsx, .tokens = true });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), body(&tree).len);
    const statement = body(&tree)[0];
    try testing.expect(tree.data(statement) == .variable_declaration);
    const span = tree.span(statement);
    try testing.expectEqualStrings("let tail;", source[span.start..span.end]);
}

test "a failed TSX parenthesized parameter returns its expression frontier" {
    const depth = 10;
    const source = "const x=" ++ helpers.repeat("<D a=1 {({x:", depth) ++ "<D />" ++
        helpers.repeat(" + })} keep />", depth) ++ "; let tail;";
    for ([_]bool{ false, true }) |with_tokens| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .tsx, .tokens = with_tokens });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 2), body(&tree).len);
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const kept = attributes(&tree, body(&tree)[0]);
        try testing.expectEqual(@as(usize, 2), kept.len);
        try testing.expectEqualStrings("keep", name(&tree, kept[1]));
        if (with_tokens) {
            // 内层 JSX 的名字仍须来自 JSX 词法目标，而不是普通 JS 恢复。
            const leaf = "const x=".len + depth * "<D a=1 {({x:".len;
            const tokens = tree.tokensIn(.{ .start = leaf, .end = leaf + "<D />".len });
            try testing.expectEqual(@as(usize, 4), tokens.len);
            try testing.expectEqual(.jsx_identifier, tokens[1].tag);
            try testing.expectEqualStrings("D", tokens[1].text(source));
        }
    }
}

test "the same TSX cover prefix can finish as either a typed arrow or an expression" {
    const source =
        "const f = ({x = <D/>} = {}, n?: number): number => n ?? 0;\n" ++
        "const g = yes ? ({x: <D/>}) : n;";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .tsx });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    const statements = body(&tree);
    try testing.expectEqual(@as(usize, 2), statements.len);
    const f = tree.extra(tree.data(statements[0]).variable_declaration.declarators)[0];
    const arrow = tree.data(tree.data(f).variable_declarator.init).arrow_function_expression;
    try testing.expect(arrow.return_type != .null);
    const params = tree.extra(tree.data(arrow.params).formal_parameters.items);
    try testing.expectEqual(@as(usize, 2), params.len);
    const first = tree.data(tree.data(params[0]).formal_parameter.pattern).assignment_pattern;
    const prop = tree.extra(tree.data(first.left).object_pattern.properties)[0];
    const binding = tree.data(tree.data(prop).binding_property.value).assignment_pattern;
    try testing.expectEqual(.jsx_element, std.meta.activeTag(tree.data(binding.right)));
    const second = tree.data(tree.data(params[1]).formal_parameter.pattern).binding_identifier;
    try testing.expect(second.optional and second.type_annotation != .null);
    const g = tree.extra(tree.data(statements[1]).variable_declaration.declarators)[0];
    const conditional = tree.data(tree.data(g).variable_declarator.init).conditional_expression;
    const paren = tree.data(conditional.consequent).parenthesized_expression;
    const object = tree.data(paren.expression).object_expression;
    const value = tree.data(tree.extra(object.properties)[0]).object_property.value;
    try testing.expectEqual(.jsx_element, std.meta.activeTag(tree.data(value)));
    try testing.expectEqual(.identifier_reference, std.meta.activeTag(tree.data(conditional.alternate)));
}

test "nested failed async heads retain jsx tokens without rereading the defaults" {
    const depth = 48;
    const opening = "<D a=1 {async(a = ";
    const cases = .{
        .{ .prefix = "", .suffix = "", .mode = ast.SourceType.module },
        .{ .prefix = "(await, ", .suffix = ")", .mode = ast.SourceType.script },
        .{ .prefix = "({[await]: ", .suffix = "})", .mode = ast.SourceType.module },
    };
    inline for (cases) |case| {
        const source = "const x=" ++ helpers.repeat(opening, depth) ++ case.prefix ++ "<D />" ++
            case.suffix ++ helpers.repeat(" + )} keep />", depth) ++ "; let tail;";
        for ([_]bool{ false, true }) |with_tokens| {
            // 禁止底层原地扩容，按解析申请的总字节设宽松上限，不用墙钟判性能。
            var allocations = testing.FailingAllocator.init(testing.allocator, .{ .resize_fail_index = 0 });
            var tree = try parser.parse(allocations.allocator(), source, .{
                .lang = .tsx,
                .source_type = case.mode,
                .tokens = with_tokens,
            });
            defer tree.deinit();
            try testing.expectEqual(@as(usize, 2), body(&tree).len);
            try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
            const kept = attributes(&tree, body(&tree)[0]);
            try testing.expectEqual(@as(usize, 2), kept.len);
            try testing.expectEqualStrings("keep", name(&tree, kept[1]));
            if (with_tokens) {
                const leaf = "const x=".len + depth * opening.len + case.prefix.len;
                const tokens = tree.tokensIn(.{ .start = leaf, .end = leaf + "<D />".len });
                try testing.expectEqual(@as(usize, 4), tokens.len);
                try testing.expectEqual(.jsx_identifier, tokens[1].tag);
            }
            try testing.expect(allocations.allocated_bytes < 320 * 1024);
        }
    }
}

test "a failed typed async default can end the parameter list at the parenthesis" {
    const source = "const x=<D a=1 {...async(a: T = <D /> + ) => a} keep />; let tail;";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .tsx });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), body(&tree).len);
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    const kept = attributes(&tree, body(&tree)[0]);
    try testing.expectEqual(@as(usize, 3), kept.len);
    const argument = tree.data(kept[1]).jsx_spread_attribute.argument;
    const arrow = tree.data(argument).arrow_function_expression;
    try testing.expect(arrow.async);
    try testing.expectEqual(@as(u32, 0), tree.data(arrow.params).formal_parameters.items.len);
}

test "rejected async heads do not allocate again for wide jsx defaults" {
    const depth = 48;
    const opening = "const x=" ++ helpers.repeat("<D a=1 {async(a = ", depth) ++ "<E>";
    const closing = "</E>" ++ helpers.repeat(" + )} keep />", depth) ++ "; let sentinel;";
    // 每个子节点都会申请一条随后丢弃的诊断；仅复用节点容量不能藏住重读。
    const child = "<F a=1/>";
    const widths = [2]usize{ 4096, 65536 };
    for (widths) |width| {
        const source = try testing.allocator.alloc(u8, opening.len + width * child.len + closing.len);
        defer testing.allocator.free(source);
        @memcpy(source[0..opening.len], opening);
        for (0..width) |i| @memcpy(source[opening.len + i * child.len ..][0..child.len], child);
        @memcpy(source[opening.len + width * child.len ..], closing);

        for ([_]bool{ false, true }) |with_tokens| {
            var allocator = testing.FailingAllocator.init(testing.allocator, .{ .resize_fail_index = 0 });
            var tree = try parser.parse(allocator.allocator(), source, .{ .lang = .tsx, .tokens = with_tokens });
            defer tree.deinit();
            try testing.expectEqual(@as(usize, 2), body(&tree).len);
            const tail = tree.span(body(&tree)[1]);
            try testing.expectEqualStrings("let sentinel;", source[tail.start..tail.end]);
            try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
            const diagnostic = tree.diagnostics.items[0];
            try testing.expect(diagnostic.parse_error);
            try testing.expectEqual(.@"error", diagnostic.severity);
            try testing.expectEqual(.syntax, diagnostic.layer);
            try testing.expectEqual(@as(u16, 0), diagnostic.code);
            try testing.expectEqual(ast.Span{ .start = 13, .end = 14 }, diagnostic.span);
            try testing.expectEqualStrings("Expected an attribute value, but found '1'", diagnostic.message);
            if (with_tokens) {
                const leaf = tree.tokensIn(.{ .start = opening.len, .end = @intCast(opening.len + width * child.len) });
                try testing.expectEqual(width * 7, leaf.len);
                try testing.expectEqual(.jsx_identifier, leaf[1].tag);
                try testing.expectEqual(.greater_than, leaf[leaf.len - 1].tag);
            }
            // 小档沿用 2 KiB/叶；宽档摊掉固定恢复成本后单独限制公开 token 路径，
            // 不给本应丢弃的整批子节点扩容留余量。
            const limit = width * @as(usize, if (with_tokens and width > widths[0]) 1408 else 2048);
            const bytes = allocator.allocated_bytes;
            if (bytes > limit) std.debug.print("width={d} tokens={any}: allocated {d} bytes, limit {d}\n", .{ width, with_tokens, bytes, limit });
            try testing.expect(bytes <= limit);
        }
    }
}

test "discarded jsx attribute groups recover deep async defaults" {
    const depth = 128;
    const opening = "const x=" ++ helpers.repeat("<D a=1 {async(a = ", depth);
    const leaf = "<E>" ++ helpers.repeat("<F/>", 1024) ++ "</E>";
    const source = opening ++ leaf ++ helpers.repeat(" + )} keep />", depth) ++ "; let sentinel;";
    for ([_]bool{ false, true }) |with_tokens| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .tsx, .tokens = with_tokens });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 2), body(&tree).len);
        const tail = tree.span(body(&tree)[1]);
        try testing.expectEqualStrings("let sentinel;", source[tail.start..tail.end]);
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        try testing.expectEqual(ast.Span{ .start = 13, .end = 14 }, tree.diagnostics.items[0].span);
        try testing.expectEqualStrings("Expected an attribute value, but found '1'", tree.diagnostics.items[0].message);
        if (with_tokens) {
            const tokens = tree.tokensIn(.{ .start = opening.len + 3, .end = opening.len + 7 });
            try testing.expectEqual(@as(usize, 4), tokens.len);
            try testing.expectEqual(.jsx_identifier, tokens[1].tag);
        }
    }
}

test "discarded jsx attribute groups still charge depth" {
    const depth = 300;
    const cases = .{
        .{ "<D a=1 {", "} keep />" },
        .{ "<D a=1 {async(a = ", " + )} keep />" },
    };
    inline for (cases) |parts| {
        const source = "const x=" ++ helpers.repeat(parts[0], depth) ++ "<F/>" ++
            helpers.repeat(parts[1], depth) ++ "; let sentinel;";
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .tsx });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 0), body(&tree).len);
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        try testing.expectEqualStrings("Code is nested too deeply to parse", tree.diagnostics.items[0].message);
    }
}

test "jsx group followed by eof still anchors the missing tag on eof" {
    const source = "let x; let x = <div a=1 {`t${1/2}`}";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .tsx });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqual(ast.Span{ .start = source.len, .end = source.len }, tree.diagnostics.items[1].span);
}
