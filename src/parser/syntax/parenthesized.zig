const Parser = @import("../parser.zig").Parser;
const Error = @import("../parser.zig").Error;
const ast = @import("../ast.zig");
const Precedence = @import("../token.zig").Precedence;

const grammar = @import("../grammar.zig");
const functions = @import("functions.zig");
const expressions = @import("expressions.zig");
const dialect = @import("../dialect.zig");

const ParseExpressionOptions = expressions.ParseExpressionOptions;

pub fn coverToParenthesizedExpression(
    parser: *Parser,
    cover: grammar.Bracketed,
) Error!?ast.NodeIndex {
    const span = cover.span();
    const elements = parser.tree.extra(cover.elements);

    if (elements.len == 0) {
        try parser.report(
            span,
            "Empty parentheses are only allowed as arrow function parameters",
            .{ .help = "Add '=>' after ')' to make this an arrow function" },
        );
        parser.state.has_recovery_parens = true;
        // `()`：括号已写出且不是箭头头。用真实 ParenthesizedExpression 保留
        // 括号，expression 槽放 a1cd 同形的零宽空名占位；该占位不建引用。
        return try parser.tree.addNode(
            .{ .parenthesized_expression = .{
                .expression = try expressions.addMissingExpressionAt(parser, cover.end - 1),
            } },
            span,
        );
    }
    if (cover.has_trailing_comma) {
        // `(...a,)` 的 spread 不是“缺逗号右侧”；与旧版一致，仍报这里的
        // trailing-comma 诊断（无尾逗号的 spread 才走下面原有的 rest 诊断）。
        for (elements) |element| {
            if (parser.tree.data(element) == .spread_element) return parser.fail(
                span,
                "A parenthesized expression cannot have a trailing comma",
                .{ .help = "Remove the trailing comma, or add '=>' after ')' to make this an arrow" ++
                    " function" },
            );
        }
        try parser.report(
            span,
            "A parenthesized expression cannot have a trailing comma",
            .{ .help = "Remove the trailing comma, or add '=>' after ')' to make this an arrow" ++
                " function" },
        );
        parser.state.has_recovery_parens = true;
        // `(a,)`：逗号是真实的序列分隔符；补 `[a, 空占位]` 而不是丢掉逗号或
        // 退化成单元素序列。占位在 `)` 起点，binder 的既有 guard 不让它成为引用。
        // `elements` 借自 `tree.extra`；先取标量，之后 finish/addExtra 可重分配
        // backing array，不再读取该借用 slice。
        const sequence_start = parser.tree.span(elements[0]).start;
        const expressions_list = parser.list();
        defer expressions_list.deinit();
        for (elements) |element| try expressions_list.append(element);
        const missing = try expressions.addMissingExpressionAt(parser, cover.end - 1);
        try expressions_list.append(missing);
        const sequence_end = parser.tree.span(missing).end;
        const sequence_expressions = try expressions_list.finish();
        const sequence = try parser.tree.addNode(
            .{ .sequence_expression = .{ .expressions = sequence_expressions } },
            .{ .start = sequence_start, .end = sequence_end },
        );
        return try parser.tree.addNode(
            .{ .parenthesized_expression = .{ .expression = sequence } },
            span,
        );
    }
    for (elements) |element| {
        if (parser.tree.data(element) == .spread_element) return parser.fail(
            parser.tree.span(element),
            "A rest parameter is only allowed in arrow function parameters",
            .{ .help = "Add '=>' after ')' to make this an arrow function" },
        );
    }

    const expression = if (elements.len == 1) elements[0] else try parser.tree.addNode(
        .{ .sequence_expression = .{ .expressions = cover.elements } },
        .{
            .start = parser.tree.span(elements[0]).start,
            .end = parser.tree.span(elements[elements.len - 1]).end,
        },
    );
    return try parser.tree.addNode(
        .{ .parenthesized_expression = .{ .expression = expression } },
        span,
    );
}

