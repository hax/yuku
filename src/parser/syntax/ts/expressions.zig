const std = @import("std");
const ast = @import("../../ast.zig");
const parser_module = @import("../../parser.zig");
const Parser = parser_module.Parser;
const Error = parser_module.Error;
const AwaitContext = parser_module.AwaitContext;
const Token = @import("../../token.zig").Token;
const TokenTag = @import("../../token.zig").TokenTag;
const Precedence = @import("../../token.zig").Precedence;

const expressions = @import("../expressions.zig");
const functions = @import("../functions.zig");
const grammar = @import("../../grammar.zig");
const literals = @import("../literals.zig");
const parenthesized = @import("../parenthesized.zig");
const types = @import("types.zig");

const ParseExpressionOptions = expressions.ParseExpressionOptions;

pub const Speculation = packed struct {
    rule: Rule,
    position: u32,
    context: parser_module.Context,
    ts_context: parser_module.TsContext,
    options: ParseExpressionOptions,
    is_async: bool = false,

    pub const Rule = enum(u2) { arrow, type_arguments, call_type_arguments, infer_constraint };

    pub fn at(parser: *const Parser, rule: Rule, options: ParseExpressionOptions) Speculation {
        return .{
            .rule = rule,
            .position = parser.current_token.span.start,
            .context = parser.context,
            .ts_context = parser.ts_context,
            .options = options,
        };
    }

    pub fn isRejected(self: Speculation, parser: *const Parser) bool {
        if (!parser.ts_rejected_speculations.contains(self)) return false;
        if (!self.is_async) if (parser.await_reads) |reads| {
            // 命中的试读没有再走语法读点；只把已经试过且同样被拒绝的语境算作等价。
            var contexts = reads.iterator();
            while (contexts.next()) |context| {
                if (context == AwaitContext.of(parser.context)) continue;
                var other = self;
                other.context = context.apply(other.context);
                if (!parser.ts_rejected_speculations.contains(other)) reads.remove(context);
            }
        };
        return true;
    }

    pub fn reject(self: Speculation, parser: *Parser) Error!void {
        try parser.ts_rejected_speculations.put(parser.allocator(), self, {});
    }
};

pub fn parseTypeAssertion(parser: *Parser) Error!?ast.NodeIndex {
    const start = try parser.take(.less_than) orelse return null;
    const type_annotation = try types.parseType(parser) orelse return null;
    if (!try parser.expect(
        .greater_than,
        "Expected '>' to close the type assertion",
        "Write a type assertion as '<Type>value'",
    )) return null;

    const expression = try expressions.parseExpression(parser, Precedence.Unary, .{}) orelse
        return null;
    return try parser.finishAt(start, expression, .{
        .ts_type_assertion = .{ .type_annotation = type_annotation, .expression = expression },
    });
}

pub fn parseAsOrSatisfiesExpression(parser: *Parser, left: ast.NodeIndex) Error!?ast.NodeIndex {
    const keyword = parser.current_token.tag;
    std.debug.assert(keyword == .as or keyword == .satisfies);
    try parser.advance() orelse return null;

    const annotation = try types.parseType(parser) orelse return null;
    const start = parser.tree.span(left).start;
    if (keyword == .as) return try parser.finishAt(start, annotation, .{
        .ts_as_expression = .{ .expression = left, .type_annotation = annotation },
    });
    return try parser.finishAt(start, annotation, .{
        .ts_satisfies_expression = .{ .expression = left, .type_annotation = annotation },
    });
}

pub fn parseNonNullExpression(parser: *Parser, left: ast.NodeIndex) Error!?ast.NodeIndex {
    _ = try parser.take(.logical_not) orelse return null;
    return try parser.finish(parser.tree.span(left).start, .{
        .ts_non_null_expression = .{ .expression = left },
    });
}

