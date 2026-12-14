// pratt parser for JavaScript expressions
// https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Operator_precedence
// https://tdop.github.io/
const std = @import("std");
const ast = @import("../ast.zig");
const Parser = @import("../parser.zig").Parser;
const Error = @import("../parser.zig").Error;
const Token = @import("../token.zig").Token;
const TokenTag = @import("../token.zig").TokenTag;
const Precedence = @import("../token.zig").Precedence;

const jsx = @import("jsx/root.zig");
const object = @import("object.zig");
const literals = @import("literals.zig");
const functions = @import("functions.zig");
const class = @import("class.zig");
const parenthesized = @import("parenthesized.zig");
const modules = @import("modules.zig");
const grammar = @import("../grammar.zig");
const static_semantics = @import("spec").static_semantics;
const ts = @import("ts/expressions.zig");
const ts_statements = @import("ts/statements.zig");
const ts_types = @import("ts/types.zig");
const dialect = @import("../dialect.zig");

pub const ParseExpressionOptions = packed struct {
    /// `[In]`
    allow_in: bool = true,
    allow_arrow_return_type: bool = true,
    jsx_recovery: bool = false,
};

/// `Expression[+In]`
pub inline fn parseFull(parser: *Parser) Error!?ast.NodeIndex {
    return parseExpression(parser, Precedence.Lowest, .{});
}

/// `AssignmentExpression[+In]`
pub inline fn parseAssignment(parser: *Parser) Error!?ast.NodeIndex {
    return parseExpression(parser, Precedence.Assignment, .{});
}

pub inline fn parseObjectPropertyValue(parser: *Parser, stopped_at_assignment: *bool) Error!?ast.NodeIndex {
    return readExpression(parser, {}, Precedence.Assignment, .{}, stopped_at_assignment);
}

pub inline fn parseSpreadOrAssignment(parser: *Parser) Error!?ast.NodeIndex {
    if (parser.at(.spread)) return parseSpreadElement(parser);
    return parseAssignment(parser);
}

pub inline fn parseExpression(
    parser: *Parser,
    min_precedence: u8,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    return parseExpressionFrom(parser, {}, min_precedence, options);
}

pub fn parseExpressionFrom(
    parser: *Parser,
    first: anytype,
    min_precedence: u8,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    return readExpression(parser, first, min_precedence, options, null);
}

fn readExpression(
    parser: *Parser,
    first: anytype,
    min_precedence: u8,
    options: ParseExpressionOptions,
    property_boundary: ?*bool,
) Error!?ast.NodeIndex {
    try parser.descend();
    defer parser.ascend();
    var left = if (@TypeOf(first) == void)
        try parsePrefix(parser, min_precedence, options) orelse return null
    else
        first;
    const is_ts = parser.tree.isTs();

    while (true) {
        if (comptime dialect.has(.operator)) {
            switch (try dialect.claim(.operator, parser, .{ left, min_precedence })) {
                .decline => {},
                .node => |node| {
                    left = node;
                    continue;
                },
                .failed => return null,
                .end => break,
            }
        }

        const current_token = parser.current_token;

        // `f<T>(x)` binds as a call before the precedence gate can read a relational `f < T`
        if (is_ts and ts_types.isAngleOpen(current_token.tag) and
            maxLeftPrecedence(parser.tree.data(left)) >= Precedence.Call)
        {
            if (try ts.parseTypeArgumentedCallOrInstantiation(parser, left)) |node| {
                left = node;
                continue;
            }
            // the attempt read past `<` and failed: the expression ends here rather
            // than dispatching the operator it no longer holds (yuku#22)
            if (parser.current_token.span.start != current_token.span.start) return null;
        }

        const infix_precedence = current_token.tag.precedence();
        if (infix_precedence < min_precedence or infix_precedence == 0) break;
        if (!isInfix(current_token, is_ts)) break;

        // `a++()` and `() => {}()` stop here and surface as a missing semicolon;
        // 选项把 `as` 当不存在时 `a?.b as any++` 仍是一个链写位，让后缀跟上去
        const assertion_postfix = isPostfixUpdate(current_token) and
            allowsOptionalChainWrite(parser, left);
        if (infix_precedence > maxLeftPrecedence(parser.tree.data(left)) and
            !assertion_postfix) break;

        if (current_token.tag == .in and !options.allow_in) break;

        const tag = current_token.tag;
        if (property_boundary) |stopped| {
            if (tag.isAssignmentOperator() and rejectsAssertionWrite(parser, left)) {
                stopped.* = true;
                break;
            }
        }
        left = try (if (tag == .dot)
            parseStaticMemberExpression(parser, left)
        else if (tag == .left_paren)
            parseCallExpression(parser, left, false, .null)
        else if (tag == .left_bracket)
            parseComputedMemberExpression(parser, left, false)
        else if (tag.isBinaryOperator())
            parseBinaryExpression(parser, infix_precedence, left, options)
        else if (tag.isLogicalOperator())
            parseLogicalExpression(parser, infix_precedence, left, options)
        else if (tag.isAssignmentOperator())
            parseAssignmentExpression(parser, infix_precedence, left, options)
        else
            parseInfix(parser, infix_precedence, left, options)) orelse return null;
    }

    return left;
}

inline fn isPostfixUpdate(token: Token) bool {
    return token.tag == .increment or token.tag == .decrement;
}

inline fn isInfix(token: Token, is_ts: bool) bool {
    return switch (token.tag) {
        .increment, .decrement, .as, .satisfies => !token.hasLineTerminatorBefore(),
        .logical_not => is_ts and !token.hasLineTerminatorBefore(),
        else => true,
    };
}

