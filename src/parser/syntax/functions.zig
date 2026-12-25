const std = @import("std");
const ast = @import("../ast.zig");
const Parser = @import("../parser.zig").Parser;
const Error = @import("../parser.zig").Error;

const literals = @import("literals.zig");
const patterns = @import("patterns.zig");
const expressions = @import("expressions.zig");
const class = @import("class.zig");
const ts = @import("ts/types.zig");
const dialect = @import("../dialect.zig");

const ParseFunctionOptions = struct {
    is_async: bool = false,
    is_expression: bool = false,
    is_declare: bool = false,
    // `export default function` may omit the name yet stays a declaration
    is_default_export: bool = false,
};

pub fn parseFunction(
    parser: *Parser,
    options: ParseFunctionOptions,
    start_from_param: ?u32,
) Error!?ast.NodeIndex {
    std.debug.assert(start_from_param != null or parser.at(.function));

    const start = start_from_param orelse parser.current_token.span.start;
    if (!try parser.expect(.function, "Expected 'function'", null)) return null;

    const is_function_expression = options.is_expression and !options.is_default_export;
    const is_generator = try parser.eat(.star) orelse return null;

    const outer = parser.saveFunctionContext();
    defer parser.leaveFunction(outer);

    // an expression's name follows its own yield and await rules, a declaration's the outer ones
    if (is_function_expression) {
        parser.context.yield = is_generator;
        parser.context.await = options.is_async;
        parser.context.await_operator = options.is_async;
    }

    const id = if (parser.current_token.tag.isIdentifierLike())
        try literals.parseBindingIdentifier(parser) orelse .null
    else
        .null;

    // `function* yield(){}` is fine but `function* f(yield){}` is not
    parser.context.yield = is_generator;
    parser.context.await = options.is_async;
    parser.context.await_operator = options.is_async;

    if (!options.is_expression and !options.is_default_export and id == .null) {
        try parser.report(
            parser.current_token.span,
            "A function declaration without the 'default' modifier must have a name",
            .{ .help = "Add a name after 'function'" },
        );
    }

    const is_ts = parser.tree.isTs();
    const type_parameters: ast.NodeIndex = if (is_ts) try ts.parseTypeParameters(parser) else .null;
    var recovery: ?RestCommaRecovery = null;
    const params = try parseFormalParameters(parser, .formal_parameters, false, &recovery) orelse
        return null;
    const params_end = parser.tree.span(params).end;

    var return_type: ast.NodeIndex = .null;
    var return_type_end: u32 = params_end;
    if (is_ts and parser.at(.colon)) {
        return_type = try ts.parseReturnTypeAnnotation(parser) orelse return null;
        return_type_end = parser.tree.span(return_type).end;
    }

    const is_ambient_declaration = parser.ts_context.ambient and !is_function_expression;
    if (is_ambient_declaration and parser.at(.left_brace)) {
        return parser.fail(
            parser.current_token.span,
            "An implementation cannot be declared in ambient contexts",
            .{ .help = "Remove the function body, or the surrounding 'declare' modifier" },
        );
    }

    const presence: BodyPresence = if (!is_ts or is_function_expression) .required else .optional;
    var body_diag_start: usize = 0;
    if (recovery != null) body_diag_start = parser.diagnostics.items.len;
    var body: ast.NodeIndex = .null;
    if (!is_ambient_declaration) {
        if (try parseFunctionBody(parser, presence)) |parsed| {
            body = parsed;
        } else if (recovery) |r| {
            return failRestCommaRecovery(parser, r, body_diag_start);
        }
    }
    if (recovery) |r| try reportRestCommaRecovery(parser, r);

    const end = if (body != .null)
        parser.tree.span(body).end
    else
        try parser.eatSemicolon(return_type_end) orelse return null;

    const function_type: ast.FunctionType = if (is_function_expression)
        .function_expression
    else if (body == .null)
        .ts_declare_function
    else
        .function_declaration;

    return try parser.tree.addNode(.{ .function = .{
        .type = function_type,
        .id = id,
        .generator = is_generator,
        .async = options.is_async,
        .declare = options.is_declare,
        .params = params,
        .body = body,
        .type_parameters = type_parameters,
        .return_type = return_type,
    } }, .{ .start = start, .end = end });
}

