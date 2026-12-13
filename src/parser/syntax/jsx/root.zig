const std = @import("std");
const ast = @import("../../ast.zig");
const Parser = @import("../../parser.zig").Parser;
const Error = @import("../../parser.zig").Error;

const expressions = @import("../expressions.zig");
const ts = @import("../ts/types.zig");
const dialect = @import("../../dialect.zig");

const ElementContext = enum { top_level, child, attribute };

// https://react.github.io/jsx/#prod-JSXElement
pub fn parseJsxExpression(parser: *Parser) Error!?ast.NodeIndex {
    std.debug.assert(parser.at(.less_than));
    return parseJsxElement(parser, .top_level);
}

pub fn parseJsxElement(parser: *Parser, comptime context: ElementContext) Error!?ast.NodeIndex {
    try parser.descend();
    defer parser.ascend();
    const start = parser.current_token.span.start;

    // peek in jsx_tag mode so a fragment's `>` is not glued to what follows, as in `<>=</>`
    parser.lexer.setMode(.jsx_tag);
    const next = parser.peekAhead();
    parser.lexer.setMode(.normal);
    if (next.tag == .greater_than) return parseJsxFragment(parser, context);

    const opening = try parseJsxOpeningElement(parser, context) orelse return null;
    const opening_data = parser.tree.data(opening).jsx_opening_element;
    var children: ast.IndexRange = .empty;
    var closing: ast.NodeIndex = .null;
    if (!opening_data.self_closing) {
        children = try parseJsxChildren(parser, opening) orelse return null;
        closing = try parseJsxClosingElement(parser, opening_data.name, context) orelse
            return null;
    }
    return try parser.finishAt(start, if (closing != .null) closing else opening, .{
        .jsx_element = .{
            .opening_element = opening,
            .children = children,
            .closing_element = closing,
        },
    });
}

// https://react.github.io/jsx/#prod-JSXFragment
fn parseJsxFragment(parser: *Parser, comptime context: ElementContext) Error!?ast.NodeIndex {
    parser.lexer.setMode(.jsx_tag);
    const start = try parser.take(.less_than) orelse return null;
    // parseJsxElement saw the `>`, and parseJsxChildren rescans from it
    std.debug.assert(parser.at(.greater_than));
    const opening_end = parser.current_token.span.end;
    const opening = try parser.tree.addNode(
        .{ .jsx_opening_fragment = .{} },
        .{ .start = start, .end = opening_end },
    );
    const children = try parseJsxChildren(parser, opening) orelse return null;

    const closing_start = parser.current_token.span.start;
    parser.lexer.setMode(.jsx_tag);
    try parser.advance() orelse return null;
    const message = "Expected corresponding closing tag for JSX fragment";
    const help = "Close the fragment with '</>'";
    if (!try parser.expect(.slash, message, help)) return null;
    const closing_end = try endJsxTag(parser, message, help) orelse return null;
    try exitJsxElement(parser, context) orelse return null;

    const closing = try parser.tree.addNode(
        .{ .jsx_closing_fragment = .{} },
        .{ .start = closing_start, .end = closing_end },
    );
    return try parser.finishAt(start, closing, .{ .jsx_fragment = .{
        .opening_fragment = opening,
        .children = children,
        .closing_fragment = closing,
    } });
}

// https://react.github.io/jsx/#prod-JSXSelfClosingElement
// https://react.github.io/jsx/#prod-JSXOpeningElement
fn parseJsxOpeningElement(
    parser: *Parser,
    comptime context: ElementContext,
) Error!?ast.NodeIndex {
    parser.lexer.setMode(.jsx_tag);
    const start = try parser.take(.less_than) orelse return null;
    const name = try parseJsxName(parser, .element) orelse return null;

    var type_arguments: ast.NodeIndex = .null;
    if (parser.tree.isTs() and ts.isAngleOpen(parser.current_token.tag)) {
        parser.lexer.setMode(.normal);
        type_arguments = try ts.parseTypeArguments(parser);
        parser.lexer.setMode(.jsx_tag);
        try parser.reScanCurrent() orelse return null;
    }

    const attributes = try parseJsxAttributes(parser) orelse return null;
    const self_closing = try parser.eat(.slash) orelse return null;
    const end = try endJsxTag(parser, "Expected '>' to end the JSX opening tag", null) orelse
        return null;
    if (self_closing) try exitJsxElement(parser, context) orelse return null;

    return try parser.tree.addNode(.{ .jsx_opening_element = .{
        .name = name,
        .attributes = attributes,
        .self_closing = self_closing,
        .type_arguments = type_arguments,
    } }, .{ .start = start, .end = end });
}