inline fn parsePrefix(
    parser: *Parser,
    precedence: u8,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    if (comptime dialect.has(.expression)) {
        if (try dialect.at(.expression, parser, .{})) |expression| return expression;
    }

    const tag = parser.current_token.tag;

    if (tag == .identifier) {
        @branchHint(.likely);
        return literals.parseIdentifier(parser);
    }
    if (tag.isNumericLiteral()) return literals.parseNumericLiteral(parser);

    if (tag == .increment or tag == .decrement) return parseUpdateExpression(parser, true, .null);
    if (tag.isUnaryOperator()) return parseUnaryExpression(parser);
    if (tag == .left_paren) return parseParenthesizedOrArrowFunction(parser, precedence, options);
    if (tag == .await) {
        if (parser.readAwait(.enabled)) return parseAwaitExpression(parser, false);
        if (!parser.current_token.isEscaped() and isUnambiguousAwaitOperand(parser)) {
            return parseAwaitExpression(parser, true);
        }
    }
    if (tag == .yield and parser.context.yield and precedence < Precedence.Additive) {
        return parseYieldExpression(parser, options);
    }
    if (tag == .new) return parseNewExpression(parser);
    if (tag == .import) return parseImportExpression(parser);
    if (tag == .async) return parseAsyncFunctionOrArrow(parser, precedence, options);

    if (tag == .less_than and parser.tree.isTs()) {
        const start = parser.current_token.span.start;
        if (precedence <= Precedence.Assignment) {
            if (try ts.tryParseGenericArrow(parser, false, start, options)) |arrow| {
                return arrow;
            }
        }
        if (!parser.tree.isJsx()) return ts.parseTypeAssertion(parser);
        return jsx.parseJsxExpression(parser);
    }

    return parsePrimaryExpression(parser, precedence);
}

fn parseInfix(
    parser: *Parser,
    precedence: u8,
    left: ast.NodeIndex,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    const token = parser.current_token;
    const tag = token.tag;
    const same_line = !token.hasLineTerminatorBefore();
    std.debug.assert(tag != .dot and tag != .left_paren and tag != .left_bracket);
    std.debug.assert(!tag.isBinaryOperator());
    std.debug.assert(!tag.isLogicalOperator());
    std.debug.assert(!tag.isAssignmentOperator());

    switch (tag) {
        .as, .satisfies => if (parser.tree.isTs()) {
            return ts.parseAsOrSatisfiesExpression(parser, left);
        },
        .logical_not => if (parser.tree.isTs() and same_line) {
            return ts.parseNonNullExpression(parser, left);
        },
        .arrow => {
            if (!same_line) {
                return parser.fail(token.span, "Line terminator not permitted before arrow.", .{
                    .help = "Move '=>' to the line of the parameters",
                });
            }
            const start = parser.tree.span(left).start;
            if (parser.tree.data(left) != .identifier_reference) return parser.fail(
                parser.tree.span(left),
                "Unexpected token '=>'",
                .{
                    .help = "An arrow function takes an identifier or a parenthesized" ++
                        " parameter list",
                    .parse_error = true,
                },
            );
            return parenthesized.identifierToArrowFunction(parser, left, false, start, options);
        },
        .increment, .decrement => return parseUpdateExpression(parser, false, left),
        .question => return parseConditionalExpression(parser, precedence, left, options),
        .comma => return parseSequenceExpression(parser, precedence, left, options),
        .template_head, .no_substitution_template => {
            return parseTaggedTemplateExpression(parser, left, .null);
        },
        .optional_chaining => return parseOptionalChain(parser, left),
        else => {},
    }

    return parser.fail(
        token.span,
        try parser.fmt("Unexpected token {s} after the expression", .{
            try parser.describeToken(token),
        }),
        .{
            .help = "Add an operator, or end the expression with ';'",
            .parse_error = true,
        },
    );
}

inline fn parsePrimaryExpression(parser: *Parser, precedence: u8) Error!?ast.NodeIndex {
    if (parser.current_token.tag.isNumericLiteral()) {
        return literals.parseNumericLiteral(parser);
    }

    if (parser.at(.less_than) and parser.tree.isJsx()) {
        const expression = try jsx.parseJsxExpression(parser) orelse return null;
        if (parser.tree.isTs()) {
            try parser.report(
                parser.tree.span(expression),
                "JSX expressions must be parenthesized in this position in TypeScript",
                .{ .help = "Wrap the JSX expression in parentheses" },
            );
        }
        return expression;
    }

    return switch (parser.current_token.tag) {
        .private_identifier => blk: {
            const node = try literals.parsePrivateIdentifier(parser) orelse break :blk null;
            if (!parser.at(.in) or precedence > Precedence.Relational) {
                try reportStrayPrivateIdentifier(parser, node);
            }
            break :blk node;
        },
        .string_literal => literals.parseStringLiteral(parser),
        .true, .false => literals.parseBooleanLiteral(parser),
        .null_literal => parser.leaf(.{ .null_literal = .{} }),
        .this => parser.leaf(.{ .this_expression = .{} }),
        .super => parseSuperExpression(parser),
        .slash, .slash_assign => literals.parseRegExpLiteral(parser),
        .template_head => literals.parseTemplateLiteral(parser, false),
        .no_substitution_template => literals.parseNoSubstitutionTemplate(parser, false),
        .left_bracket => parseArrayExpression(parser),
        .left_brace => object.parseObjectExpression(parser),
        .async => blk: {
            const async_token = parser.current_token;
            const async_id = try literals.parseIdentifier(parser) orelse break :blk null;
            if (parser.at(.function) and !parser.current_token.hasLineTerminatorBefore()) {
                break :blk try parseAsyncFunctionExpression(parser, &async_token);
            }
            break :blk async_id;
        },
        .function => functions.parseFunction(parser, .{ .is_expression = true }, null),
        .class => class.parseClass(parser, .{ .is_expression = true }, null),
        .at => class.parseDecoratedClass(parser, .{ .is_expression = true }),
        else => {
            if (parser.current_token.tag.isIdentifierLike()) {
                return literals.parseIdentifier(parser);
            }
            return parser.failExpected("Expected an expression", .{});
        },
    };
}

fn reportStrayPrivateIdentifier(parser: *Parser, node: ast.NodeIndex) Error!void {
    try parser.report(
        parser.tree.span(node),
        "Private identifiers are only allowed in class bodies and may only be used as part of a" ++
            " class member declaration, property access, or on the left-hand-side of an 'in'" ++
            " expression",
        .{ .help = "Use it as 'this.#name' or '#name in obj'" },
    );
}

fn parseParenthesizedExpression(parser: *Parser) Error!?ast.NodeIndex {
    const cover = try grammar.parseBracketed(parser, .parenthesized) orelse return null;
    return parenthesized.coverToParenthesizedExpression(parser, cover);
}