// async and TypeScript arrows go through `parseArrow` instead
noinline fn recoverTrailingRestComma(
    parser: *Parser,
    cover: grammar.Bracketed,
    diagnostics_before: usize,
    cover_init_names_before: u32,
) ?ast.Span {
    const has_function_body_hook = comptime dialect.has(.function_body);
    if (parser.tree.isTs() or parser.in_speculative_parse or has_function_body_hook) return null;
    if (parser.current_token.tag != .arrow or
        parser.current_token.hasLineTerminatorBefore()) return null;
    if (parser.peekAhead().tag == .left_brace) return null;
    if (parser.diagnostics.items.len != diagnostics_before) return null;
    if (parser.state.cover_init_names != cover_init_names_before) return null;
    return .{
        .start = cover.trailing_comma_end - 1,
        .end = cover.trailing_comma_end,
    };
}

pub fn coverToArrowFunction(
    parser: *Parser,
    cover: grammar.Bracketed,
    arrow_start: u32,
    options: ParseExpressionOptions,
    diagnostics_before: usize,
    cover_init_names_before: u32,
) Error!?ast.NodeIndex {
    const items = parser.list();
    defer items.deinit();

    const elements = parser.tree.extra(cover.elements);
    var rest: ast.NodeIndex = .null;
    var rest_comma_span: ?ast.Span = null;
    for (elements, 0..) |element, i| {
        if (rest != .null) return parser.fail(
            parser.tree.span(rest),
            "A rest parameter must be last in a parameter list",
            .{ .help = "Move the rest parameter to the end" },
        );

        if (parser.tree.data(element) != .spread_element) {
            try items.append(try toFormalParameter(parser, element));
            continue;
        }

        try grammar.expressionToPattern(parser, element, .binding);
        rest = element;
        if (cover.has_trailing_comma) {
            // Only a committed JS-cover arrow outside every trial can recover.
            // The outer diagnostics/cover-init baselines prove that the only
            // header error is this final comma.
            if (i + 1 == elements.len and cover.trailing_comma_end != 0) {
                if (recoverTrailingRestComma(
                    parser,
                    cover,
                    diagnostics_before,
                    cover_init_names_before,
                )) |span| {
                    rest_comma_span = span;
                    continue;
                }
            }
            return parser.fail(
                parser.tree.span(element),
                "A rest parameter cannot have a trailing comma",
                .{ .help = "Remove the trailing comma" },
            );
        }
    }

    const params = try parser.tree.addNode(.{ .formal_parameters = .{
        .items = try items.finish(),
        .rest = rest,
        .kind = .arrow_formal_parameters,
    } }, cover.span());
    if (rest_comma_span) |span| try parser.report(
        span,
        "A rest parameter cannot have a trailing comma",
        .{ .help = "Remove the trailing comma" },
    );
    return buildArrowFunction(parser, params, false, arrow_start, .null, .null, options);
}

pub fn identifierToArrowFunction(
    parser: *Parser,
    id: ast.NodeIndex,
    is_async: bool,
    start: u32,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    const param = try toFormalParameter(parser, id);
    const params = try parser.tree.addNode(.{ .formal_parameters = .{
        .items = try parser.tree.addExtra(&.{param}),
        .rest = .null,
        .kind = .arrow_formal_parameters,
    } }, parser.tree.span(id));
    return buildArrowFunction(parser, params, is_async, start, .null, .null, options);
}

pub fn buildArrowFunction(
    parser: *Parser,
    params: ast.NodeIndex,
    is_async: bool,
    arrow_start: u32,
    type_parameters: ast.NodeIndex,
    return_type: ast.NodeIndex,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    try parser.advance() orelse return null;

    const outer = parser.enterFunction(is_async, false);
    defer parser.leaveFunction(outer);

    var body = try functions.parseFunctionBody(parser, .optional) orelse return null;
    const is_expression = body == .null;
    if (is_expression) {
        body = try expressions.parseExpression(parser, Precedence.Assignment, options) orelse
            return null;
    }

    return try parser.finishAt(arrow_start, body, .{ .arrow_function_expression = .{
        .expression = is_expression,
        .async = is_async,
        .params = params,
        .body = body,
        .type_parameters = type_parameters,
        .return_type = return_type,
    } });
}

fn toFormalParameter(parser: *Parser, expr: ast.NodeIndex) Error!ast.NodeIndex {
    try grammar.expressionToPattern(parser, expr, .binding);
    const span = parser.tree.span(expr);
    return parser.tree.addNode(.{ .formal_parameter = .{ .pattern = expr } }, span);
}