pub const BodyPresence = enum { required, optional };

// `.null` when an optional body is absent
pub inline fn parseFunctionBody(parser: *Parser, presence: BodyPresence) Error!?ast.NodeIndex {
    if (comptime dialect.has(.function_body)) {
        if (try parseDialectFunctionBody(parser)) |body| return body;
    }
    if (presence == .optional and !parser.at(.left_brace)) return .null;
    return parseBlockFunctionBody(parser);
}

fn parseBlockFunctionBody(parser: *Parser) Error!?ast.NodeIndex {
    const start = parser.current_token.span.start;
    if (!try parser.expect(.left_brace, "Expected '{' to start the function body", null)) {
        return null;
    }

    const saved_return = parser.context.@"return";
    parser.context.@"return" = true;
    defer parser.context.@"return" = saved_return;

    const body = try @call(.always_inline, Parser.parseBody, .{ parser, .right_brace, .function });
    if (!try parser.expect(
        .right_brace,
        "Expected '}' to close the function body",
        "Check that every '{' in the function has a matching '}'",
    )) return null;
    return try parser.finish(start, .{ .function_body = .{ .body = body } });
}

pub const RestCommaRecovery = struct {
    comma_span: ast.Span,
    fallback_span: ast.Span,
};

pub fn reportRestCommaRecovery(parser: *Parser, recovery: RestCommaRecovery) Error!void {
    try parser.report(
        recovery.comma_span,
        "A rest parameter cannot have a trailing comma",
        .{ .help = "Remove the trailing comma" },
    );
}

pub fn failRestCommaRecovery(
    parser: *Parser,
    recovery: RestCommaRecovery,
    diagnostics_before_body: usize,
) Error!?ast.NodeIndex {
    parser.diagnostics.shrinkRetainingCapacity(diagnostics_before_body);
    return parser.fail(
        recovery.fallback_span,
        "A rest parameter cannot have a trailing comma",
        .{ .help = "Remove the trailing comma" },
    );
}

pub fn parseFormalParameters(
    parser: *Parser,
    kind: ast.FormalParameterKind,
    allow_parameter_properties: bool,
    recovery: ?*?RestCommaRecovery,
) Error!?ast.NodeIndex {
    if (recovery) |r| r.* = null;
    const is_ts = parser.tree.isTs();
    const start = parser.current_token.span.start;
    if (!try parser.expect(.left_paren, "Expected '(' to start the parameter list", null)) {
        return null;
    }

    const items = parser.list();
    defer items.deinit();
    var rest: ast.NodeIndex = .null;
    const diagnostics_before = parser.diagnostics.items.len;
    const cover_init_names_before = parser.state.cover_init_names;

    while (!parser.at(.right_paren) and !parser.at(.eof)) {
        const param_start = parser.current_token.span.start;

        const decorators: ast.IndexRange = if (is_ts and parser.at(.at))
            try class.parseDecorators(parser, .empty) orelse return null
        else
            .empty;

        if (parser.at(.spread)) {
            rest = try patterns.parseBindingRestElement(parser) orelse .null;
            if (rest != .null) ts.applyDecoratorsToPattern(parser, rest, decorators);

            if (parser.at(.comma) and rest != .null) {
                const is_trailing = parser.peekAhead().tag == .right_paren;
                const comma_span = parser.current_token.span;
                // tsc allows `(...rest,)` in ambient contexts only
                const span: ast.Span = .{
                    .start = parser.tree.span(rest).start,
                    .end = comma_span.end,
                };
                if (!is_trailing) return parser.fail(
                    span,
                    "A rest parameter must be last in a parameter list",
                    .{ .help = "Move the rest parameter to the end" },
                );
                var can_recover_kind = false;
                if (recovery != null) {
                    switch (kind) {
                        .formal_parameters, .unique_formal_parameters => {
                            can_recover_kind = parser.peekSecond().tag == .left_brace;
                        },
                        .arrow_formal_parameters => {
                            var peek = parser.beginPeek();
                            defer peek.end();
                            _ = peek.next();
                            const arrow = peek.next();
                            if (arrow.tag == .arrow and !arrow.hasLineTerminatorBefore()) {
                                can_recover_kind = expressions.isStartOfExpression(peek.next().tag);
                            }
                        },
                        .signature => {},
                    }
                }
                if (!parser.ts_context.ambient) {
                    const rest_argument = parser.tree.data(rest).binding_rest_element.argument;
                    // 只在 rest 是直接 binding identifier、参数解析没有新增诊断、
                    // 本段没有留下 cover-init pending，且 owner 能确认有 body 或
                    // 已确认的 arrow body 时记录 recovery；实际报告延迟到 owner
                    // body 成功后，body 失败则按父版 fail。解构、非法 target、
                    // 前置错误和 signature 保持父版 fail。
                    if (can_recover_kind and
                        parser.diagnostics.items.len == diagnostics_before and
                        parser.state.cover_init_names == cover_init_names_before and
                        parser.tree.data(rest_argument) == .binding_identifier)
                    {
                        recovery.?.* = .{ .comma_span = comma_span, .fallback_span = span };
                    } else return parser.fail(
                        span,
                        "A rest parameter cannot have a trailing comma",
                        .{ .help = "Remove the trailing comma" },
                    );
                }
            }
        } else {
            const param = try parseFormalParameter(
                parser,
                allow_parameter_properties,
                decorators,
                param_start,
                kind,
            ) orelse break;
            try items.append(param);
        }

        if (!(try parser.eat(.comma) orelse return null)) break;
    }

    if (!try parser.expect(.right_paren, "Expected ')' to close the parameter list", null)) {
        return null;
    }
    return try parser.finish(start, .{ .formal_parameters = .{
        .items = try items.finish(),
        .rest = rest,
        .kind = kind,
    } });
}