fn parseParenthesizedOrArrowFunction(
    parser: *Parser,
    precedence: u8,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    const start = parser.current_token.span.start;

    if (parser.tree.isTs() and precedence <= Precedence.Assignment) {
        const arrow_head = ts.classifyArrowHead(parser);
        if (arrow_head != .no) {
            const arrow_options: ParseExpressionOptions = if (arrow_head == .yes)
                .{ .allow_in = options.allow_in, .jsx_recovery = options.jsx_recovery }
            else
                options;
            switch (try ts.readParenthesizedHead(parser, start, arrow_options, arrow_head, false)) {
                .arrow => |arrow| return arrow,
                .cover => |cover| return finishParenthesizedOrArrow(parser, cover, start, precedence, options),
                .failed, .arrow_failed => return null,
            }
        }
    }

    const cover = try grammar.parseBracketed(parser, .parenthesized) orelse return null;
    return finishParenthesizedOrArrow(parser, cover, start, precedence, options);
}

fn finishParenthesizedOrArrow(
    parser: *Parser,
    cover: grammar.Bracketed,
    start: u32,
    precedence: u8,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    if (isArrowNext(parser, precedence)) {
        return parenthesized.coverToArrowFunction(parser, cover, start, options);
    }
    return parenthesized.coverToParenthesizedExpression(parser, cover);
}

fn parseAsyncFunctionExpression(parser: *Parser, async_token: *const Token) Error!?ast.NodeIndex {
    std.debug.assert(async_token.tag == .async);
    std.debug.assert(parser.at(.function) and !parser.current_token.hasLineTerminatorBefore());

    try parser.reportIfEscapedKeyword(async_token.*);
    return functions.parseFunction(
        parser,
        .{ .is_expression = true, .is_async = true },
        async_token.span.start,
    );
}

fn parseAsyncFunctionOrArrow(
    parser: *Parser,
    precedence: u8,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    const async_token = parser.current_token;
    const async_id = try literals.parseIdentifier(parser) orelse return null;
    return resumeAsyncFunctionOrArrow(parser, async_token, async_id, precedence, options);
}

pub fn resumeAsyncFunctionOrArrow(
    parser: *Parser,
    async_token: Token,
    async_id: ast.NodeIndex,
    precedence: u8,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    const start = async_token.span.start;
    if (parser.current_token.hasLineTerminatorBefore()) return async_id;

    const next = parser.current_token;

    if (next.tag == .function) return parseAsyncFunctionExpression(parser, &async_token);

    if (next.tag == .left_paren) {
        // an async head can still be a call, so even a sure arrow is only tried
        const arrow_head = ts.classifyArrowHead(parser);
        if (precedence <= Precedence.Assignment and arrow_head != .no) {
            const arrow_options: ParseExpressionOptions = if (arrow_head == .yes)
                .{ .allow_in = options.allow_in }
            else
                options;
            // a head opening with a parameter-property modifier can never be a call:
            // parse committed so the modifier recovery diagnostics survive. Rewind on
            // failure — the tokens are consumed and a bare parseCover here would read
            // the wrong token — and let the call reading below report instead.
            if (functions.headBeginsWithParameterPropertyModifier(parser)) {
                const cp = parser.checkpoint();
                if (try ts.parseArrow(parser, true, start, .{ .allow_in = options.allow_in }, false)) |arrow| {
                    try parser.reportIfEscapedKeyword(async_token);
                    return arrow;
                }
                parser.rewind(cp);
            } else {
                switch (try ts.tryReadArrow(parser, true, start, arrow_options, parser.jsx_recovery_head)) {
                    .arrow => |arrow| {
                        try parser.reportIfEscapedKeyword(async_token);
                        return arrow;
                    },
                    .cover => |cover| return finishAsyncCover(parser, cover, async_id, start),
                    .failed => return null,
                    .arrow_failed => {},
                }
            }
        }

        const head = parser.checkpoint();
        const cover = try grammar.parseBracketed(parser, .parenthesized) orelse return null;

        // the lookahead turned it down, so it is reparsed as an arrow to report why
        if (isArrowNext(parser, precedence)) {
            parser.rewind(head);
            try parser.reportIfEscapedKeyword(async_token);
            return ts.parseArrow(parser, true, start, .{ .allow_in = options.allow_in }, false);
        }

        return finishAsyncCover(parser, cover, async_id, start);
    }

    if (parser.tree.isTs() and next.tag == .less_than and precedence <= Precedence.Assignment) {
        if (try ts.tryParseGenericArrow(parser, true, start, options)) |arrow| {
            try parser.reportIfEscapedKeyword(async_token);
            return arrow;
        }
    }

    if (next.tag.isIdentifierLike() and precedence <= Precedence.Assignment) {
        const after_id = parser.peekAhead();
        if (after_id.tag == .arrow and !after_id.hasLineTerminatorBefore()) {
            try parser.reportIfEscapedKeyword(async_token);
            // tsc 的裸形参沿用外层语境；带括号的形参表才设置自己的 Await 标志。
            const id = try literals.parseIdentifier(parser) orelse return null;
            return parenthesized.identifierToArrowFunction(parser, id, true, start, options);
        }
    }

    return async_id;
}

fn finishAsyncCover(parser: *Parser, cover: grammar.Bracketed, callee: ast.NodeIndex, start: u32) Error!?ast.NodeIndex {
    return try parser.finish(start, .{ .call_expression = .{
        .callee = callee,
        .arguments = cover.elements,
        .optional = false,
    } });
}

inline fn isArrowNext(parser: *Parser, precedence: u8) bool {
    const token = parser.current_token;
    return token.tag == .arrow and !token.hasLineTerminatorBefore() and
        precedence <= Precedence.Assignment;
}

fn parseUnaryExpression(parser: *Parser) Error!?ast.NodeIndex {
    std.debug.assert(parser.current_token.tag.isUnaryOperator());
    const operator_token = parser.current_token;
    try parser.advance() orelse return null;

    const argument = try parseExpression(parser, Precedence.Unary, .{}) orelse return null;
    const span: ast.Span = .{
        .start = operator_token.span.start,
        .end = parser.tree.span(argument).end,
    };

    if (parser.at(.exponent)) {
        const operator = parser.spanText(operator_token.span);
        const space = if (std.ascii.isAlphabetic(operator[0])) " " else "";
        try parser.report(
            span,
            try parser.fmt(
                "A unary expression with the '{s}' operator is not allowed in the left-hand side" ++
                    " of an exponentiation expression",
                .{operator},
            ),
            .{
                .help = try parser.fmt(
                    "Add parentheses to make the precedence explicit, such as '({s}{s}x) ** y' or" ++
                        " '{s}{s}(x ** y)'",
                    .{ operator, space, operator, space },
                ),
                .parse_error = true,
            },
        );
    }

    return try parser.tree.addNode(.{ .unary_expression = .{
        .argument = argument,
        .operator = ast.UnaryOperator.fromToken(operator_token.tag),
    } }, span);
}

