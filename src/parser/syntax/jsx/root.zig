const std = @import("std");
const ast = @import("../../ast.zig");
const Parser = @import("../../parser.zig").Parser;
const Error = @import("../../parser.zig").Error;
const Checkpoint = @import("../../parser.zig").Checkpoint;

const expressions = @import("../expressions.zig");
const literals = @import("../literals.zig");
const ts = @import("../ts/types.zig");
const dialect = @import("../../dialect.zig");

const ElementContext = enum { top_level, child, attribute };

// https://react.github.io/jsx/#prod-JSXElement
pub fn parseJsxExpression(parser: *Parser) Error!?ast.NodeIndex {
    std.debug.assert(parser.at(.less_than));
    return parseJsxElement(parser, .top_level);
}

pub fn parseJsxElement(parser: *Parser, comptime context: ElementContext) Error!?ast.NodeIndex {
    // 丢弃候选里的 JSX 主表达式可沿用自己的 Pratt 槽，不可再借用父元素的槽。
    const own_depth = context != .top_level or !parser.discard_jsx_children or parser.jsx_shared_depth == parser.depth;
    if (own_depth) try parser.descend();
    defer if (own_depth) parser.ascend();
    const start = parser.current_token.span.start;

    // 在 JSX 目标下读 `<` 后的一个标记；`<>=</>` 的 `>` 不能和 `=` 拼起来。
    parser.lexer.setMode(.jsx_tag);
    try parser.advance() orelse return null;
    if (parser.at(.greater_than)) return parseJsxFragment(parser, context, start);

    const opening = try parseJsxOpeningElement(parser, context, start) orelse return null;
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
fn parseJsxFragment(parser: *Parser, comptime context: ElementContext, start: u32) Error!?ast.NodeIndex {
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
    start: u32,
) Error!?ast.NodeIndex {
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
            try parser.fmt("JSX element '{s}' has no corresponding closing tag.", .{opening_text}),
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
    const discard_children = parser.discard_jsx_children;
    const skipped_before_children = if (discard_children) parser.jsx_skipped_tokens.items.len else 0;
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
        if (text.len() == 0 and text.span.start == parser.current_token.span.end) {
            // 下一标记是 JSX 文本的分隔符或 EOF，中间没有需要提交的文本。
            try parser.advanceWithoutEscapeCheck() orelse return null;
        } else {
            try parser.advanceWithRescannedToken(text) orelse return null;
        }

        const child = switch (parser.current_token.tag) {
            .less_than => blk: {
                if (parser.nextMayStartWith('/') and parser.peekAhead().tag == .slash) break;
                if (!discard_children) break :blk try parseJsxElement(parser, .child) orelse return null;

                const checkpoint = parser.jsxChildCheckpoint();
                const element = try parseJsxElement(parser, .child) orelse return null;
                scan_from = parser.tree.span(element).end;
                try parser.discardJsxChild(checkpoint, skipped_before_children);
                continue;
            },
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

const BracePlace = enum { child, attribute, attribute_value };
const Candidate = union(enum) {
    node: ast.NodeIndex,
    discarded,
};

pub fn parseJsxBraces(parser: *Parser, comptime place: BracePlace) Error!?ast.NodeIndex {
    const result = try readJsxBraces(parser, place, false) orelse return null;
    return result.node;
}

fn readJsxBraces(
    parser: *Parser,
    comptime place: BracePlace,
    recovering: bool,
) Error!?Candidate {
    const in_tag = place != .child;
    parser.lexer.setMode(.normal);
    const start = try parser.take(.left_brace) orelse return null;

    const is_spread = place != .attribute_value and (try parser.eat(.spread) orelse return null);
    if (place == .attribute and !is_spread and !recovering) {
        try parser.reportExpected("Expected '...' after '{' in the JSX attributes", .{
            .help = "Write a spread attribute as '{...props}'",
        });
        return null;
    }
    const journal = RecoveryTokens.init(parser, recovering);
    defer journal.deinit(parser);
    const outer_discard = parser.discard_jsx_children;
    defer parser.discard_jsx_children = outer_discard;
    const discard = recovering and place == .attribute and !is_spread and !parser.options.dialect;
    if (discard) {
        // 没有 `...` 的属性组不会成为 AST；完整的内层元素也不贡献恢复括号。
        parser.discard_jsx_children = true;
    }
    const outer_recovery_head = parser.jsx_recovery_head;
    defer parser.jsx_recovery_head = outer_recovery_head;
    if (recovering and parser.tree.isTs() and !parser.options.dialect) parser.jsx_recovery_head = true;
    const head = RecoveryHead.init(parser);
    const empty = !is_spread and parser.at(.right_brace);
    const expression = if (empty)
        null
    else blk: {
        // 必丢的属性组不加 AST 层，其首个表达式沿用所在元素的深度槽。
        // 组内下潜仍照常计数；不把已回收的槽传给后面的属性或恢复循环。
        const depth = parser.depth;
        const outer_shared = parser.jsx_shared_depth;
        if (discard) {
            parser.jsx_shared_depth = depth;
            parser.ascend();
        }
        defer if (discard) {
            parser.depth = depth;
            parser.jsx_shared_depth = outer_shared;
        };
        break :blk try expressions.parseExpression(parser, ast.Precedence.Assignment, .{
            .jsx_recovery = recovering and parser.tree.isTs(),
        });
    };
    const valid = expression != null or empty;
    const expression_end = parser.current_token.span.start;
    if (recovering) {
        if (!try recoverJsxEnd(parser, head, valid, .right_brace)) return null;
    } else {
        if (!valid) return null;
        if (in_tag) parser.lexer.setMode(.jsx_tag);
        if (!parser.at(.right_brace)) {
            try parser.reportExpected(if (!is_spread)
                "Expected '}' to close the JSX expression"
            else if (place == .child)
                "Expected '}' to close the JSX spread child"
            else
                "Expected '}' to close the JSX spread attribute", .{});
            return null;
        }
    }

    const close = parser.current_token.span;
    const span: ast.Span = .{ .start = start, .end = close.end };
    if (in_tag) {
        parser.lexer.setMode(.jsx_tag);
        try parser.advance() orelse return null;
    }
    if (!valid or close.start != expression_end or (place == .attribute and !is_spread)) {
        return .discarded;
    }

    if (is_spread) return .{ .node = try parser.tree.addNode(if (place == .child)
        .{ .jsx_spread_child = .{ .expression = expression.? } }
    else
        .{ .jsx_spread_attribute = .{ .argument = expression.? } }, span) };
    return .{ .node = try parser.tree.addNode(.{ .jsx_expression_container = .{
        .expression = expression orelse try parser.tree.addNode(
            .{ .jsx_empty_expression = .{} },
            .{ .start = span.start + 1, .end = span.end - 1 },
        ),
    } }, span) };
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
            .jsx_identifier, .left_brace, .template_head => {
                const checkpoint = parser.checkpoint();
                var broken = false;
                const candidate: ?Candidate = if (tag == .template_head)
                    (if (try skipJunkTemplate(parser)) .discarded else null)
                else
                    try parseJsxAttribute(parser, &broken, true);
                if (candidate) |result| {
                    if (result == .node and endsAttributeTable(parser)) {
                        try attributes.append(result.node);
                        junk = broken;
                        continue :attributes_loop;
                    }
                }
                // 只丢试读产物；整段已经过词法与语法，不再交给外层属性表重读。
                discardJsxCandidate(parser, checkpoint);
                if (candidate == null) {
                    // 边界没读到；不能把内层留下的 `/` 或 `>` 当作外层收尾。
                    parser.lexer.setMode(.normal);
                    return null;
                }
                std.debug.assert(parser.current_token.span.start > checkpoint.current_token.span.start);
                continue :attributes_loop;
            },
            // 停在自己标记的收尾上：越过它，子节点与闭合标记就不是自己的了
            .slash, .greater_than, .eof => break :attributes_loop,
            else => {
                try parser.advance() orelse break :attributes_loop;
                continue :attributes_loop;
            },
        };
        if (tag != .jsx_identifier and tag != .left_brace) break;
        const attribute = try parseJsxAttribute(parser, &junk, false) orelse return null;
        try attributes.append(attribute.node);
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
fn parseJsxAttribute(parser: *Parser, broken: *bool, recovering: bool) Error!?Candidate {
    broken.* = false;
    if (parser.at(.left_brace)) {
        if (comptime dialect.has(.jsx_attribute)) {
            if (try dialect.at(.jsx_attribute, parser, .{})) |attribute| {
                return .{ .node = attribute orelse return null };
            }
        }
        return readJsxBraces(parser, .attribute, recovering);
    }

    const name = try parseJsxName(parser, .attribute) orelse return null;
    var value: ast.NodeIndex = .null;
    if (try parser.eat(.assign) orelse return null) {
        switch (try parseJsxAttributeValue(parser, recovering) orelse return null) {
            // 坏值位已经报过：属性照留，值位是 `.null`（与 `<div a />` 同形），
            // 坏了的那一段归属性表接着跳过
            .missing => broken.* = true,
            .value => |node| value = node,
            .discarded => return .discarded,
        }
    }
    return .{ .node = try parser.finishAt(
        parser.tree.span(name).start,
        if (value != .null) value else name,
        .{ .jsx_attribute = .{ .name = name, .value = value } },
    ) };
}

fn discardJsxCandidate(parser: *Parser, start: Checkpoint) void {
    const end = parser.checkpoint();
    var keep = start;
    keep.current_token = end.current_token;
    keep.prev_token_end = end.prev_token_end;
    // 普通字符串的坏转义也跟词法游标一起保留，不属于被丢弃的语法诊断。
    keep.lexer_cursor = end.lexer_cursor;
    keep.lexer_state = end.lexer_state;
    keep.lexer_mode = end.lexer_mode;
    keep.lexer_comments_len = end.lexer_comments_len;
    keep.tokens_len = end.tokens_len;
    keep.jsx_skipped_tokens_len = end.jsx_skipped_tokens_len;
    parser.rewind(keep);
}

const RecoveryTokens = struct {
    start: ?usize = null,

    fn init(parser: *Parser, recovering: bool) RecoveryTokens {
        if (!recovering or parser.jsx_recovery_log != .inactive) return .{};
        // 只在坏属性内复用公开 token 的提交与回退规则，避免重猜词法目标。
        const start = parser.tokens.items.len;
        parser.jsx_recovery_log = if (parser.options.tokens) .public else .private;
        if (parser.jsx_recovery_log == .private) {
            parser.collect_tokens = true;
            parser.lexer.setFastOpen(false);
        }
        return .{ .start = start };
    }

    fn deinit(self: RecoveryTokens, parser: *Parser) void {
        const start = self.start orelse return;
        if (parser.jsx_recovery_log == .private) {
            parser.tokens.shrinkRetainingCapacity(start);
            parser.collect_tokens = false;
            parser.lexer.setFastOpen(true);
        }
        parser.jsx_skipped_tokens.clearRetainingCapacity();
        parser.jsx_recovery_log = .inactive;
    }
};

fn skipJunkTemplate(parser: *Parser) Error!bool {
    const journal = RecoveryTokens.init(parser, true);
    defer journal.deinit(parser);
    parser.lexer.setMode(.normal);
    const head = RecoveryHead.init(parser);
    if (try literals.parseTemplateLiteral(parser, false) == null and
        !try recoverJsxEnd(parser, head, false, .template_tail)) return false;
    parser.lexer.setMode(.jsx_tag);
    // 模板解析读了一个普通模式的前瞻；只需重扫这个尚未消费的标记。
    return try parser.reScanCurrent() != null;
}

const RecoveryHead = struct {
    offset: u32,
    tokens: usize,
    skipped: usize,
    nodes: usize,

    fn init(parser: *const Parser) RecoveryHead {
        return .{
            .offset = parser.current_token.span.start,
            .tokens = parser.tokens.items.len,
            .skipped = parser.jsx_skipped_tokens.items.len,
            .nodes = parser.tree.nodes.len,
        };
    }
};

const Frame = enum { brace, substitution };

/// 失败的产生式可能已消费内层的 `{` 或 `${`；只补它留下的未闭合层级。
/// 后续表达式仍让正式语法决定除号、正则和模板的词法目标。
fn recoverJsxEnd(
    parser: *Parser,
    initial: RecoveryHead,
    valid: bool,
    comptime end: enum { right_brace, template_tail },
) Error!bool {
    var frames: std.ArrayList(Frame) = .empty;
    defer frames.deinit(parser.allocator());
    var failed: ?RecoveryHead = if (valid) null else initial;
    while (!parser.at(.eof) and parser.lexer.mode == .normal and
        parser.lexer.cursor == parser.current_token.span.end)
    {
        if (failed) |head| try recordUnfinishedFrames(parser, head, &frames);
        if (parser.at(.right_brace)) {
            switch (frames.getLastOrNull() orelse return end == .right_brace) {
                .brace => {
                    _ = frames.pop();
                    try parser.advance() orelse return false;
                },
                .substitution => {
                    const token = parser.lexer.reScanTemplateContinuation(parser.current_token.span.start) catch
                        return false;
                    const tail = token.tag == .template_tail;
                    try parser.advanceWithRescannedToken(token) orelse return false;
                    if (tail) {
                        _ = frames.pop();
                        if (frames.items.len == 0 and end == .template_tail) return true;
                    }
                },
            }
            failed = null;
            continue;
        }
        const head = RecoveryHead.init(parser);
        if (failed != null and failed.?.offset == head.offset) {
            // 这一个标记已被表达式拒绝；继续，不从同一点再试一次。
            try parser.advance() orelse return false;
            failed = null;
        } else {
            failed = if (try expressions.parseAssignment(parser) == null) head else null;
        }
    }
    return false;
}

fn recordUnfinishedFrames(parser: *Parser, head: RecoveryHead, frames: *std.ArrayList(Frame)) Error!void {
    const tokens = parser.tokens.items[head.tokens..];
    if (tokens.len == 0) return;
    var elements: std.ArrayList(ast.Span) = .empty;
    defer elements.deinit(parser.allocator());
    var i: usize = parser.tree.nodes.len;
    while (i > head.nodes) {
        i -= 1;
        const node: ast.NodeIndex = @fromBackingInt(@as(u32, @intCast(i)));
        const tree = &parser.tree;
        // 已完成的 JSX 子树不贡献未闭合层级，连它内部的 token 都不再遍历。
        // JSX 文本里的裸 `}` 也不是 JavaScript 的括号。
        switch (tree.data(node)) {
            .jsx_element => |element| {
                var first = tree.data(element.opening_element).jsx_opening_element.name;
                while (true) first = switch (tree.data(first)) {
                    .jsx_member_expression => |m| m.object,
                    .jsx_namespaced_name => |n| n.namespace,
                    else => break,
                };
                i = @backingInt(first);
            },
            .jsx_fragment => |fragment| i = @backingInt(fragment.opening_fragment),
            else => continue,
        }
        try elements.append(parser.allocator(), tree.span(node));
    }
    var skipped: []const Parser.JsxTokenRange = parser.jsx_skipped_tokens.items[head.skipped..];
    var start = head.tokens;
    while (elements.pop()) |span| {
        const before = parser.tokens.items[start..];
        const first = start + tokenAtOffset(before, span.start);
        try recordUnskippedFrames(parser, frames, start, first, &skipped);
        start = first + tokenAtOffset(parser.tokens.items[first..], span.end);
    }
    try recordUnskippedFrames(parser, frames, start, parser.tokens.items.len, &skipped);
}

fn recordUnskippedFrames(
    parser: *Parser,
    frames: *std.ArrayList(Frame),
    start: usize,
    end: usize,
    skipped: *[]const Parser.JsxTokenRange,
) Error!void {
    var next = start;
    while (skipped.*.len != 0 and skipped.*[0].start < end) {
        const range = skipped.*[0];
        if (range.start > next) try recordFrames(parser, frames, parser.tokens.items[next..range.start]);
        next = @max(next, range.end);
        if (next >= end) return;
        skipped.* = skipped.*[1..];
    }
    try recordFrames(parser, frames, parser.tokens.items[next..end]);
}

fn tokenAtOffset(tokens: []const ast.Token, offset: u32) usize {
    if (tokens.len == 0 or tokens[0].span.start >= offset) return 0;
    if (tokens[tokens.len - 1].span.start < offset) return tokens.len;
    var lo: usize = 1;
    var hi: usize = tokens.len - 1;
    // 从两端扩窗：相邻小子树按自身大小付费，内层很大时按外侧剩余标记付费。
    var step: usize = 1;
    while (step < tokens.len / 2) : (step *= 2) {
        const right = tokens.len - 1 - step;
        if (step >= right) break;
        if (tokens[step].span.start >= offset) {
            hi = step;
            break;
        }
        if (tokens[right].span.start < offset) {
            lo = right + 1;
            break;
        }
        lo = step + 1;
        hi = right;
    }
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (tokens[mid].span.start < offset) lo = mid + 1 else hi = mid;
    }
    return lo;
}

fn recordFrames(parser: *Parser, frames: *std.ArrayList(Frame), tokens: []const ast.Token) Error!void {
    for (tokens) |token| switch (token.tag) {
        .left_brace => try frames.append(parser.allocator(), .brace),
        .template_head => try frames.append(parser.allocator(), .substitution),
        .right_brace => if (frames.getLastOrNull() == .brace) {
            _ = frames.pop();
        },
        .template_tail => if (frames.getLastOrNull() == .substitution) {
            _ = frames.pop();
        },
        else => {},
    };
}

/// 值位的结局：读到值，或坏标记（已报过，属性作没有值）。
/// `null` 是值位解析不下去，调用方据此放弃整个元素 —— tsc 在这里也只是不填值位。
const AttributeValue = union(enum) {
    value: ast.NodeIndex,
    missing,
    discarded,
};

// https://react.github.io/jsx/#prod-JSXAttributeValue
fn parseJsxAttributeValue(parser: *Parser, recovering: bool) Error!?AttributeValue {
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
            const container = try readJsxBraces(parser, .attribute_value, recovering) orelse return null;
            return switch (container) {
                .node => |value| .{ .value = value },
                .discarded => .discarded,
            };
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