pub fn parseTypeArgumentedCallOrInstantiation(
    parser: *Parser,
    callee: ast.NodeIndex,
) Error!?ast.NodeIndex {
    const type_arguments = try tryParseTypeArgumentsInExpression(parser, false);
    if (type_arguments == .null) return null;

    switch (parser.current_token.tag) {
        .left_paren => {
            return expressions.parseCallExpression(parser, callee, false, type_arguments);
        },
        .no_substitution_template, .template_head => {
            return expressions.parseTaggedTemplateExpression(parser, callee, type_arguments);
        },
        else => {},
    }

    const node = try parser.finishAt(parser.tree.span(callee).start, type_arguments, .{
        .ts_instantiation_expression = .{
            .expression = callee,
            .type_arguments = type_arguments,
        },
    });
    if (parser.at(.dot)) try parser.report(
        parser.tree.span(node),
        "An instantiation expression cannot be followed by a property access.",
        .{ .help = "Wrap the instantiation expression in parentheses" },
    );
    return node;
}

// rewind so `<` can stay a relational compare
pub fn tryParseTypeArgumentsInExpression(parser: *Parser, call_only: bool) Error!ast.NodeIndex {
    if (!types.isAngleOpen(parser.current_token.tag)) return .null;

    const after = parser.peekAhead();
    if (!types.isStartOfType(after.tag) and after.tag != .greater_than) return .null;

    const rule: Speculation.Rule = if (call_only) .call_type_arguments else .type_arguments;
    const speculation: Speculation = .at(parser, rule, .{});
    if (speculation.isRejected(parser)) return .null;

    const cp = parser.checkpoint();
    const arguments = try types.parseTypeArgumentsInExpression(parser);
    const follows = if (call_only)
        parser.at(.left_paren)
    else
        canFollowTypeArgumentsInExpression(parser.current_token);
    if (arguments != .null and follows) return arguments;

    parser.rewind(cp);
    try speculation.reject(parser);
    return .null;
}

fn canFollowTypeArgumentsInExpression(token: Token) bool {
    const tag = token.tag;
    return switch (tag) {
        .left_paren, .no_substitution_template, .template_head => true,
        // favor relational parse for `a < b > -c`
        .less_than, .greater_than, .plus, .minus => false,
        .comma, .question, .as, .satisfies => true,
        else => token.hasLineTerminatorBefore() or
            tag.isBinaryOperator() or tag.isLogicalOperator() or tag.isAssignmentOperator() or
            !isStartOfExpression(tag),
    };
}

fn isStartOfExpression(tag: TokenTag) bool {
    return switch (tag) {
        .private_identifier,
        .string_literal,
        .no_substitution_template,
        .template_head,
        .regex_literal,
        .left_paren,
        .left_bracket,
        .left_brace,
        .increment,
        .decrement,
        .spread,
        .at,
        .slash,
        .slash_assign,
        .this,
        .super,
        .null_literal,
        .true,
        .false,
        .function,
        .class,
        .new,
        .import,
        => true,
        else => tag.isUnaryOperator() or tag.isNumericLiteral() or
            (tag.isIdentifierLike() and !tag.isUnconditionallyReserved()),
    };
}

pub const ArrowHead = enum { no, yes, maybe };

pub fn classifyArrowHead(parser: *Parser) ArrowHead {
    if (!parser.at(.left_paren)) return .no;

    var peek = parser.beginPeek();
    defer peek.end();

    const first = peek.next().tag;
    return switch (first) {
        .spread => .yes,
        .left_bracket, .left_brace => .maybe,
        .right_paren => switch (peek.next().tag) {
            .arrow, .colon => .yes,
            else => .no,
        },
        .this => if (peek.next().tag == .colon) .yes else .no,
        else => if (!first.isIdentifierLike()) .no else blk: {
            const after = peek.next();
            // a parameter-property modifier followed by a parameter start commits the
            // arrow head. `as` after a modifier keeps the binary-expression reading
            // (tsc does the same, parser.ts cites #44466); `satisfies` only commits
            // when a typed or optional parameter keeps it unambiguous.
            if (functions.isParameterPropertyModifierTag(first) and
                !after.hasLineTerminatorBefore())
            {
                if (after.tag == .satisfies) {
                    const third = peek.next();
                    if (third.tag == .colon or third.tag == .question) break :blk .yes;
                } else if (after.tag != .as and functions.canStartParameter(after.tag)) {
                    break :blk .yes;
                }
            }
            break :blk switch (after.tag) {
                .colon => .yes,
                .question => switch (peek.next().tag) {
                    .colon, .comma, .assign, .right_paren => .yes,
                    else => .no,
                },
                .comma, .assign, .right_paren => .maybe,
                else => .no,
            };
        },
    };
}