fn isUnambiguousAwaitOperand(parser: *Parser) bool {
    const next = parser.peekAhead();
    if (next.hasLineTerminatorBefore()) return false;
    // 有调用、下标、标签模板或合法中缀的读法时，`await` 仍是标识符。
    return switch (next.tag) {
        .as, .satisfies, .in, .instanceof => false,
        .this, .super, .true, .false, .null_literal, .new, .import, .function, .class, .typeof, .void, .delete, .string_literal => true,
        else => next.tag.isNumericLiteral() or
            (next.tag.isIdentifierLike() and !next.tag.isUnconditionallyReserved()),
    };
}

fn parseAwaitExpression(parser: *Parser, recover_placement: bool) Error!?ast.NodeIndex {
    const keyword = parser.current_token.span;
    const start = try parser.take(.await) orelse return null;
    const argument = try parseExpression(parser, Precedence.Unary, .{}) orelse return null;
    const span: ast.Span = .{ .start = start, .end = parser.tree.span(argument).end };

    if (recover_placement and !ts_statements.skipsEarlyErrors(parser)) {
        const nested = parser.context.nested_await_scope;
        try parser.report(
            keyword,
            if (nested)
                "'await' expressions are only allowed within async functions and at the top levels of modules."
            else
                "'await' expressions are only allowed at the top level of a file when that file is a module, " ++
                    "but this file has no imports or exports. Consider adding an empty 'export {}' to make this file a module.",
            .{ .code = if (nested) 1308 else 1375, .checker_grammar = true },
        );
    }

    if (parser.at(.exponent)) {
        try parser.report(
            span,
            "An 'await' expression is not allowed in the left-hand side of an exponentiation" ++
                " expression",
            .{
                .help = "Add parentheses to make the precedence explicit, such as" ++
                    " '(await x) ** y'",
                .parse_error = true,
            },
        );
    }

    return try parser.tree.addNode(.{ .await_expression = .{ .argument = argument } }, span);
}

fn parseYieldExpression(parser: *Parser, options: ParseExpressionOptions) Error!?ast.NodeIndex {
    const start = try parser.take(.yield) orelse return null;
    const delegate = !parser.current_token.hasLineTerminatorBefore() and
        (try parser.eat(.star) orelse return null);
    var end = parser.prev_token_end;

    var argument: ast.NodeIndex = .null;
    if (!parser.current_token.hasLineTerminatorBefore()) {
        switch (parser.current_token.tag) {
            .eof, .right_brace, .right_paren, .right_bracket, .colon, .comma, .semicolon => {},
            else => {
                // YieldExpression[?In]
                argument = try parseExpression(parser, Precedence.Assignment, options) orelse
                    return null;
                end = parser.tree.span(argument).end;
            },
        }
    }

    if (delegate and argument == .null) {
        return parser.failExpected("Expected an expression after 'yield*'", .{});
    }
    return try parser.tree.addNode(
        .{ .yield_expression = .{ .argument = argument, .delegate = delegate } },
        .{ .start = start, .end = end },
    );
}

/// `super` 能接的后缀只有这三种：缺后缀是「`super` 本身就是一个表达式节点」的事实，
/// 共享入口与 heritage 的恢复都按它判，不另写一套。
pub fn hasSuperSuffix(tag: TokenTag) bool {
    return tag == .left_paren or tag == .dot or tag == .left_bracket;
}

fn parseSuperExpression(parser: *Parser) Error!?ast.NodeIndex {
    const span = parser.current_token.span;
    _ = try parser.take(.super) orelse return null;
    if (!hasSuperSuffix(parser.current_token.tag)) return parser.fail(
        parser.current_token.span,
        "'super' must be followed by an argument list or member access.",
        .{
            .help = "Call it as 'super()', or access a member as 'super.name' or" ++
                " 'super[name]'",
            .parse_error = true,
        },
    );
    return try parser.tree.addNode(.{ .super = .{} }, span);
}

fn parseImportExpression(parser: *Parser) Error!?ast.NodeIndex {
    // `import` is a keyword here but stored as an IdentifierName, so reject escapes
    try parser.reportIfEscapedKeyword(parser.current_token);
    const name = try literals.parseIdentifierName(parser) orelse return null;

    switch (parser.current_token.tag) {
        .dot => try parser.advance() orelse return null,
        .left_paren => return modules.parseDynamicImport(parser, name, null),
        else => return parser.fail(
            parser.current_token.span,
            "This use of 'import' is invalid",
            .{
                .help = "Use 'import.meta', or call 'import()' with parentheses",
                .parse_error = true,
            },
        ),
    }

    switch (parser.current_token.tag) {
        inline .source, .@"defer" => |tag| {
            try parser.advance() orelse return null;
            const phase = @field(ast.ImportPhase, @tagName(tag));
            return modules.parseDynamicImport(parser, name, phase);
        },
        else => return parseMetaProperty(
            parser,
            name,
            "import",
            "meta",
            "Use 'import.meta', 'import.source()', or 'import.defer()'",
        ),
    }
}

fn parseMetaProperty(
    parser: *Parser,
    meta: ast.NodeIndex,
    comptime keyword: []const u8,
    comptime property_name: []const u8,
    help: []const u8,
) Error!?ast.NodeIndex {
    const token = parser.current_token;
    const is_name = token.tag.isIdentifierLike();
    const named = is_name and
        std.mem.eql(u8, parser.tree.string(try parser.identifierName(token)), property_name);
    if (named) {
        // 文法要求字面拼写；tsc 仍接受解码后的名字，不把这条记为 tsc 的解析错误。
        if (token.isEscaped()) try parser.report(
            token.span,
            "'" ++ keyword ++ "." ++ property_name ++ "' must not contain escaped characters",
            .{ .help = help },
        );
    } else {
        const message = try parser.fmt(
            "{s} is not a valid meta-property for keyword '" ++ keyword ++ "'",
            .{try parser.describeToken(token)},
        );
        if (!is_name) return parser.fail(token.span, message, .{ .help = help });

        // 只有 TS 的 checker 不进 with body；两种文件都给已有的解析错误让位。
        const is_ts = ts_statements.fileIsTs(parser);
        if (!is_ts or !ts_statements.skipsEarlyErrors(parser)) try parser.report(token.span, message, .{
            .code = if (is_ts) 17012 else 0,
            .layer = if (is_ts) .semantic else .syntax,
            .help = help,
            .checker_grammar = true,
        });
    }

    const property = try literals.parseIdentifierName(parser) orelse return null;
    return try parser.finishAt(parser.tree.span(meta).start, property, .{
        .meta_property = .{ .meta = meta, .property = property },
    });
}