// https://react.github.io/jsx/#prod-JSXClosingElement
fn parseJsxClosingElement(
    parser: *Parser,
    opening_name: ast.NodeIndex,
    comptime context: ElementContext,
) Error!?ast.NodeIndex {
    if (!parser.at(.less_than)) {
        const opening_span = parser.tree.span(opening_name);
        const opening_text = parser.spanText(opening_span);
        return parser.fail(
            parser.current_token.span,
            try parser.fmt("JSX element '{s}' has no corresponding closing tag", .{opening_text}),
            .{
                .help = try parser.fmt("Add '</{s}>' to close the element", .{opening_text}),
                .label = .{ .span = opening_span, .message = "opening tag" },
                // TS17008 在 tsc 的 parseDiagnostics 里
                .parse_error = true,
            },
        );
    }

    parser.lexer.setMode(.jsx_tag);
    const start = try parser.take(.less_than) orelse return null;
    if (!try parser.expect(.slash, "Expected '/' in the JSX closing tag", null)) return null;
    const name = try parseJsxName(parser, .element) orelse return null;
    const end = try endJsxTag(parser, "Expected '>' to end the JSX closing tag", null) orelse
        return null;
    try exitJsxElement(parser, context) orelse return null;

    if (!jsxNamesMatch(&parser.tree, opening_name, name)) {
        const opening_span = parser.tree.span(opening_name);
        const opening_text = parser.spanText(opening_span);
        const closing_span = parser.tree.span(name);
        try parser.report(closing_span, try parser.fmt(
            "Expected corresponding JSX closing tag for '<{s}>', but found '</{s}>'",
            .{ opening_text, parser.spanText(closing_span) },
        ), .{
            .help = try parser.fmt("Rename the closing tag to '</{s}>'", .{opening_text}),
            .label = .{ .span = opening_span, .message = "opening tag" },
            // TS17002 在 tsc 的 parseDiagnostics 里
            .parse_error = true,
        });
    }
    return try parser.tree.addNode(
        .{ .jsx_closing_element = .{ .name = name } },
        .{ .start = start, .end = end },
    );
}

fn endJsxTag(parser: *Parser, message: []const u8, help: ?[]const u8) Error!?u32 {
    if (!parser.at(.greater_than)) {
        try parser.reportExpected(message, .{ .help = help });
        return null;
    }
    return parser.current_token.span.end;
}

// a child leaves the final `>` for parseJsxChildren to rescan
fn exitJsxElement(parser: *Parser, comptime context: ElementContext) Error!?void {
    std.debug.assert(parser.at(.greater_than));
    parser.lexer.setMode(if (context == .attribute) .jsx_tag else .normal);
    if (context != .child) try parser.advance() orelse return null;
}

fn jsxNamesMatch(tree: *const ast.Tree, opening: ast.NodeIndex, closing: ast.NodeIndex) bool {
    var a = opening;
    var b = closing;
    while (true) {
        const x = tree.data(a);
        const y = tree.data(b);
        if (std.meta.activeTag(x) != std.meta.activeTag(y)) return false;
        switch (x) {
            .jsx_identifier => |identifier| return std.mem.eql(
                u8,
                tree.string(identifier.name),
                tree.string(y.jsx_identifier.name),
            ),
            .jsx_namespaced_name => |name| {
                return jsxNamesMatch(tree, name.namespace, y.jsx_namespaced_name.namespace) and
                    jsxNamesMatch(tree, name.name, y.jsx_namespaced_name.name);
            },
            .jsx_member_expression => |member| {
                const other = y.jsx_member_expression;
                if (!jsxNamesMatch(tree, member.property, other.property)) return false;
                a = member.object;
                b = other.object;
            },
            .jsx_expression_container => |container| {
                const span = tree.span(container.expression);
                const other = tree.span(y.jsx_expression_container.expression);
                return std.mem.eql(
                    u8,
                    tree.source[span.start..span.end],
                    tree.source[other.start..other.end],
                );
            },
            else => unreachable,
        }
    }
}