/// 试解析读没读下去只看真实解析错：`parse_error` 是「这一步读不出符号/结构」的事实，
/// 进 tsc 的 `parseDiagnostics`；`checker_grammar` 只说明读完了却违反某条规则
/// （参数表尾逗号、rest 带属性名），把这类规则当成失败会退回外侧读法并丢声明。
fn headReadFailed(parser: *const Parser, from: usize) bool {
    for (parser.diagnostics.items[from..]) |diagnostic| {
        if (diagnostic.parse_error) return true;
    }
    return false;
}

pub fn parseArrow(
    parser: *Parser,
    is_async: bool,
    arrow_start: u32,
    options: ParseExpressionOptions,
    speculative: bool,
) Error!?ast.NodeIndex {
    const head_start = parser.diagnostics.items.len;
    const outer = parser.functionContext();
    if (is_async) parser.setAwait(true);
    defer parser.leaveAwait(outer);

    const has_angle = types.isAngleOpen(parser.current_token.tag);
    const type_parameters = try types.parseTypeParameters(parser);
    if (has_angle and type_parameters == .null) return null;
    if (!parser.at(.left_paren)) return null;

    const params = try functions.parseFormalParameters(
        parser,
        .arrow_formal_parameters,
        false,
    ) orelse return null;
    return finishArrowFromParameters(parser, params, is_async, arrow_start, type_parameters, options, speculative, head_start);
}

fn finishArrowFromParameters(
    parser: *Parser,
    params: ast.NodeIndex,
    is_async: bool,
    arrow_start: u32,
    type_parameters: ast.NodeIndex,
    options: ParseExpressionOptions,
    speculative: bool,
    head_start: usize,
) Error!?ast.NodeIndex {
    const return_type: ast.NodeIndex = if (parser.tree.isTs() and parser.at(.colon))
        try types.parseReturnTypeAnnotation(parser) orelse return null
    else
        .null;
    // 有返回类型的试解析，`: T` 可能属于外层 conditional 的分隔符：只有头部真读成
    // 参数表加类型时箭头才算读下去，读不下去就把这段退回外层读法。
    if (speculative and return_type != .null and headReadFailed(parser, head_start)) return null;

    if (!parser.at(.arrow)) {
        return parser.failExpected("Expected '=>' after the arrow function parameters", .{});
    }
    if (parser.current_token.hasLineTerminatorBefore()) {
        try parenthesized.reportArrowLineTerminator(parser);
        return null;
    }
    return parenthesized.buildArrowFunction(
        parser,
        params,
        is_async,
        arrow_start,
        type_parameters,
        return_type,
        options,
    );
}

pub const ParenthesizedHead = union(enum) {
    failed,
    arrow_failed,
    cover: grammar.Bracketed,
    arrow: ast.NodeIndex,
};

