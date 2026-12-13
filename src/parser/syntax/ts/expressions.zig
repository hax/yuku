const std = @import("std");
const ast = @import("../../ast.zig");
const parser_module = @import("../../parser.zig");
const Parser = parser_module.Parser;
const Error = parser_module.Error;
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
        return parser.ts_rejected_speculations.contains(self);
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
        "An instantiation expression cannot be followed by a property access",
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
    const saved_await = parser.context.await;
    const saved_await_operator = parser.context.await_operator;
    if (is_async) parser.context.await = true;
    if (is_async) parser.context.await_operator = true;
    defer parser.context.await = saved_await;
    defer parser.context.await_operator = saved_await_operator;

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
    if (parser.current_token.hasLineTerminatorBefore()) return parser.fail(
        parser.current_token.span,
        "Line terminator not permitted before arrow",
        .{ .help = "Move '=>' to the line of the parameters" },
    );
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
    cover: grammar.Bracketed,
    arrow: ast.NodeIndex,
};

pub fn readParenthesizedHead(
    parser: *Parser,
    arrow_start: u32,
    options: ParseExpressionOptions,
    classification: ArrowHead,
) Error!ParenthesizedHead {
    std.debug.assert(classification != .no);
    const head_start = parser.diagnostics.items.len;
    const start = try parser.take(.left_paren) orelse return .failed;
    const items = parser.list();
    defer items.deinit();
    var end = start + 1;
    var comma = false;
    var cover_trailing = false;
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
            .await => parser.context.await or parser.tree.isModule(),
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
                    false,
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
            // 只有 TS 后缀需要试读；共同的元素与默认值在 checkpoint 之前。
            const suffix = parser.checkpoint();
            var edits: grammar.PatternEdits = .{};
            defer edits.deinit(parser);
            if (try functions.readParameterSuffix(parser, true, spread)) |read| {
                const more = try parser.eat(.comma) orelse return .failed;
                const first: functions.ReadParameter = .{
                    .element = element,
                    .suffix = read,
                    .comma = more,
                    .trailing_comma = parser.at(.right_paren),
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
                        false,
                        arrow_start,
                        .null,
                        options,
                        speculative,
                        head_start,
                    )) |arrow| {
                        if (acceptsReturnType(parser, arrow, options, speculative)) return .{ .arrow = arrow };
                    }
                }
            } else if (!speculative and spread and parser.at(.right_paren)) {
                // 已承诺的参数表在 `...a: )` 保留类型错，继续读箭头与函数体。
                if (try functions.parseFormalParametersTail(parser, .arrow_formal_parameters, false, start, rest_before, false)) |tail| {
                    const params = try functions.completeFormalParameters(parser, parser.tree.span(tail), items, comma, null, tail, &edits);
                    if (try finishArrowFromParameters(
                        parser,
                        params,
                        false,
                        arrow_start,
                        .null,
                        options,
                        false,
                        head_start,
                    )) |arrow| return .{ .arrow = arrow };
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
            if (!spread and parser.at(.question)) {
                element = try expressions.parseExpressionFrom(parser, atom, Precedence.Assignment, .{}) orelse
                    return .failed;
            }
            return finishCover(parser, start, items, end, cover_trailing, element);
        }

        if (parser.at(.assign) and !spread) {
            const value = (try functions.readParameterDefault(parser)).?;
            if (value == .null) return .failed;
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
        comma = try parser.eat(.comma) orelse return .failed;
        if (!comma) break;
        cover_trailing = spread or parser.at(.right_paren);
    }

    if (!parser.at(.right_paren)) return finishCover(parser, start, items, end, cover_trailing, .null);
    const close_end = parser.current_token.span.end;
    try parser.advance() orelse return .failed;
    if (parser.at(.arrow) and !parser.current_token.hasLineTerminatorBefore()) {
        const params = try functions.completeFormalParameters(
            parser,
            .{ .start = start, .end = close_end },
            items,
            comma,
            null,
            .null,
            null,
        );
        return if (try parenthesized.buildArrowFunction(parser, params, false, arrow_start, .null, .null, options)) |arrow|
            .{ .arrow = arrow }
        else
            .failed;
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
            false,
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
        .has_trailing_comma = cover_trailing,
    } };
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
    trailing: bool,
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

// rewind on failure so a parenthesized expression, call, jsx, or `<T>` assertion can win
pub fn tryParseArrow(
    parser: *Parser,
    is_async: bool,
    arrow_start: u32,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    const speculation: Speculation = .at(parser, .arrow, options);
    if (speculation.isRejected(parser)) return null;

    const cp = parser.checkpoint();
    if (try parseArrow(parser, is_async, arrow_start, options, true)) |arrow| {
        // 有返回类型的箭头后面还跟着 `:`，它可能就是外层 conditional 的分隔符。
        // 这个判定 tsc 只看位置：上下文不允许返回类型时，箭头后面必须还留着那个
        // `:` 才算读对；头部有没有报错与它无关。
        const return_type = parser.tree.data(arrow).arrow_function_expression.return_type;
        if (options.allow_arrow_return_type or return_type == .null or parser.at(.colon)) {
            return arrow;
        }
    }

    parser.rewind(cp);
    try speculation.reject(parser);
    return null;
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
