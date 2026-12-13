const std = @import("std");
const ast = @import("../ast.zig");
const Parser = @import("../parser.zig").Parser;
const Error = @import("../parser.zig").Error;

const literals = @import("literals.zig");
const patterns = @import("patterns.zig");
const expressions = @import("expressions.zig");
const class = @import("class.zig");
const ts = @import("ts/types.zig");
const ts_decl = @import("ts/statements.zig");
const dialect = @import("../dialect.zig");

/// TS1183 的唯一来源：函数与 class 成员的 ambient 实现是同一条规则、同一条码。
pub const ambient_implementation_code: u16 = 1183;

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

    const outer = parser.context;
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
            .{ .help = "Add a name after 'function'", .parse_error = true },
        );
    }

    const is_ts = parser.tree.isTs();
    const type_parameters: ast.NodeIndex = if (is_ts) try ts.parseTypeParameters(parser) else .null;
    const params = try parseFormalParameters(parser, .formal_parameters, false) orelse return null;
    const params_end = parser.tree.span(params).end;

    var return_type: ast.NodeIndex = .null;
    var return_type_end: u32 = params_end;
    if (is_ts and parser.at(.colon)) {
        // 返回类型不是 TS8010：tsc 在 JS 里不报它
        return_type = try ts.parseReturnTypeAnnotation(parser) orelse return null;
        return_type_end = parser.tree.span(return_type).end;
    }

    const is_ambient_declaration = parser.ts_context.ambient and !is_function_expression;
    // TS1183 也是 binder 那条：`with` 的 body 里 tsc 不报，body 只剩 with 自己那条
    if (is_ambient_declaration and parser.at(.left_brace) and
        !ts_decl.skipsEarlyErrors(parser)) try parser.report(
        parser.current_token.span,
        "An implementation cannot be declared in ambient contexts",
        .{
            .code = ambient_implementation_code,
            .help = "Remove the function body, or the surrounding 'declare' modifier",
            .checker_grammar = true,
        },
    );

    // an implementation is still this function's body even where it is not allowed:
    // consuming it leaves the enclosing block's own '}' to that block (yuku#19)
    const presence: BodyPresence = if (!is_ts or is_function_expression) .required else .optional;
    const body: ast.NodeIndex = try parseFunctionBody(parser, presence) orelse .null;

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

    // TS8017 锚整条签名声明（tsc 从 `declare` 起算到分号）
    if (function_type == .ts_declare_function) try ts_decl.reportNonTsSignature(
        parser,
        .{ .start = start, .end = end },
    );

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