pub fn readParenthesizedHead(
    parser: *Parser,
    arrow_start: u32,
    options: ParseExpressionOptions,
    classification: ArrowHead,
    is_async: bool,
) Error!ParenthesizedHead {
    std.debug.assert(classification != .no);
    const head_start = parser.diagnostics.items.len;
    const start = try parser.take(.left_paren) orelse return .failed;
    const items = parser.list();
    defer items.deinit();
    var end = start + 1;
    var comma: ?ast.Span = null;
    var cover_trailing: ?ast.Span = null;
    var rest_before = false;
    const speculative = classification == .maybe;

    while (!parser.at(.right_paren) and !parser.at(.eof)) {
        const slot = parser.checkpoint();
        const element_start = parser.current_token.span.start;
        const spread = try parser.eat(.spread) orelse return .failed;
        const token = parser.current_token;
        const tag = token.tag;
        const distinct = switch (tag) {
            .left_bracket, .left_brace => false,
            .await => parser.readAwait(.reserved),
            .yield => parser.context.yield,
            .this, .private_identifier, .at => true,
            else => !tag.isIdentifierLike() or tag.isUnconditionallyReserved() or
                functions.isParameterPropertyModifierStart(parser),
        };
        if (distinct) {
            // 修饰符、装饰器和上下文关键字不属于共同前缀，只试读本元素之后的内容。
            parser.rewind(slot);
            var edits: grammar.PatternEdits = .{};
            defer edits.deinit(parser);
            if (try functions.parseFormalParametersTail(parser, .arrow_formal_parameters, false, start, rest_before, true)) |tail| {
                const params = try functions.completeFormalParameters(parser, parser.tree.span(tail), items, comma, null, tail, &edits);
                if (try finishArrowFromParameters(
                    parser,
                    params,
                    is_async,
                    arrow_start,
                    .null,
                    options,
                    speculative,
                    head_start,
                )) |arrow| {
                    if (acceptsReturnType(parser, arrow, options, speculative)) return .{ .arrow = arrow };
                }
            }
            edits.undo(parser);
            parser.rewind(slot);
            return finishCover(parser, start, items, end, cover_trailing, .null);
        }
        const atom = if (tag == .left_brace or tag == .left_bracket)
            try functions.readParameterLiteral(parser) orelse return .failed
        else
            try literals.parseIdentifier(parser) orelse return .failed;
        var element = if (spread)
            try parser.finishAt(element_start, atom, .{ .spread_element = .{ .argument = atom } })
        else
            atom;

        if (parser.at(.colon) or (!spread and isOptionalParameterSuffix(parser))) {
            // 共同元素的子树不回退；根节点暂存，直到类型子节点读完才入树。
            const saved = functions.takeLastParameterNode(parser, element);
            const suffix = parser.checkpoint();
            const annotation = if (!is_async and parser.at(.question)) parser.peekAhead() else parser.current_token;
            var edits: grammar.PatternEdits = .{};
            defer edits.deinit(parser);
            var parameter_suffix = try functions.readParameterSuffix(parser, true, spread);
            element = try parser.tree.addNode(saved.data, saved.span);
            const recovered = blk: {
                if (parameter_suffix != null or is_async or (spread and comma == null) or
                    annotation.tag != .colon or !parser.at(.right_paren)) break :blk false;
                const next = parser.peekAhead();
                break :blk next.tag == .arrow and !next.hasLineTerminatorBefore();
            };
            // 在 `)=>` 处恢复形参表，保留后缀诊断和形参槽；首位 rest 沿用既有恢复。
            if (recovered) parameter_suffix = .{
                .optional_end = if (suffix.current_token.tag == .question) suffix.current_token.span.end else null,
            };
            if (parameter_suffix) |read| {
                const separator = parser.current_token.span;
                const more = try parser.eat(.comma) orelse return .failed;
                const first: functions.ReadParameter = .{
                    .element = element,
                    .suffix = read,
                    .separator = if (more) grammar.ParameterSeparator.comma(separator, parser.at(.right_paren)) else .none,
                };
                if (try functions.parseFormalParametersTail(
                    parser,
                    .arrow_formal_parameters,
                    false,
                    start,
                    rest_before or spread,
                    more,
                )) |tail| {
                    const params = try functions.completeFormalParameters(parser, parser.tree.span(tail), items, comma, first, tail, &edits);
                    if (try finishArrowFromParameters(
                        parser,
                        params,
                        is_async,
                        arrow_start,
                        .null,
                        options,
                        speculative,
                        head_start,
                    )) |arrow| {
                        if (acceptsReturnType(parser, arrow, options, speculative)) return .{ .arrow = arrow };
                    }
                }
                if (recovered) return .arrow_failed;
            } else if ((is_async or (!speculative and spread)) and parser.at(.right_paren)) {
                // 参数入口读失败也可在右括号结束参数表；实参不能丢掉这个槽。
                if (try functions.parseFormalParametersTail(parser, .arrow_formal_parameters, false, start, rest_before, false)) |tail| {
                    const params = try functions.completeFormalParameters(parser, parser.tree.span(tail), items, comma, null, tail, &edits);
                    if (try finishArrowFromParameters(
                        parser,
                        params,
                        is_async,
                        arrow_start,
                        .null,
                        options,
                        speculative,
                        head_start,
                    )) |arrow| {
                        if (acceptsReturnType(parser, arrow, options, speculative)) return .{ .arrow = arrow };
                    }
                }
            }
            edits.undo(parser);
            // 非 rest 的 `:` 不是 cover 元素分隔符。尚未消费的类型后缀
            // 已经读过，失败时只保留恢复前沿，不让 JSX 再下潜一次。
            if (options.jsx_recovery and speculative and !spread and
                suffix.current_token.tag == .colon and parser.current_token.span.start > suffix.current_token.span.start)
            {
                return failedAtTypedElement(parser, suffix);
            }
            parser.rewind(suffix);
            element = try parser.tree.addNode(saved.data, saved.span);
            if (!spread and parser.at(.question)) {
                element = try expressions.parseExpressionFrom(parser, atom, Precedence.Assignment, .{}) orelse
                    return .failed;
            }
            return finishCover(parser, start, items, end, cover_trailing, element);
        }

        if (parser.at(.assign) and !spread) {
            const value = (try functions.readParameterDefault(parser)).?;
            if (value == .null) {
                // 实参不能丢掉读失败的默认值；形参可在右括号上收住，再检查箭头。
                if (is_async and parser.at(.right_paren)) {
                    const next = parser.peekAhead();
                    if (next.tag == .colon or (next.tag == .arrow and !next.hasLineTerminatorBefore())) {
                        const tail = try functions.parseFormalParametersTail(parser, .arrow_formal_parameters, false, start, rest_before, false) orelse return .failed;
                        var edits: grammar.PatternEdits = .{};
                        defer edits.deinit(parser);
                        const params = try functions.completeFormalParameters(parser, parser.tree.span(tail), items, comma, null, tail, &edits);
                        if (try finishArrowFromParameters(parser, params, true, arrow_start, .null, options, speculative, head_start)) |arrow| {
                            if (acceptsReturnType(parser, arrow, options, speculative)) return .{ .arrow = arrow };
                        }
                        return .arrow_failed;
                    }
                }
                return .failed;
            }
            element = try parser.finishAt(element_start, value, .{ .assignment_expression = .{
                .left = atom,
                .right = value,
                .operator = .assign,
            } });
        } else if (!parser.at(.comma) and !parser.at(.right_paren)) {
            const prefix = if (tag == .async)
                try expressions.resumeAsyncFunctionOrArrow(parser, token, atom, Precedence.Assignment, .{}) orelse return .failed
            else
                atom;
            const expression = try expressions.parseExpressionFrom(parser, prefix, Precedence.Assignment, .{}) orelse
                return .failed;
            element = if (spread)
                try parser.finishAt(element_start, expression, .{ .spread_element = .{ .argument = expression } })
            else
                expression;
            return finishCover(parser, start, items, end, cover_trailing, element);
        }

        if (!parser.at(.comma) and !parser.at(.right_paren)) {
            return finishCover(parser, start, items, end, cover_trailing, element);
        }
        try items.append(element);
        rest_before = rest_before or spread;
        end = parser.tree.span(element).end;
        const separator = parser.current_token.span;
        comma = if (try parser.eat(.comma) orelse return .failed) separator else null;
        if (comma == null) break;
        cover_trailing = if (spread or parser.at(.right_paren)) comma else null;
    }

    if (!parser.at(.right_paren)) return finishCover(parser, start, items, end, cover_trailing, .null);
    const close_end = parser.current_token.span.end;
    try parser.advance() orelse return .failed;
    if (parser.at(.arrow)) {
        const line_break = parser.current_token.hasLineTerminatorBefore();
        if (!line_break or (!is_async and cover_trailing == null and canKeepLineBrokenArrow(parser, items))) {
            const params = try functions.completeFormalParameters(
                parser,
                .{ .start = start, .end = close_end },
                items,
                comma,
                null,
                .null,
                null,
            );
            if (line_break) try parenthesized.reportArrowLineTerminator(parser);
            return if (try parenthesized.buildArrowFunction(parser, params, is_async, arrow_start, .null, .null, options)) |arrow|
                .{ .arrow = arrow }
            else
                .arrow_failed;
        }
    }
    if (parser.at(.colon)) {
        const suffix = parser.checkpoint();
        var edits: grammar.PatternEdits = .{};
        defer edits.deinit(parser);
        const params = try functions.completeFormalParameters(
            parser,
            .{ .start = start, .end = close_end },
            items,
            comma,
            null,
            .null,
            &edits,
        );
        if (try finishArrowFromParameters(
            parser,
            params,
            is_async,
            arrow_start,
            .null,
            options,
            speculative,
            head_start,
        )) |arrow| {
            if (acceptsReturnType(parser, arrow, options, speculative)) return .{ .arrow = arrow };
        }
        edits.undo(parser);
        parser.rewind(suffix);
    }
    try finishCoverDefaults(parser, items, .null);
    return .{ .cover = .{
        .elements = try items.finish(),
        .start = start,
        .end = close_end,
        .trailing_comma = cover_trailing,
    } };
}