fn parseNewExpression(parser: *Parser) Error!?ast.NodeIndex {
    try parser.descend();
    defer parser.ascend();
    std.debug.assert(parser.at(.new));
    const start = parser.current_token.span.start;
    try parser.reportIfEscapedKeyword(parser.current_token);
    const new = try literals.parseIdentifierName(parser) orelse return null;

    if (try parser.eat(.dot) orelse return null) {
        return parseMetaProperty(parser, new, "new", "target", "Use 'new.target'");
    }

    var callee: ast.NodeIndex = switch (parser.current_token.tag) {
        .left_paren => try parseParenthesizedExpression(parser) orelse return null,
        .new => try parseNewExpression(parser) orelse return null,
        else => try parsePrimaryExpression(parser, Precedence.New) orelse return null,
    };

    var type_arguments: ast.NodeIndex = .null;

    while (true) {
        // committed type arguments end the callee, unless a tagged template takes them
        if (type_arguments != .null and
            !parser.at(.template_head) and !parser.at(.no_substitution_template))
        {
            break;
        }

        callee = switch (parser.current_token.tag) {
            .dot => try parseStaticMemberExpression(parser, callee) orelse return null,
            .left_bracket => try parseComputedMemberExpression(parser, callee, false) orelse
                return null,
            .template_head, .no_substitution_template => blk: {
                const tagged = try parseTaggedTemplateExpression(
                    parser,
                    callee,
                    type_arguments,
                ) orelse return null;
                type_arguments = .null;
                break :blk tagged;
            },
            // `new (a?.b)!()` is NewExpression(TSNonNull(a?.b), ()), the `!` binds to the callee
            .logical_not => if (parser.tree.isTs() and
                !parser.current_token.hasLineTerminatorBefore())
                try ts.parseNonNullExpression(parser, callee) orelse return null
            else
                break,
            .optional_chaining => return parser.fail(
                parser.current_token.span,
                "Optional chaining is not allowed in a 'new' expression",
                .{ .help = "Use '.' instead of '?.'", .parse_error = true },
            ),
            .less_than, .left_shift => blk: {
                if (!parser.tree.isTs()) break;
                type_arguments = try ts.tryParseTypeArgumentsInExpression(parser, false);
                if (type_arguments == .null) break;
                break :blk callee;
            },
            else => break,
        };
    }

    if (parser.tree.data(callee) == .super) {
        return parser.fail(
            parser.tree.span(callee),
            "'super' cannot be the target of a 'new' expression",
            .{ .help = "Call 'super()' instead" },
        );
    }

    var end = parser.tree.span(if (type_arguments != .null) type_arguments else callee).end;
    var arguments: ast.IndexRange = .empty;
    if (parser.at(.left_paren)) {
        arguments = try parseArguments(
            parser,
            "Expected ')' to close the constructor arguments",
        ) orelse return null;
        end = parser.prev_token_end;
    }

    return try parser.tree.addNode(.{ .new_expression = .{
        .callee = callee,
        .arguments = arguments,
        .type_arguments = type_arguments,
    } }, .{ .start = start, .end = end });
}

fn parseUpdateExpression(parser: *Parser, prefix: bool, left: ast.NodeIndex) Error!?ast.NodeIndex {
    const operator_token = parser.current_token;
    try parser.advance() orelse return null;

    const argument = if (prefix)
        try parseExpression(parser, Precedence.Unary, .{}) orelse return null
    else
        left;
    const argument_span = parser.tree.span(argument);
    const unwrapped = static_semantics.unwrapParens(&parser.tree, argument);

    // `with` 的 body 里 binder 不跑，TS2777 与同一条操作数规则在那里都不报（tsc
    // 7.1.0-beta 实测：前后缀自增自减、括号与断言包着的目标、body 里的函数与 block、
    // 嵌套 `with` 都只剩 1101）
    if (!ts_statements.skipsEarlyErrors(parser) and
        !isSimpleAssignmentTarget(parser, unwrapped))
    {
        const optional_chain = isOptionalChainOperand(parser, unwrapped);
        if (!allowsOptionalChainWrite(parser, unwrapped)) {
            try parser.report(
                argument_span,
                if (optional_chain)
                    "The operand of an increment or decrement operator may not be an" ++
                        " optional property access."
                else
                    "The operand of an increment or decrement operator must be a variable or a" ++
                        " property access.",
                .{},
            );
        }
    }

    const span: ast.Span = if (prefix)
        .{ .start = operator_token.span.start, .end = argument_span.end }
    else
        .{ .start = argument_span.start, .end = operator_token.span.end };

    // Keep the node after reporting: tsc parses both shapes and its checker adds
    // the operand-type diagnostics, so callers can run the same checks, and
    // dropping the node would let error recovery swallow the statements that
    // follow.
    return try parser.tree.addNode(.{ .update_expression = .{
        .argument = unwrapped,
        .operator = ast.UpdateOperator.fromToken(operator_token.tag),
        .prefix = prefix,
    } }, span);
}

/// Whether the update operand's outermost expression is an optional chain, looking
/// through parentheses and the transparent TypeScript assertion wrappers the same
/// way `isSimpleAssignmentTarget` does.
pub fn isOptionalChainOperand(parser: *Parser, index: ast.NodeIndex) bool {
    var cur = static_semantics.unwrapParens(&parser.tree, index);
    while (true) {
        switch (parser.tree.data(cur)) {
            .ts_non_null_expression => |wrapper| cur = wrapper.expression,
            .ts_as_expression => |wrapper| cur = wrapper.expression,
            .ts_satisfies_expression => |wrapper| cur = wrapper.expression,
            .ts_type_assertion => |wrapper| cur = wrapper.expression,
            else => return parser.tree.data(cur) == .chain_expression,
        }
        cur = static_semantics.unwrapParens(&parser.tree, cur);
    }
}