pub fn parseFormalParameters(
    parser: *Parser,
    kind: ast.FormalParameterKind,
    allow_parameter_properties: bool,
) Error!?ast.NodeIndex {
    const is_ts = parser.tree.isTs();
    const start = parser.current_token.span.start;
    if (!try parser.expect(.left_paren, "Expected '(' to start the parameter list", null)) {
        return null;
    }

    const items = parser.list();
    defer items.deinit();
    var rest: ast.NodeIndex = .null;

    while (!parser.at(.right_paren) and !parser.at(.eof)) {
        const param_start = parser.current_token.span.start;

        // parameter-property modifiers on a rest parameter: consume them so the rest
        // parameter still parses, then report against the whole parameter below
        // (outside constructor implementations; tsc reports TS1317 + TS2369)
        var rest_modifier_start: ?u32 = null;
        if (is_ts and !allow_parameter_properties and
            isParameterPropertyModifierStart(parser) and peekRestAfterModifiers(parser))
        {
            rest_modifier_start = parser.current_token.span.start;
            try consumeParameterPropertyModifiers(parser);
        }

        const decorators: ast.IndexRange = if (is_ts and parser.at(.at))
            try class.parseDecorators(parser, .empty) orelse return null
        else
            .empty;

        if (parser.at(.spread)) {
            const had_rest = rest != .null;
            rest = try patterns.parseBindingRestElement(parser) orelse .null;
            if (rest != .null) ts.applyDecoratorsToPattern(parser, rest, decorators);

            if (rest_modifier_start) |modifier_start| {
                if (rest != .null) {
                    const span: ast.Span = .{
                        .start = modifier_start,
                        .end = parser.tree.span(rest).end,
                    };
                    try parser.report(
                        span,
                        "A parameter property cannot be declared using a rest parameter",
                        .{ .parse_error = true },
                    );
                    try parser.report(span, "A parameter property is only allowed in a constructor implementation", .{});
                }
            }

            // tsc 的位置规则在第一个 rest 上就收手：后面的 rest 不再另报，
            // 否则 `(...a, ...b,)` 会多出一条尾逗号错
            if (!had_rest and parser.at(.comma) and rest != .null) {
                const is_trailing = parser.peekAhead().tag == .right_paren;
                // tsc allows `(...rest,)` in ambient contexts only
                if (!is_trailing or !parser.ts_context.ambient) {
                    // 规则报完不中断：声明和绑定要留在树里，tsc 也只是记一条 grammar 错。
                    // 锚在 rest 元素上，与括号转换那条路径同一个锚点
                    try parser.report(
                        parser.tree.span(rest),
                        if (is_trailing)
                            "A rest parameter cannot have a trailing comma"
                        else
                            "A rest parameter must be last in a parameter list",
                        .{
                            .help = if (is_trailing)
                                "Remove the trailing comma"
                            else
                                "Move the rest parameter to the end",
                            // TS1013 / TS1014 都走 checker 的 grammar 路径：文件里有解析错时
                            // tsc 连它们一起让位，参数表照样读
                            .checker_grammar = true,
                        },
                    );
                }
            }
        } else {
            const param = try parseFormalParameter(
                parser,
                allow_parameter_properties,
                decorators,
                param_start,
            ) orelse break;
            try items.append(param);
        }

        if (!(try parser.eat(.comma) orelse return null)) break;
    }

    // 参数模式自己报过这条（`m(;)` 在 `;` 上）：同一起点只留第一条错误，缺 `)` 的
    // 期望让位 —— tsc 的 `parseErrorAtPosition` 不接受同一位置的第二条解析错误
    if (!parser.at(.right_paren) and class.reportedHere(parser, parser.current_token.span)) {
        return null;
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
) Error!?ast.NodeIndex {
    const is_ts = parser.tree.isTs();

    if (is_ts and parser.at(.this)) return parseThisParameter(parser);

    // Parameter-property modifiers are recognized in every TS parameter list. Outside
    // constructor implementations they become a recoverable early error below (tsc
    // reports TS2369 and keeps checking the parameter) instead of failing the whole
    // parameter list; the modifier tokens themselves do not join the AST.
    const modifier_start = parser.current_token.span.start;
    var modifier_end = modifier_start;
    var is_property = false;
    var accessibility: ast.Accessibility = .none;
    var readonly = false;
    var override = false;
    // tsc 在 JS 文件里同样把这段修饰符读进来，只报 TS8012，参数仍是普通参数
    while (isParameterPropertyModifierStart(parser)) {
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
        modifier_end = token.span.end;
        is_property = true;
    }
    const file_is_ts = ts_decl.fileIsTs(parser);
    if (is_property and !file_is_ts) {
        try ts_decl.reportNonTsParameterModifier(
            parser,
            .{ .start = modifier_start, .end = modifier_end },
        );
        is_property = false;
    }

    var pattern = if (is_ts and parser.current_token.tag == .private_identifier) blk: {
        // tsc recovers a private name used as a parameter name (TS18009): keep the
        // binding so the parameter list and everything after it still parse.
        const binding = try literals.parsePrivateBindingIdentifier(parser) orelse return null;
        try parser.report(
            parser.tree.span(binding),
            "Private identifiers cannot be used as parameters",
            .{
                .help = "Name the parameter with a normal identifier",
                .parse_error = true,
            },
        );
        break :blk binding;
    } else try patterns.parseBindingPattern(parser) orelse return null;

    if (is_property and patterns.isDestructuringPattern(parser, pattern)) try parser.report(
        parser.tree.span(pattern),
        "A parameter property may not be declared using a binding pattern",
        .{
            .help = "Use an identifier, then destructure it in the constructor body",
            .checker_grammar = true,
        },
    );

    if (is_ts) {
        if (try parser.eat(.question) orelse return null) {
            ts.markPatternOptional(parser, pattern, parser.prev_token_end);
        }
        if (parser.at(.colon)) {
            pattern = try ts.parsePatternTypeAnnotation(parser, pattern) orelse return null;
            try ts_decl.reportNonTsTypeAnnotation(
                parser,
                ts_decl.patternTypeAnnotation(parser.tree.data(pattern)),
            );
        }
    }

    if (try parser.eat(.assign) orelse return null) {
        const default_value = try expressions.parseAssignment(parser) orelse return null;
        pattern = try parser.finishAt(parser.tree.span(pattern).start, default_value, .{
            .assignment_pattern = .{ .left = pattern, .right = default_value },
        });
    }

    if (is_property) {
        if (!allow_parameter_properties) {
            // tsc checkParameter: TS2369 spans the whole parameter, anchored at the
            // first modifier token (leading trivia excluded)
            try parser.report(
                .{ .start = modifier_start, .end = parser.tree.span(pattern).end },
                "A parameter property is only allowed in a constructor implementation",
                .{},
            );
        } else {
            return try parser.finishAt(start, pattern, .{ .ts_parameter_property = .{
                .decorators = decorators,
                .parameter = pattern,
                .override = override,
                .readonly = readonly,
                .accessibility = accessibility,
            } });
        }
    }

    ts.applyDecoratorsToPattern(parser, pattern, decorators);

    return try parser.tree.addNode(
        .{ .formal_parameter = .{ .pattern = pattern } },
        parser.tree.span(pattern),
    );
}

/// class 与对象字面量共用的访问器参数个数规则；`with` 的 body 里两条都不报，
/// 成员照常建树（返回 true 的那个分支）。
pub fn checkAccessorArity(parser: *Parser, kind: anytype, params: ast.NodeIndex) Error!bool {
    if (ts_decl.skipsEarlyErrors(parser)) return true;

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

    try parser.report(parser.tree.span(params), message, .{
        .help = help,
        .checker_grammar = true,
    });
    return false;
}

// wrapped in `formal_parameter` so signature walks and the decoder unwrap rule keep working
fn parseThisParameter(parser: *Parser) Error!?ast.NodeIndex {
    const start = try parser.take(.this) orelse return null;
    var end = parser.prev_token_end;

    var type_annotation: ast.NodeIndex = .null;
    if (parser.at(.colon)) {
        type_annotation = try ts.parseTypeAnnotation(parser) orelse return null;
        try ts_decl.reportNonTsTypeAnnotation(parser, type_annotation);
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
    if (!isParameterPropertyModifierTag(parser.current_token.tag)) return false;
    const next = parser.peekAhead();
    if (next.hasLineTerminatorBefore()) return false;
    return canStartParameter(next.tag);
}

pub fn isParameterPropertyModifierTag(tag: anytype) bool {
    return switch (tag) {
        .public, .private, .protected, .readonly, .override => true,
        else => false,
    };
}

pub fn canStartParameter(tag: anytype) bool {
    return switch (tag) {
        .left_bracket, .left_brace, .spread => true,
        else => tag.isIdentifierLike(),
    };
}

/// Consumes a modifier run in front of a rest parameter, where the flags go
/// nowhere: a rest parameter is never a parameter property.
fn consumeParameterPropertyModifiers(parser: *Parser) Error!void {
    while (isParameterPropertyModifierStart(parser)) {
        const token = parser.current_token;
        try parser.advanceWithoutEscapeCheck() orelse return;
        try parser.reportIfEscapedKeyword(token);
    }
}

/// Whether a rest parameter follows the modifier run starting at the current
/// token (`private readonly ...rest`), peeking past the whole run so multi
/// modifier rests are covered too.
fn peekRestAfterModifiers(parser: *Parser) bool {
    var peek = parser.beginPeek();
    defer peek.end();
    var token = peek.next();
    while (isParameterPropertyModifierTag(token.tag)) {
        const after = peek.next();
        if (after.hasLineTerminatorBefore() or !canStartParameter(after.tag)) return false;
        token = after;
    }
    return token.tag == .spread;
}

/// Whether `( <modifier> <name-or-pattern>` begins at the current token. Such a
/// head can only be an arrow function, never a call, so callers may parse it
/// committed and let recovery diagnostics survive. `as` after the modifier keeps
/// the binary-expression reading (tsc does the same, citing #44466); `satisfies`
/// only commits when a typed or optional parameter keeps it unambiguous.
pub fn headBeginsWithParameterPropertyModifier(parser: *Parser) bool {
    if (parser.current_token.tag != .left_paren) return false;
    var peek = parser.beginPeek();
    defer peek.end();
    if (!isParameterPropertyModifierTag(peek.next().tag)) return false;
    const after = peek.next();
    if (after.hasLineTerminatorBefore()) return false;
    if (after.tag == .satisfies) {
        const third = peek.next();
        return third.tag == .colon or third.tag == .question;
    }
    return after.tag != .as and canStartParameter(after.tag);
}

fn parseDialectFunctionBody(parser: *Parser) Error!??ast.NodeIndex {
    const outer = parser.context;
    defer parser.context = outer;
    parser.context.@"return" = true;
    parser.context.directive_prologue = true;
    return dialect.at(.function_body, parser, .{});
}