fn canKeepLineBrokenArrow(parser: *Parser, items: Parser.List) bool {
    @branchHint(.cold);
    // 只恢复共读出的普通名字。空表、rest 或需要重新解释的图案可能各有诊断；
    // 没有箭身起点时也留给原恢复路径，不能多报一次缺表达式。
    const elements = items.items();
    if (elements.len == 0) return false;
    for (elements) |element| {
        if (parser.tree.data(element) != .identifier_reference) return false;
    }
    return isStartOfExpression(parser.peekAhead().tag);
}

fn failedAtTypedElement(parser: *Parser, suffix: parser_module.Checkpoint) Error!ParenthesizedHead {
    // 诊断仍锚在表达式拒绝的分隔符；恢复接着使用真实的词法前沿。
    parser.diagnostics.shrinkRetainingCapacity(suffix.diagnostics_len);
    try grammar.reportParenthesizedSeparatorAt(parser, suffix.current_token);
    return .failed;
}

fn isOptionalParameterSuffix(parser: *Parser) bool {
    if (!parser.at(.question)) return false;
    return switch (parser.peekAhead().tag) {
        .colon, .comma, .assign, .right_paren => true,
        else => false,
    };
}

fn finishCover(
    parser: *Parser,
    start: u32,
    items: Parser.List,
    end: u32,
    trailing: ?ast.Span,
    first: ast.NodeIndex,
) Error!ParenthesizedHead {
    try finishCoverDefaults(parser, items, first);
    const cover = try grammar.resumeParenthesized(parser, start, items, end, trailing, first) orelse return .failed;
    return .{ .cover = cover };
}