/// 顶层是不是一颗没加括号的 `as` / `satisfies` / `<T>` 断言。tsc 在语法层就不让它当
/// 赋值目标，`x as T = v` 连普通 `x` 都是 "';' expected."。
fn isAssertionWriteTarget(parser: *Parser, index: ast.NodeIndex) bool {
    return switch (parser.tree.data(index)) {
        .ts_as_expression, .ts_satisfies_expression, .ts_type_assertion => true,
        else => false,
    };
}

fn rejectsAssertionWrite(parser: *Parser, index: ast.NodeIndex) bool {
    return isAssertionWriteTarget(parser, index) and !allowsOptionalChainWrite(parser, index);
}

/// Whether the fork-only option accepts an optional chain in a write position,
/// which JavaScript rejects today: `a?.b = v`, `a?.b++`. `as`, `satisfies`,
/// parentheses and `!` do not change whether the target is an optional chain,
/// so `a?.b as any = v` is the same write as `a?.b = v`.
fn allowsOptionalChainWrite(parser: *Parser, index: ast.NodeIndex) bool {
    return parser.options.allow_optional_chaining_assignment and isOptionalChainOperand(parser, index);
}

fn parseBinaryExpression(
    parser: *Parser,
    precedence: u8,
    left: ast.NodeIndex,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    const operator = ast.BinaryOperator.fromToken(parser.current_token.tag);
    try parser.advance() orelse return null;

    // `**` is right associative
    const next_precedence = if (operator == .exponent) precedence else precedence + 1;

    const right = try parseExpression(parser, next_precedence, options) orelse return null;
    if (parser.tree.data(right) == .private_identifier) {
        try reportStrayPrivateIdentifier(parser, right);
    }

    return try parser.finishAt(parser.tree.span(left).start, right, .{
        .binary_expression = .{ .left = left, .right = right, .operator = operator },
    });
}

fn parseLogicalExpression(
    parser: *Parser,
    precedence: u8,
    left: ast.NodeIndex,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    const operator = ast.LogicalOperator.fromToken(parser.current_token.tag);
    try parser.advance() orelse return null;

    const right = try parseExpression(parser, precedence + 1, options) orelse return null;
    const span: ast.Span = .{
        .start = parser.tree.span(left).start,
        .end = parser.tree.span(right).end,
    };

    const left_data = parser.tree.data(left);
    const nested = if (left_data == .logical_expression) left_data else parser.tree.data(right);
    if (nested == .logical_expression) {
        const is_nullish = operator == .nullish_coalescing;
        const nested_operator = nested.logical_expression.operator;
        if (is_nullish != (nested_operator == .nullish_coalescing)) {
            const first, const second = if (left_data == .logical_expression)
                .{ nested_operator, operator }
            else
                .{ operator, nested_operator };
            return parser.fail(
                span,
                try parser.fmt(
                    "'{s}' and '{s}' operations cannot be mixed without parentheses.",
                    .{ first.toString(), second.toString() },
                ),
                .{ .help = "Wrap one of the operations in parentheses" },
            );
        }
    }

    return try parser.tree.addNode(
        .{ .logical_expression = .{ .left = left, .right = right, .operator = operator } },
        span,
    );
}

fn parseSequenceExpression(
    parser: *Parser,
    precedence: u8,
    left: ast.NodeIndex,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    const expressions = parser.list();
    defer expressions.deinit();
    try expressions.append(left);
    var last = left;

    while (try parser.eat(.comma) orelse return null) {
        last = try parseExpression(parser, precedence + 1, options) orelse return null;
        try expressions.append(last);
    }

    return try parser.finishAt(parser.tree.span(left).start, last, .{
        .sequence_expression = .{ .expressions = try expressions.finish() },
    });
}

fn parseAssignmentExpression(
    parser: *Parser,
    precedence: u8,
    left: ast.NodeIndex,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    const operator = ast.AssignmentOperator.fromToken(parser.current_token.tag);
    const left_span = parser.tree.span(left);
    var target = left;

    if (isAssertionWriteTarget(parser, left)) {
        // 选项把 `as` 当不存在，放行链写时这条不该冒出来；默认模式下 tsc 在赋值符上
        // 报 "';' expected."
        if (rejectsAssertionWrite(parser, left)) {
            try parser.report(
                parser.current_token.span,
                "';' expected.",
                .{
                    .code = 1005,
                    .help = "A cast is not an assignment target; parenthesize the whole target",
                    // tsc 在赋值符上报的是 parse 级 "';' expected."，同文件的 grammar
                    // 规则要让位；binder 那条「必须是变量或属性访问」不在这里
                    .parse_error = true,
                },
            );
        }
        target = static_semantics.unwrapParens(&parser.tree, left);
    } else if (operator == .assign) {
        if (allowsOptionalChainWrite(parser, left)) {
            // an optional chain needs no pattern conversion, so the fork-only
            // option takes it straight as the target
            target = static_semantics.unwrapParens(&parser.tree, left);
        } else try grammar.expressionToPattern(parser, left, .assignable);
    } else if (isSimpleAssignmentTarget(parser, left) or
        allowsOptionalChainWrite(parser, left))
    {
        // mirror the paren-stripping that pattern conversion does for `=`
        target = static_semantics.unwrapParens(&parser.tree, left);
    } else {
        @branchHint(.unlikely);

        // 赋值符左边不是 `LeftHandSideExpression` 时 tsc 的 parser 根本不读这个赋值符，
        // 在操作符上报 parse 级的 "';' expected."；binder 那条「必须是变量或属性访问」
        // 只留给左值形态的非法目标（`f() += 1`、`1 += 1`、括号包住的组合）。
        const non_lhs_left = !isLeftHandSideExpression(parser.tree.data(left)) and
            parser.prev_token_end == left_span.end;
        // `with` 的 body 里 binder 不跑，TS2779 与同一条赋值目标规则都不报；parse 错
        // 是 parser 自己的规则，body 里照报
        if (non_lhs_left or !ts_statements.skipsEarlyErrors(parser)) {
            const chain = isOptionalChainOperand(parser, left);
            try parser.report(
                left_span,
                if (chain)
                    "The left-hand side of an assignment expression may not be an optional" ++
                        " property access."
                else
                    "The left-hand side of an assignment expression must be a variable or a" ++
                        " property access.",
                .{
                    .code = if (chain) ts_statements.codes.optional_chain_write else 0,
                    .parse_error = non_lhs_left,
                },
            );
        }
    }

    try parser.advance() orelse return null;

    // a paren stripped in the rhs must not displace the lhs target record, `[(a) = ((b) = c)]`
    const saved_stripped_paren = parser.state.stripped_paren;
    const right = try parseExpression(parser, precedence, options) orelse return null;
    parser.state.stripped_paren = saved_stripped_paren;

    return try parser.finishAt(left_span.start, right, .{
        .assignment_expression = .{ .left = target, .right = right, .operator = operator },
    });
}