// https://react.github.io/jsx/#prod-JSXChildren
fn parseJsxChildren(parser: *Parser, opening: ast.NodeIndex) Error!?ast.IndexRange {
    const children = parser.list();
    defer children.deinit();

    parser.lexer.setMode(.normal);
    var scan_from = parser.tree.span(opening).end;
    while (true) {
        if (comptime dialect.has(.jsx_child)) {
            if (try dialect.at(.jsx_child, parser, .{ scan_from, opening })) |claimed| {
                const child = claimed orelse return null;
                std.debug.assert(parser.tree.span(child).start == scan_from);
                scan_from = parser.tree.span(child).end;
                try children.append(child);
                continue;
            }
        }
        const text = parser.lexer.reScanJsxText(scan_from);
        if (text.len() > 0) try children.append(try parser.tree.addNode(.{ .jsx_text = .{
            .value = try parser.jsxValue(text.span.start, text.span.end),
            .raw = parser.tree.sourceSlice(text.span.start, text.span.end),
        } }, text.span));
        try parser.advanceWithRescannedToken(text) orelse return null;

        const child = switch (parser.current_token.tag) {
            .less_than => if (parser.peekAhead().tag == .slash)
                break
            else
                try parseJsxElement(parser, .child) orelse return null,
            .left_brace => try parseJsxBraces(parser, .child) orelse return null,
            inline .greater_than, .right_brace => |tag| {
                const char, const entity = if (tag == .greater_than)
                    .{ ">", "&gt;" }
                else
                    .{ "}", "&rbrace;" };
                try parser.report(
                    parser.current_token.span,
                    "Unexpected token '" ++ char ++ "' in JSX text",
                    // TS1381 / TS1382 在 tsc 的 parseDiagnostics 里
                    .{
                        .help = "Write {'" ++ char ++ "'} or '" ++ entity ++ "' instead",
                        .parse_error = true,
                    },
                );
                scan_from = parser.current_token.span.end;
                continue;
            },
            else => break,
        };
        scan_from = parser.tree.span(child).end;
        try children.append(child);
    }

    return try children.finish();
}

pub fn parseJsxBraces(
    parser: *Parser,
    comptime place: enum { child, attribute, attribute_value },
) Error!?ast.NodeIndex {
    const in_tag = place != .child;
    if (in_tag) parser.lexer.setMode(.normal);
    const start = try parser.take(.left_brace) orelse return null;

    if (place == .attribute and !try parser.expect(
        .spread,
        "Expected '...' after '{' in the JSX attributes",
        "Write a spread attribute as '{...props}'",
    )) return null;
    const is_spread = place == .attribute or
        (place == .child and (try parser.eat(.spread) orelse return null));

    const expression: ast.NodeIndex = if (!is_spread and parser.at(.right_brace))
        .null
    else
        try expressions.parseAssignment(parser) orelse return null;

    const span: ast.Span = .{ .start = start, .end = parser.current_token.span.end };
    if (in_tag) parser.lexer.setMode(.jsx_tag);
    if (!parser.at(.right_brace)) return parser.failExpected(
        if (!is_spread)
            "Expected '}' to close the JSX expression"
        else if (place == .child)
            "Expected '}' to close the JSX spread child"
        else
            "Expected '}' to close the JSX spread attribute",
        .{},
    );
    if (in_tag) try parser.advance() orelse return null;

    if (is_spread) return try parser.tree.addNode(if (place == .child)
        .{ .jsx_spread_child = .{ .expression = expression } }
    else
        .{ .jsx_spread_attribute = .{ .argument = expression } }, span);
    return try parser.tree.addNode(.{ .jsx_expression_container = .{
        .expression = if (expression != .null) expression else try parser.tree.addNode(
            .{ .jsx_empty_expression = .{} },
            .{ .start = span.start + 1, .end = span.end - 1 },
        ),
    } }, span);
}