fn parseFormalParameter(
    parser: *Parser,
    allow_parameter_properties: bool,
    decorators: ast.IndexRange,
    start: u32,
    kind: ast.FormalParameterKind,
) Error!?ast.NodeIndex {
    const is_ts = parser.tree.isTs();

    if (is_ts and parser.at(.this)) return parseThisParameter(parser);

    var is_property = false;
    var accessibility: ast.Accessibility = .none;
    var readonly = false;
    var override = false;
    if (is_ts and allow_parameter_properties) while (isParameterPropertyModifierStart(parser)) {
        const token = parser.current_token;
        try parser.advanceWithoutEscapeCheck() orelse return null;
        try parser.reportIfEscapedKeyword(token);
        switch (token.tag) {
            inline .public, .private, .protected => |tag| {
                accessibility = @field(ast.Accessibility, @tagName(tag));
            },
            .readonly => readonly = true,
            .override => override = true,
            else => unreachable,
        }
        is_property = true;
    };

    var pattern = try patterns.parseBindingPattern(parser) orelse return null;

    if (is_property and patterns.isDestructuringPattern(parser, pattern)) try parser.report(
        parser.tree.span(pattern),
        "A parameter property may not be declared using a binding pattern",
        .{ .help = "Use an identifier, then destructure it in the constructor body" },
    );

    if (is_ts) {
        if (try parser.eat(.question) orelse return null) {
            ts.markPatternOptional(parser, pattern, parser.prev_token_end);
        }
        if (parser.at(.colon)) {
            const annotation = if (kind == .arrow_formal_parameters)
                try ts.parseArrowPatternTypeAnnotation(parser, pattern)
            else
                try ts.parsePatternTypeAnnotation(parser, pattern);
            pattern = annotation orelse return null;
        }
    }

    if (try parser.eat(.assign) orelse return null) {
        const default_start = parser.prev_token_end;
        const diagnostics_len = parser.diagnostics.items.len;
        // 先让父版 parseAssignment 正常完成；只有它返回 null、没有消费 `=` 后的
        // 任何 token、留下恰好原有一条 expected 诊断时，才考虑已确认的箭头缺省。
        const default_value = blk: {
            if (try expressions.parseAssignment(parser)) |value| break :blk value;
            if (!isConfirmedArrowMissingDefault(parser, kind, pattern, default_start, diagnostics_len))
                return null;
            break :blk try expressions.addMissingExpression(parser);
        };
        pattern = try parser.finishAt(parser.tree.span(pattern).start, default_value, .{
            .assignment_pattern = .{ .left = pattern, .right = default_value },
        });
    }

    if (is_property) return try parser.finishAt(start, pattern, .{ .ts_parameter_property = .{
        .decorators = decorators,
        .parameter = pattern,
        .override = override,
        .readonly = readonly,
        .accessibility = accessibility,
    } });

    ts.applyDecoratorsToPattern(parser, pattern, decorators);

    return try parser.tree.addNode(
        .{ .formal_parameter = .{ .pattern = pattern } },
        parser.tree.span(pattern),
    );
}