fn parseConditionalExpression(
    parser: *Parser,
    precedence: u8,
    @"test": ast.NodeIndex,
    options: ParseExpressionOptions,
) Error!?ast.NodeIndex {
    const start = parser.tree.span(@"test").start;
    try parser.advance() orelse return null;

    // the consequent is AssignmentExpression[+In]
    const consequent = try parseExpression(
        parser,
        precedence,
        .{ .allow_arrow_return_type = false },
    ) orelse return null;

    if (!try parser.expect(
        .colon,
        "Expected ':' in the conditional expression",
        "Separate the two branches with ':'",
    )) return null;

    // the alternate is AssignmentExpression[?In] and right associative
    const alternate = try parseExpression(parser, precedence, options) orelse return null;

    return try parser.finishAt(start, alternate, .{ .conditional_expression = .{
        .@"test" = @"test",
        .consequent = consequent,
        .alternate = alternate,
    } });
}

pub fn isSimpleAssignmentTarget(parser: *Parser, index: ast.NodeIndex) bool {
    return switch (parser.tree.data(index)) {
        .identifier_reference, .binding_identifier => true,
        .member_expression => |member| !member.optional,
        inline .parenthesized_expression,
        .ts_non_null_expression,
        .ts_as_expression,
        .ts_satisfies_expression,
        .ts_type_assertion,
        => |wrapper| isSimpleAssignmentTarget(parser, wrapper.expression),
        else => false,
    };
}

pub fn parseArrayExpression(parser: *Parser) Error!?ast.NodeIndex {
    const array = try grammar.parseBracketed(parser, .array) orelse return null;
    return try parser.finish(array.start, .{ .array_expression = .{ .elements = array.elements } });
}

inline fn parseStaticMemberExpression(
    parser: *Parser,
    object_node: ast.NodeIndex,
) Error!?ast.NodeIndex {
    _ = try parser.take(.dot) orelse return null;
    return parseMemberProperty(parser, object_node, false);
}

inline fn parseMemberProperty(
    parser: *Parser,
    object_node: ast.NodeIndex,
    optional: bool,
) Error!?ast.NodeIndex {
    const token = parser.current_token;

    const property = if (token.tag.isIdentifierLike()) name: {
        try parser.advanceWithoutEscapeCheck() orelse return null;
        break :name try literals.addIdentifierName(parser, token);
    } else try parsePrivateMemberProperty(parser) orelse return null;

    return try parser.finishAt(parser.tree.span(object_node).start, property, .{
        .member_expression = .{
            .object = object_node,
            .property = property,
            .computed = false,
            .optional = optional,
        },
    });
}

fn parsePrivateMemberProperty(parser: *Parser) Error!?ast.NodeIndex {
    if (parser.at(.private_identifier)) return literals.parsePrivateIdentifier(parser);
    return parser.failExpected(
        "Expected a property name after '.'",
        .{ .help = "Use an identifier or a private name such as '#name'" },
    );
}

fn parseComputedMemberExpression(
    parser: *Parser,
    object_node: ast.NodeIndex,
    optional: bool,
) Error!?ast.NodeIndex {
    const open_bracket = parser.current_token.span;
    _ = try parser.take(.left_bracket) orelse return null;

    const property = try parseFull(parser) orelse return null;

    if (!parser.at(.right_bracket)) {
        return parser.failExpected("Expected ']' to close the element access", .{
            .label = .{ .span = open_bracket, .message = "opened here" },
        });
    }
    try parser.advance() orelse return null;

    return try parser.finish(parser.tree.span(object_node).start, .{ .member_expression = .{
        .object = object_node,
        .property = property,
        .computed = true,
        .optional = optional,
    } });
}

pub fn parseCallExpression(
    parser: *Parser,
    callee_node: ast.NodeIndex,
    optional: bool,
    type_arguments: ast.NodeIndex,
) Error!?ast.NodeIndex {
    const arguments = try parseArguments(parser, "Expected ')' to close the call arguments") orelse
        return null;

    return try parser.finish(parser.tree.span(callee_node).start, .{ .call_expression = .{
        .callee = callee_node,
        .arguments = arguments,
        .optional = optional,
        .type_arguments = type_arguments,
    } });
}

fn parseArguments(parser: *Parser, comptime message: []const u8) Error!?ast.IndexRange {
    const open_paren = parser.current_token.span;
    _ = try parser.take(.left_paren) orelse return null;

    const list = parser.list();
    defer list.deinit();
    while (!parser.at(.right_paren) and !parser.at(.eof)) {
        try list.append(try parseSpreadOrAssignment(parser) orelse return null);
        if (!(try parser.eat(.comma) orelse return null)) break;
    }
    const arguments = try list.finish();

    if (!parser.at(.right_paren)) {
        try parser.reportExpected(message, .{
            .help = "Separate the arguments with ','",
            .label = .{ .span = open_paren, .message = "opened here" },
        });
        return null;
    }
    try parser.advance() orelse return null;
    return arguments;
}

pub fn parseSpreadElement(parser: *Parser) Error!?ast.NodeIndex {
    const start = try parser.take(.spread) orelse return null;
    const argument = try parseAssignment(parser) orelse return null;
    return try parser.finishAt(start, argument, .{ .spread_element = .{ .argument = argument } });
}