// https://react.github.io/jsx/#prod-JSXAttributes
fn parseJsxAttributes(parser: *Parser) Error!?ast.IndexRange {
    const attributes = parser.list();
    defer attributes.deinit();
    // 坏值丢下的候选先读一遍再定：读成、且停在属性表边界上才算属性。
    // 读成的那一次就是正式解析 —— 节点、诊断、引用都收下，不再重读一遍。
    // 嵌套元素的值只付一次读的成本，深度增长不会翻倍。
    var junk = false;
    attributes_loop: while (true) {
        const tag = parser.current_token.tag;
        if (junk) switch (tag) {
            .jsx_identifier, .left_brace => {
                const checkpoint = parser.checkpoint();
                var broken = false;
                const attribute = try parseJsxAttribute(parser, &broken);
                if (attribute != null and endsAttributeTable(parser)) {
                    try attributes.append(attribute.?);
                    junk = broken;
                    continue :attributes_loop;
                }
                // 读不成、或落点不在属性表上：这一段是坏值的一部分，整条当垃圾跳过
                parser.rewind(checkpoint);
                try skipJunkToken(parser);
                continue :attributes_loop;
            },
            // 停在自己标记的收尾上：越过它，子节点与闭合标记就不是自己的了
            .slash, .greater_than, .eof => break :attributes_loop,
            // 模板的分段要靠表达式解析的 rescan 协议，恢复不穿过去
            .template_head => break :attributes_loop,
            else => {
                try parser.advance() orelse break :attributes_loop;
                continue :attributes_loop;
            },
        };
        if (tag != .jsx_identifier and tag != .left_brace) break;
        try attributes.append(try parseJsxAttribute(parser, &junk) orelse return null);
    }
    // TS17000 是元素级的：tsc 对整个属性表只报一次，锚在第一个空值上，属性本身照留
    for (attributes.items()) |attribute| {
        if (parser.tree.data(attribute) != .jsx_attribute) continue;
        const value = parser.tree.data(attribute).jsx_attribute.value;
        if (value == .null or parser.tree.data(value) != .jsx_expression_container) continue;
        const expression = parser.tree.data(value).jsx_expression_container.expression;
        if (parser.tree.data(expression) != .jsx_empty_expression) continue;
        try parser.report(
            parser.tree.span(value),
            "A JSX attribute value cannot be an empty expression",
            // TS17000 走 checker 的 grammar 路径
            .{
                .help = "Add an expression inside the braces, or use a string",
                .checker_grammar = true,
            },
        );
        break;
    }
    return try attributes.finish();
}

/// 属性表的边界：下一条属性、展开属性、元素自己的收尾，或文件结束。
fn endsAttributeTable(parser: *Parser) bool {
    return switch (parser.current_token.tag) {
        .jsx_identifier, .left_brace, .slash, .greater_than => true,
        else => parser.at(.eof),
    };
}

// https://react.github.io/jsx/#prod-JSXAttribute
/// `broken` 回报值位坏掉的属性：属性表据此把游标之后那一段当垃圾处理。
fn parseJsxAttribute(parser: *Parser, broken: *bool) Error!?ast.NodeIndex {
    broken.* = false;
    if (parser.at(.left_brace)) {
        if (comptime dialect.has(.jsx_attribute)) {
            if (try dialect.at(.jsx_attribute, parser, .{})) |attribute| return attribute;
        }
        return parseJsxBraces(parser, .attribute);
    }

    const name = try parseJsxName(parser, .attribute) orelse return null;
    var value: ast.NodeIndex = .null;
    if (try parser.eat(.assign) orelse return null) {
        switch (try parseJsxAttributeValue(parser) orelse return null) {
            // 坏值位已经报过：属性照留，值位是 `.null`（与 `<div a />` 同形），
            // 坏了的那一段归属性表接着跳过
            .missing => broken.* = true,
            .value => |node| value = node,
        }
    }
    return try parser.finishAt(
        parser.tree.span(name).start,
        if (value != .null) value else name,
        .{ .jsx_attribute = .{ .name = name, .value = value } },
    );
}

/// 坏值里的一段：`{…}` 整组跳过（里面的 `/` 不是标记收尾），其余按标记走。
fn skipJunkToken(parser: *Parser) Error!void {
    if (parser.at(.left_brace)) return skipBracedGroup(parser);
    if (!parser.at(.eof)) try parser.advance() orelse return;
}

/// 跳过一个 `{…}`：组尾由表达式容器那条路径定 —— 正则、模板、字符串怎么分词由它判，
/// 恢复不另立一套猜法。读出来的节点、诊断、字符串随 rewind 一起丢掉，只借终点把游标
/// 接到组尾之后。
fn skipBracedGroup(parser: *Parser) Error!void {
    var checkpoint = parser.checkpoint();
    const after: ?u32 = blk: {
        const container = parseJsxBraces(parser, .child) catch |e| switch (e) {
            // 深度预算留给正式路径：这一段反正要丢，按标记成对补到组尾
            error.NestedTooDeeply => break :blk null,
            else => return e,
        };
        break :blk if (container) |node| parser.tree.span(node).end else null;
    };
    if (after != null) {
        // 组里的注释是源码的注释，不随组一起丢：读过的这一遍已经按顺序收下，
        // 回退只退游标、节点、诊断和字符串。回退后不再重扫这一段，不会重复收
        checkpoint.lexer_comments_len = parser.lexer.comments.items.len;
    }
    parser.rewind(checkpoint);
    if (after) |end| {
        parser.lexer.rewindTo(end);
        parser.lexer.setMode(.jsx_tag);
        // 整组当一个已经读过的标记：advance 之后游标与 prev_token_end 都在组尾
        parser.current_token = parser.lexer.createToken(
            .left_brace,
            parser.current_token.span.start,
            end,
        );
        try parser.advance() orelse return;
        return;
    }
    try skipPairedBraces(parser);
}

