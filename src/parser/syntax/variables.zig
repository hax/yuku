const std = @import("std");
const ast = @import("../ast.zig");
const Parser = @import("../parser.zig").Parser;
const Error = @import("../parser.zig").Error;
const Precedence = @import("../token.zig").Precedence;
const Token = @import("../token.zig").Token;
const TokenTag = @import("../token.zig").TokenTag;

const expressions = @import("expressions.zig");
const literals = @import("literals.zig");
const patterns = @import("patterns.zig");
const ts = @import("ts/types.zig");
const ts_decl = @import("ts/statements.zig");

pub const ParseVariableDeclarationOptions = struct {
    await_using: bool = false,
    is_declare: bool = false,
};

pub const DeclaratorContext = enum {
    normal,
    declare,
    for_loop,
};

/// for 头的 `!` 不是断言位，tsc 在同一个标记上报 TS1005 的分隔符期望。
const for_head_comma_code: u16 = 1005;

pub fn parseVariableDeclaration(
    parser: *Parser,
    options: ParseVariableDeclarationOptions,
    start_from_param: ?u32,
) Error!?ast.NodeIndex {
    const start = start_from_param orelse parser.current_token.span.start;
    const kind: ast.VariableKind = switch (parser.current_token.tag) {
        inline .let, .@"const", .@"var" => |tag| @field(ast.VariableKind, @tagName(tag)),
        .using => if (options.await_using) .await_using else .using,
        else => unreachable,
    };
    const previous_end = parser.prev_token_end;
    try parser.advance() orelse return null;

    const declarators = parser.list();
    defer declarators.deinit();

    const context: DeclaratorContext = if (parser.ts_context.ambient) .declare else .normal;

    var end = parser.prev_token_end;
    const next = parser.current_token;
    const empty = if ((kind == .@"const" or kind == .@"var") and
        canEndEmptyVariableDeclaration(parser, next))
    blk: {
        @branchHint(.cold);
        // 已恢复的关键字后面可以补空表，不再向分隔符报一次缺绑定。裸声明只在明确
        // 的表尾补节点，诊断仍走原来的声明项入口。
        if (ts_decl.followsMissingDefaultExport(parser, previous_end)) break :blk true;
        if (!endsEmptyVariableDeclaration(next.tag)) break :blk false;
        _ = try parseVariableDeclarator(parser, kind, context);
        break :blk true;
    } else false;
    while (!empty) {
        const declarator = try @call(
            .always_inline,
            parseVariableDeclarator,
            .{ parser, kind, context },
        ) orelse return null;
        try declarators.append(declarator);
        end = parser.tree.span(declarator).end;

        if (parser.atSplitInitializerTail()) break;
        if (!(try parser.eat(.comma) orelse return null)) break;
    }

    const span: ast.Span = .{
        .start = start,
        .end = if (parser.atSplitInitializerTail()) end else try parser.eatStatementSemicolon(end),
    };

    return try parser.tree.addNode(.{ .variable_declaration = .{
        .declarators = try declarators.finish(),
        .kind = kind,
        .declare = options.is_declare,
    } }, span);
}

pub fn canEndEmptyVariableDeclaration(parser: *const Parser, token: Token) bool {
    return endsEmptyVariableDeclaration(token.tag) or
        (token.hasLineTerminatorBefore() and !startsVariableDeclarator(parser, token.tag));
}

fn endsEmptyVariableDeclaration(tag: TokenTag) bool {
    return switch (tag) {
        .semicolon, .right_brace, .eof => true,
        else => false,
    };
}

pub fn startsVariableDeclarator(parser: *const Parser, tag: TokenTag) bool {
    return canStartBindingList(tag, .let) or
        (tag == .private_identifier and parser.tree.isTs());
}