fn finishCoverDefaults(parser: *Parser, items: Parser.List, first: ast.NodeIndex) Error!void {
    for (0..items.items().len) |i| try finishCoverDefault(parser, items.items()[i]);
    if (first != .null) try finishCoverDefault(parser, first);
}

fn finishCoverDefault(parser: *Parser, element: ast.NodeIndex) Error!void {
    const data = parser.tree.data(element);
    if (data == .assignment_expression and data.assignment_expression.operator == .assign) {
        const left = data.assignment_expression.left;
        switch (parser.tree.data(left)) {
            .array_expression, .object_expression => try grammar.expressionToPattern(parser, left, .assignable),
            else => {},
        }
    }
}

fn acceptsReturnType(parser: *const Parser, arrow: ast.NodeIndex, options: ParseExpressionOptions, speculative: bool) bool {
    return !speculative or options.allow_arrow_return_type or
        parser.tree.data(arrow).arrow_function_expression.return_type == .null or parser.at(.colon);
}

pub fn tryParseArrow(
    parser: *Parser,
    is_async: bool,
    arrow_start: u32,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    return switch (try tryReadArrow(parser, is_async, arrow_start, options, false)) {
        .arrow => |arrow| arrow,
        .arrow_failed => null,
        else => unreachable,
    };
}

