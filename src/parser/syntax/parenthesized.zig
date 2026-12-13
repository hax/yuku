const Parser = @import("../parser.zig").Parser;
const Error = @import("../parser.zig").Error;
const ast = @import("../ast.zig");
const Precedence = @import("../token.zig").Precedence;

const grammar = @import("../grammar.zig");
const functions = @import("functions.zig");
const expressions = @import("expressions.zig");

const ParseExpressionOptions = expressions.ParseExpressionOptions;

pub fn coverToParenthesizedExpression(
    parser: *Parser,
    cover: grammar.Bracketed,
) Error!?ast.NodeIndex {
    const span = cover.span();
    const elements = parser.tree.extra(cover.elements);

    if (elements.len == 0) return parser.fail(
        span,
        "Empty parentheses are only allowed as arrow function parameters",
        // tsc 在同一位置报 parse 级的 1109
        .{ .help = "Add '=>' after ')' to make this an arrow function", .parse_error = true },
    );
    if (cover.has_trailing_comma) return parser.fail(
        span,
        "A parenthesized expression cannot have a trailing comma",
        // tsc 在同一位置报 parse 级的 1109
        .{
            .help = "Remove the trailing comma, or add '=>' after ')' to make this an arrow" ++
                " function",
            .parse_error = true,
        },
    );
    for (elements) |element| {
        if (parser.tree.data(element) == .spread_element) return parser.fail(
            parser.tree.span(element),
            "A rest parameter is only allowed in arrow function parameters",
            // tsc 报 parse 级的 1005（`'=>' expected`）
            .{ .help = "Add '=>' after ')' to make this an arrow function", .parse_error = true },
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
pub fn coverToArrowFunction(
    parser: *Parser,
    cover: grammar.Bracketed,
    arrow_start: u32,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    const items = parser.list();
    defer items.deinit();

    var rest: ast.NodeIndex = .null;
    var rest_reported = false;
    const elements = parser.tree.extra(cover.elements);
    for (elements, 0..) |element, i| {
        const had_rest = rest != .null;
        // 规则报完不中断：声明和绑定要留在树里，tsc 也只是记一条 grammar 错
        if (had_rest and !rest_reported) {
            try parser.report(
                parser.tree.span(rest),
                "A rest parameter must be last in a parameter list",
                // TS1014 走 checker 的 grammar 路径
                .{ .help = "Move the rest parameter to the end", .checker_grammar = true },
            );
            rest_reported = true;
        }

        if (parser.tree.data(element) != .spread_element) {
            try items.append(try toFormalParameter(parser, element));
            continue;
        }

        try grammar.expressionToPattern(parser, element, .binding);
        rest = element;
        // `cover.has_trailing_comma` 对 rest 之后的每个逗号都成立；只有它落在最后、
        // 且没有更早的 rest 时才是尾逗号，否则是上面那条「必须在最后」
        if (cover.has_trailing_comma and !had_rest and i + 1 == elements.len) {
            try parser.report(
                parser.tree.span(element),
                "A rest parameter cannot have a trailing comma",
                // TS1013 走 checker 的 grammar 路径
                .{ .help = "Remove the trailing comma", .checker_grammar = true },
            );
        }
    }

    const params = try parser.tree.addNode(.{ .formal_parameters = .{
        .items = try items.finish(),
        .rest = rest,
        .kind = .arrow_formal_parameters,
    } }, cover.span());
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