/// 容器读不成时的兜底：按标记成对补到组尾
fn skipPairedBraces(parser: *Parser) Error!void {
    parser.lexer.setMode(.normal);
    var depth: u32 = 0;
    while (!parser.at(.eof)) {
        switch (parser.current_token.tag) {
            .left_brace => depth += 1,
            .right_brace => {
                depth -= 1;
                if (depth == 0) {
                    // 收尾的 `}` 之后回到标记里：下一个 token 按 jsx_tag 扫
                    parser.lexer.setMode(.jsx_tag);
                    try parser.advance() orelse return;
                    return;
                }
            },
            .template_head => break,
            else => {},
        }
        try parser.advance() orelse return;
    }
    parser.lexer.setMode(.jsx_tag);
}

/// 值位的结局：读到值，或坏标记（已报过，属性作没有值）。
/// `null` 是值位解析不下去，调用方据此放弃整个元素 —— tsc 在这里也只是不填值位。
const AttributeValue = union(enum) {
    value: ast.NodeIndex,
    missing,
};

// https://react.github.io/jsx/#prod-JSXAttributeValue
fn parseJsxAttributeValue(parser: *Parser) Error!?AttributeValue {
    switch (parser.current_token.tag) {
        .string_literal => {
            const span = parser.current_token.span;
            try parser.advance() orelse return null;
            return .{ .value = try parser.tree.addNode(.{ .string_literal = .{
                .value = try parser.jsxValue(span.start + 1, span.end - 1),
                .raw = parser.tree.sourceSlice(span.start, span.end),
            } }, span) };
        },
        .left_brace => {
            // 空值也返回容器：属性、元素和声明都要留在树里，元素级规则随后才报
            const container = try parseJsxBraces(parser, .attribute_value) orelse return null;
            return .{ .value = container };
        },
        .less_than => {
            const element = try parseJsxElement(parser, .attribute) orelse return null;
            return .{ .value = element };
        },
        else => {
            try parser.reportExpected(
                "Expected an attribute value",
                .{ .help = "Use a string, an expression in braces, or a JSX element" },
            );
            return .missing;
        },
    }
}

// https://react.github.io/jsx/#prod-JSXElementName
// https://react.github.io/jsx/#prod-JSXAttributeName
fn parseJsxName(
    parser: *Parser,
    comptime owner: enum { element, attribute },
) Error!?ast.NodeIndex {
    if (comptime owner == .element and dialect.has(.jsx_element_name)) {
        if (try dialect.at(.jsx_element_name, parser, .{})) |name| return name;
    }
    const start = parser.current_token.span.start;
    var name = try parseJsxIdentifier(
        parser,
        "Expected a JSX element name",
        "Start the tag name with a letter, '_', or '$'",
    ) orelse return null;

    if (parser.at(.colon)) {
        try parser.advance() orelse return null;
        const local = try parseJsxIdentifier(
            parser,
            "Expected an identifier after ':' in the " ++ @tagName(owner) ++ " name",
            "Write a namespaced name as 'namespace:name'",
        ) orelse return null;
        return try parser.finishAt(start, local, .{
            .jsx_namespaced_name = .{ .namespace = name, .name = local },
        });
    }
    if (owner == .element) while (parser.at(.dot)) {
        try parser.advance() orelse return null;
        const property = try parseJsxIdentifier(
            parser,
            "Expected an identifier after '.' in the element name",
            "Write a member name as 'object.property'",
        ) orelse return null;
        name = try parser.finishAt(start, property, .{
            .jsx_member_expression = .{ .object = name, .property = property },
        });
    };
    return name;
}

fn parseJsxIdentifier(
    parser: *Parser,
    comptime message: []const u8,
    comptime help: []const u8,
) Error!?ast.NodeIndex {
    const token = parser.current_token;
    if (token.tag != .jsx_identifier) return parser.failExpected(message, .{ .help = help });

    const identifier = try parser.tree.addNode(
        .{ .jsx_identifier = .{ .name = try parser.identifierName(token) } },
        token.span,
    );
    try parser.advance() orelse return null;
    return identifier;
}