// 试读不成立时回到调用或 JSX；已经共读的前缀保留实际语法前沿。
pub fn tryReadArrow(
    parser: *Parser,
    is_async: bool,
    arrow_start: u32,
    options: ParseExpressionOptions,
    share_cover: bool,
) Error!ParenthesizedHead {
    var speculation: Speculation = .at(parser, .arrow, options);
    speculation.is_async = is_async;
    if (is_async) {
        // async 形参及函数体不读外层的 Await 标志；重回调用语境时仍是同一次试读。
        speculation.context = AwaitContext.operator.apply(speculation.context);
    }
    if (speculation.isRejected(parser)) return .arrow_failed;

    const cp = parser.checkpoint();
    const head = if (share_cover) blk: {
        std.debug.assert(is_async and parser.at(.left_paren));
        break :blk try readAsyncRecoveryHead(parser, arrow_start, options);
    } else if (try parseArrow(parser, is_async, arrow_start, options, true)) |arrow| blk: {
        // 有返回类型的箭头后面还跟着 `:`，它可能就是外层 conditional 的分隔符。
        break :blk if (acceptsReturnType(parser, arrow, options, true))
            ParenthesizedHead{ .arrow = arrow }
        else
            .arrow_failed;
    } else .arrow_failed;
    if (head == .arrow) return head;
    try speculation.reject(parser);
    if (head == .arrow_failed) parser.rewind(cp);
    return head;
}

fn readAsyncRecoveryHead(parser: *Parser, start: u32, options: ParseExpressionOptions) Error!ParenthesizedHead {
    const outer = parser.functionContext();
    const ambient = AwaitContext.of(parser.context);
    var reads: AwaitContext.Set = .full;
    parser.setAwait(true);
    parser.await_reads = &reads;
    defer parser.leaveAwait(outer);
    const head = try readParenthesizedHead(parser, start, options, .maybe, true);
    if (head == .arrow or head == .arrow_failed) return head;
    if (!reads.contains(ambient)) return .arrow_failed;
    if (head == .cover and parser.at(.arrow) and !parser.current_token.hasLineTerminatorBefore()) return .arrow_failed;
    // 箭头自行确定语境；交给实参的读法才依赖于外层语境。
    if (outer.await_reads) |outer_reads| outer_reads.setIntersection(reads);
    return head;
}

// skip the checkpoint when jsx or a type assertion is likelier
pub fn tryParseGenericArrow(
    parser: *Parser,
    is_async: bool,
    arrow_start: u32,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    std.debug.assert(parser.at(.less_than));
    if (!parser.peekAhead().tag.isIdentifierLike()) return null;
    return tryParseArrow(parser, is_async, arrow_start, options);
}