pub fn parseTaggedTemplateExpression(
    parser: *Parser,
    tag_node: ast.NodeIndex,
    type_arguments: ast.NodeIndex,
) Error!?ast.NodeIndex {
    const start = parser.tree.span(tag_node).start;

    const quasi = if (parser.at(.no_substitution_template))
        try literals.parseNoSubstitutionTemplate(parser, true) orelse return null
    else
        try literals.parseTemplateLiteral(parser, true) orelse return null;

    return try parser.finishAt(start, quasi, .{ .tagged_template_expression = .{
        .tag = tag_node,
        .quasi = quasi,
        .type_arguments = type_arguments,
    } });
}

fn parseOptionalChain(parser: *Parser, left: ast.NodeIndex) Error!?ast.NodeIndex {
    const is_ts = parser.tree.isTs();
    const chain_start = parser.tree.span(left).start;
    try parser.advance() orelse return null;

    var expr = try parseOptionalChainElement(parser, left) orelse return null;

    while (true) {
        switch (parser.current_token.tag) {
            .dot => expr = try parseStaticMemberExpression(parser, expr) orelse return null,
            .left_bracket => expr = try parseComputedMemberExpression(parser, expr, false) orelse
                return null,
            .left_paren => expr = try parseCallExpression(parser, expr, false, .null) orelse
                return null,
            .optional_chaining => {
                try parser.advance() orelse return null;
                expr = try parseOptionalChainElement(parser, expr) orelse return null;
            },
            // `m?.[0]!` is ChainExpression(TSNonNullExpression(m?.[0]))
            .logical_not => {
                if (!is_ts or parser.current_token.hasLineTerminatorBefore()) break;
                expr = try ts.parseNonNullExpression(parser, expr) orelse return null;
            },
            // a generic call stays in the chain, bare type arguments close it
            .less_than, .left_shift => {
                if (!is_ts) break;
                const type_arguments = try ts.tryParseTypeArgumentsInExpression(parser, true);
                if (type_arguments == .null) break;
                expr = try parseCallExpression(parser, expr, false, type_arguments) orelse
                    return null;
            },
            .template_head, .no_substitution_template => {
                try parser.report(
                    parser.current_token.span,
                    "Tagged template expressions are not permitted in an optional chain.",
                    .{ .help = "Wrap the optional chain in parentheses" },
                );
                break;
            },
            else => break,
        }
    }

    return try parser.finishAt(chain_start, expr, .{ .chain_expression = .{ .expression = expr } });
}

// caller already consumed the `?.`
fn parseOptionalChainElement(parser: *Parser, object_node: ast.NodeIndex) Error!?ast.NodeIndex {
    const tag = parser.current_token.tag;

    if (tag.isIdentifierLike() or tag == .private_identifier) {
        return parseMemberProperty(parser, object_node, true);
    }

    // only a generic call follows `?.` directly, `a?.<T>` alone or before a template rewinds
    if (parser.tree.isTs() and ts_types.isAngleOpen(tag)) {
        const type_arguments = try ts.tryParseTypeArgumentsInExpression(parser, true);
        if (type_arguments != .null) {
            return parseCallExpression(parser, object_node, true, type_arguments);
        }
    }

    return switch (tag) {
        .left_bracket => parseComputedMemberExpression(parser, object_node, true),
        .left_paren => parseCallExpression(parser, object_node, true, .null),
        .template_head, .no_substitution_template => parser.fail(
            parser.current_token.span,
            "Tagged template expressions are not permitted in an optional chain.",
            .{ .help = "Remove the '?.' before the template" },
        ),
        else => parser.failExpected(
            "Expected a property name, '[', or '(' after '?.'",
            .{ .help = "Write 'a?.b', 'a?.[key]', or 'a?.()'" },
        ),
    };
}

pub const LeftHandSideContext = enum {
    extends_clause,
    decorator,
};

/// https://tc39.es/ecma262/#prod-LeftHandSideExpression
pub fn parseLeftHandSideExpression(
    parser: *Parser,
    context: LeftHandSideContext,
) Error!?ast.NodeIndex {
    try parser.descend();
    defer parser.ascend();
    var expr: ast.NodeIndex = switch (parser.current_token.tag) {
        .left_paren => try parseParenthesizedExpression(parser) orelse return null,
        .new => try parseNewExpression(parser) orelse return null,
        .import => try parseImportExpression(parser) orelse return null,
        else => try parsePrimaryExpression(parser, Precedence.Call) orelse return null,
    };

    const is_ts = parser.tree.isTs();

    while (true) {
        expr = switch (parser.current_token.tag) {
            .dot => try parseStaticMemberExpression(parser, expr) orelse return null,
            .left_bracket => switch (context) {
                .extends_clause => try parseComputedMemberExpression(parser, expr, false) orelse
                    return null,
                .decorator => break,
            },
            .left_paren => try parseCallExpression(parser, expr, false, .null) orelse return null,
            .template_head, .no_substitution_template => try parseTaggedTemplateExpression(
                parser,
                expr,
                .null,
            ) orelse return null,
            .optional_chaining => try parseOptionalChain(parser, expr) orelse return null,
            .logical_not => if (is_ts and !parser.current_token.hasLineTerminatorBefore())
                try ts.parseNonNullExpression(parser, expr) orelse return null
            else
                break,
            .less_than, .left_shift => if (is_ts)
                (try ts.parseTypeArgumentedCallOrInstantiation(parser, expr)) orelse break
            else
                break,
            else => break,
        };
    }

    return expr;
}

/// ECMAScript 的 `AssignmentExpression` 只让 `LeftHandSideExpression` 站在赋值符左边。
/// 哪种节点接得上后缀/赋值符由解析器自己的 `maxLeftPrecedence` 定义，这里导出同一张
/// 表，写位判档不再另抄一份种类清单。
pub inline fn isLeftHandSideExpression(data: ast.NodeData) bool {
    return maxLeftPrecedence(data) >= Precedence.Call;
}

inline fn maxLeftPrecedence(data: ast.NodeData) u8 {
    return switch (data) {
        .arrow_function_expression,
        .yield_expression,
        .conditional_expression,
        .assignment_expression,
        .sequence_expression,
        => Precedence.Comma,
        .update_expression,
        .unary_expression,
        .await_expression,
        .binary_expression,
        .logical_expression,
        .ts_as_expression,
        .ts_satisfies_expression,
        => Precedence.Unary,
        else => std.math.maxInt(u8),
    };
}