pub fn parseVariableDeclarator(
    parser: *Parser,
    kind: ast.VariableKind,
    context: DeclaratorContext,
) Error!?ast.NodeIndex {
    const start = parser.current_token.span.start;
    var id = if (parser.tree.isTs() and parser.current_token.tag == .private_identifier) blk: {
        // tsc recovers a private name used as a declared name (TS18029): keep the
        // binding so the declarator and the following statements still parse.
        const binding = try literals.parsePrivateBindingIdentifier(parser) orelse return null;
        try parser.report(
            parser.tree.span(binding),
            "Private identifiers are not allowed in variable declarations.",
            // TS18029 在 tsc 的 parseDiagnostics 里
            .{
                .help = "Declare a normal identifier and store the private name some other way",
                .parse_error = true,
            },
        );
        break :blk binding;
    } else try patterns.parseBindingPattern(parser) orelse return null;
    const id_span = parser.tree.span(id);

    var definite = false;
    var annotated = false;
    var end = id_span.end;

    if (parser.tree.isTs()) {
        if (parser.at(.logical_not) and !parser.current_token.hasLineTerminatorBefore()) {
            // 确定赋值断言只在变量声明与类字段上成立，for 头没有这个位：tsc 在同一个
            // 标记上报的是分隔符那条 parse 级错误（TS1005），不是断言规则
            if (context == .for_loop) {
                try parser.report(parser.current_token.span, "',' expected.", .{
                    .code = for_head_comma_code,
                    .help = "Remove the '!'",
                    // tsc 在这个标记上报 parse 级的 1005
                    .parse_error = true,
                });
            } else definite = true;
            end = parser.current_token.span.end;
            try parser.advance() orelse return null;
        }

        if (parser.at(.colon)) {
            id = try ts.parsePatternTypeAnnotation(parser, id) orelse return null;
            // JS 文件里 `declare` 声明按 TS 解析，注解本身报 TS8010
            try ts_decl.reportNonTsTypeAnnotation(
                parser,
                ts_decl.patternTypeAnnotation(parser.tree.data(id)),
            );
            annotated = true;
            end = parser.tree.span(id).end;
        }
    }

    var init: ast.NodeIndex = .null;

    const is_using = kind == .using or kind == .await_using;
    const is_destructuring = patterns.isDestructuringPattern(parser, id);

    if (is_using and is_destructuring) try parser.report(
        id_span,
        try parser.fmt("'{s}' declarations may not have binding patterns.", .{kind.toString()}),
        // TS1492 走 checker 的 grammar 路径
        .{ .code = 1492, .checker_grammar = true },
    );

    var has_initializer = false;
    if (try parser.eat(.assign) orelse return null) {
        has_initializer = true;
        const assign_end = parser.prev_token_end;
        const saved_initializer = parser.enterVariableInitializer();
        defer parser.leaveVariableInitializer(saved_initializer);
        const expression = try expressions.parseExpression(
            parser,
            Precedence.Assignment,
            .{ .allow_in = context != .for_loop },
        );
        if (parser.restoreInitializerClassArrow()) try parser.recoverInitializerTail() orelse return null;
        if (expression) |value| {
            init = value;
            end = parser.tree.span(init).end;
        } else {
            // `const x = ;` — 初始化式完全缺失。tsc 用缺失节点占住值位，这里留空位但
            // 保留声明项，声明与它后面的语句都留在树里。`=` 已经读掉，不是「没有
            // 初始化式」，`const` 必须有初始值那条不能据此报。读了一部分才失败的那种
            // 由外层读法收尾，声明项不擅自在这里结束。
            if (parser.prev_token_end != assign_end) return null;
            end = assign_end;
        }
    } else if (context == .normal) {
        if (is_destructuring) {
            try parser.report(
                id_span,
                "A destructuring declaration must have an initializer.",
                // TS1182 走 checker 的 grammar 路径
                .{ .help = "Add an initializer with the value to destructure", .checker_grammar = true },
            );
        } else if (kind == .@"const") {
            try parser.report(
                id_span,
                "'const' declarations must be initialized.",
                // TS1155 走 checker 的 grammar 路径
                .{
                    .help = "Add an initializer, or use 'let' to assign the value later",
                    .checker_grammar = true,
                },
            );
        } else if (is_using) {
            try parser.report(
                id_span,
                try parser.fmt("'{s}' declarations must be initialized.", .{kind.toString()}),
                // TS1155 走 checker 的 grammar 路径
                .{ .help = "Add an initializer with the resource to dispose", .checker_grammar = true },
            );
        }
    }

    if (definite) try ts.checkDefiniteAssignment(parser, id_span, annotated, has_initializer);

    return try parser.tree.addNode(
        .{ .variable_declarator = .{ .id = id, .init = init, .definite = definite } },
        .{ .start = start, .end = end },
    );
}

pub fn canStartBindingIdentifier(tag: TokenTag) bool {
    return tag.isIdentifierLike() and !tag.isUnconditionallyReserved();
}

/// 哪条声明在问起始位 —— 决定 `[` 算不算绑定列表的开头。
pub const BindingList = enum {
    let,
    using,
};

/// tsc 的 `nextTokenIsBindingIdentifierOrStartOfDestructuring`：绑定列表以标识符或 `{`
/// 开头。`[` 只在 `let` 上算起始：`let [a] = x` 不可能是别的写法，而 `using [a] = x`
/// 在 tsc 里是 `using[a]` 的元素访问（实测 CLI 与 sync 都报 2304 而非 TS1492），
/// `using {a} = x` 才是声明。`await using` 与 `using` 同一事实。
pub fn canStartBindingList(tag: TokenTag, kind: BindingList) bool {
    return canStartBindingIdentifier(tag) or tag == .left_brace or
        (kind == .let and tag == .left_bracket);
}

pub fn isLetIdentifier(parser: *Parser) bool {
    std.debug.assert(parser.at(.let));
    const next = parser.peekAhead();
    return !canStartBindingList(next.tag, .let);
}

pub fn isUsingIdentifier(parser: *Parser) bool {
    std.debug.assert(parser.at(.using));
    const next = parser.peekAhead();
    // [+Using] using [no LineTerminator here] BindingList
    return next.hasLineTerminatorBefore() or !canStartBindingList(next.tag, .using);
}

/// Returns whether `await using x` on one line heads an `AwaitUsingDeclaration` under [+Await].
pub fn isAwaitUsingDeclarationAhead(parser: *Parser) bool {
    std.debug.assert(parser.at(.await));

    var peek = parser.beginPeek();
    defer peek.end();

    const using_token = peek.next();
    if (using_token.tag != .using or using_token.hasLineTerminatorBefore()) return false;
    const binding = peek.next();
    return !binding.hasLineTerminatorBefore() and canStartBindingList(binding.tag, .using) and
        parser.readAwait(.enabled);
}