pub fn checkAccessorArity(parser: *Parser, kind: anytype, params: ast.NodeIndex) Error!bool {
    const arity_expected: u32, const message: []const u8, const help: []const u8 = switch (kind) {
        .get => .{ 0, "A 'get' accessor cannot have parameters", "Remove the parameters" },
        .set => .{
            1,
            "A 'set' accessor must have exactly one parameter",
            "Declare one parameter for the assigned value",
        },
        else => return true,
    };

    const data = parser.tree.data(params).formal_parameters;
    const items = parser.tree.extra(data.items);
    const has_this = items.len > 0 and
        parser.tree.data(parser.tree.data(items[0]).formal_parameter.pattern) == .ts_this_parameter;
    const arity = data.items.len - @intFromBool(has_this);
    if (arity == arity_expected and data.rest == .null) return true;

    try parser.report(parser.tree.span(params), message, .{ .help = help });
    return false;
}

// wrapped in `formal_parameter` so signature walks and the decoder unwrap rule keep working
fn parseThisParameter(parser: *Parser) Error!?ast.NodeIndex {
    const start = try parser.take(.this) orelse return null;
    var end = parser.prev_token_end;

    var type_annotation: ast.NodeIndex = .null;
    if (parser.at(.colon)) {
        type_annotation = try ts.parseTypeAnnotation(parser) orelse return null;
        end = parser.tree.span(type_annotation).end;
    }

    const span: ast.Span = .{ .start = start, .end = end };
    const this_param = try parser.tree.addNode(
        .{ .ts_this_parameter = .{ .type_annotation = type_annotation } },
        span,
    );
    return try parser.tree.addNode(.{ .formal_parameter = .{ .pattern = this_param } }, span);
}

// `constructor(readonly)` names a parameter, not a modifier
fn isParameterPropertyModifierStart(parser: *Parser) bool {
    switch (parser.current_token.tag) {
        .public, .private, .protected, .readonly, .override => {},
        else => return false,
    }
    const next = parser.peekAhead();
    if (next.hasLineTerminatorBefore()) return false;
    return switch (next.tag) {
        .left_bracket, .left_brace, .spread => true,
        else => next.tag.isIdentifierLike(),
    };
}

fn patternHasTypeAnnotation(tree: *const ast.Tree, pattern: ast.NodeIndex) bool {
    return switch (tree.data(pattern)) {
        inline .binding_identifier,
        .object_pattern,
        .array_pattern,
        .assignment_pattern,
        => |value| value.type_annotation != .null,
        else => false,
    };
}

fn arrowFollowsRightParen(parser: *Parser) bool {
    const next = parser.peekAhead();
    return next.tag == .arrow and !next.hasLineTerminatorBefore();
}

fn isConfirmedArrowMissingDefault(
    parser: *Parser,
    kind: ast.FormalParameterKind,
    pattern: ast.NodeIndex,
    default_start: u32,
    diagnostics_before: usize,
) bool {
    // A dialect's expression hook runs before normal parsing; do not add a new
    // recovery under it. This keeps dialect builds at the parent's behavior.
    if (comptime dialect.has(.expression)) return false;
    return kind == .arrow_formal_parameters and
        parser.prev_token_end == default_start and
        parser.at(.right_paren) and
        parser.diagnostics.items.len == diagnostics_before + 1 and
        patternHasTypeAnnotation(&parser.tree, pattern) and
        arrowFollowsRightParen(parser);
}

fn parseDialectFunctionBody(parser: *Parser) Error!??ast.NodeIndex {
    const outer = parser.context;
    defer parser.context = outer;
    parser.context.@"return" = true;
    parser.context.directive_prologue = true;
    return dialect.at(.function_body, parser, .{});
}
