const std = @import("std");
const ast = @import("../ast.zig");
const Token = @import("../token.zig").Token;
const TokenTag = @import("../token.zig").TokenTag;
const Parser = @import("../parser.zig").Parser;
const Error = @import("../parser.zig").Error;

const expressions = @import("expressions.zig");
const variables = @import("variables.zig");
const literals = @import("literals.zig");
const patterns = @import("patterns.zig");
const functions = @import("functions.zig");
const class = @import("class.zig");
const for_loop = @import("for_loop.zig");
const modules = @import("modules.zig");
const ts_types = @import("ts/types.zig");
const ts_decl = @import("ts/statements.zig");
const dialect = @import("../dialect.zig");

pub fn parseStatement(parser: *Parser, body: Parser.BodyKind) Error!?ast.NodeIndex {
    const head_span = parser.current_token.span;
    // 本语句的诊断从这里开始：语句层规则要插到表达式已经报过的诊断之前
    const statement_diagnostics = parser.diagnostics.items.len;
    try parser.descend();
    defer parser.ascend();

    parser.context.directive_prologue = parser.context.directive_prologue and
        parser.at(.string_literal);

    if (comptime dialect.has(.statement)) {
        if (try dialect.at(.statement, parser, .{})) |statement| return statement;
    }

    if (parser.at(.identifier)) return ts_decl.afterStatement(
        parser,
        try parseExpressionOrLabeledStatementOrDirective(parser),
        body,
        head_span,
        statement_diagnostics,
        false,
    );

    var decorators = if (parser.at(.at))
        try parseStatementDecorators(parser) orelse return null
    else
        ast.IndexRange.empty;
    const leading_decorators = decorators.len != 0;
    const statement = switch (parser.current_token.tag) {
        .await => parseAwaitUsingOrExpression(parser),
        // JS 里的 `import x = ...` 走 TS 的 import 别名声明，好让 TS8002 落在码上
        .import => checkImportExportPosition(parser, if (!parser.tree.isTs() and
            ts_decl.isStartOfDeclaration(parser))
            try ts_decl.parseTsDeclaration(parser, ts_decl.placementOf(body), head_span.start, head_span, &decorators)
        else switch (parser.peekAhead().tag) {
            .left_paren, .dot => try parseExpressionStatement(parser),
            else => try modules.parseImportDeclaration(parser, null, null),
        }, body, head_span, statement_diagnostics),
        .async => parseAsyncFunctionOrExpression(parser),
        // `.js` 里带注解的变量声明按 TS 声明读，好让 TS8010 落在码上
        .@"var" => if (ts_decl.isJsAnnotatedVariableHead(parser))
            ts_decl.parseTsDeclaration(parser, ts_decl.placementOf(body), head_span.start, head_span, &decorators)
        else
            variables.parseVariableDeclaration(parser, .{}, null),
        .@"const" => if (ts_decl.isConstEnumHead(parser.peekAhead()) or
            ts_decl.isJsAnnotatedVariableHead(parser))
            ts_decl.parseTsDeclaration(parser, ts_decl.placementOf(body), head_span.start, head_span, &decorators)
        else
            variables.parseVariableDeclaration(parser, .{}, null),
        .let => if (variables.isLetIdentifier(parser))
            parseExpressionStatement(parser)
        else if (ts_decl.isJsAnnotatedVariableHead(parser))
            ts_decl.parseTsDeclaration(parser, ts_decl.placementOf(body), head_span.start, head_span, &decorators)
        else
            variables.parseVariableDeclaration(parser, .{}, null),
        .using => if (variables.isUsingIdentifier(parser))
            parseExpressionStatement(parser)
        else
            variables.parseVariableDeclaration(parser, .{}, null),
        .function => functions.parseFunction(parser, .{}, null),
        .class => if (decorators.len == 0)
            class.parseClass(parser, .{}, null)
        else
            class.parseClass(parser, .{ .decorators = decorators, .head_span = head_span }, head_span.start),
        .type, .interface, .@"enum", .namespace, .module, .global, .declare, .abstract => blk: {
            if (decorators.len != 0 and (parser.at(.declare) or parser.at(.abstract)) and
                class.isClassModifiersNext(parser))
            {
                if (parser.at(.declare) and ts_decl.placementOf(body) == .nested and
                    ts_decl.fileIsTs(parser) and !ts_decl.skipsEarlyErrors(parser))
                {
                    try ts_decl.reportModifiersHere(parser, parser.current_token.span);
                }
                break :blk class.parseClass(parser, .{
                    .decorators = decorators,
                    .head_span = head_span,
                    .placement = ts_decl.placementOf(body),
                }, head_span.start);
            }
            // 保留字当 interface 名的恢复：tsc 解析成声明、名字的错误留给类型检查
            if (ts_decl.isStartOfDeclaration(parser) or
                ts_decl.isInterfaceWithReservedName(parser))
            {
                const declaration = try ts_decl.parseTsDeclaration(
                    parser,
                    ts_decl.placementOf(body),
                    head_span.start,
                    head_span,
                    &decorators,
                ) orelse break :blk null;
                // 默认导出的表达式与 `export default` 开头那条同一条位置规则，走同一个
                // 入口；默认导出的是声明时位置错误归修饰符那条（见 parseTsDeclaration）
                if (ts_decl.isDefaultExportAssignment(parser, parser.tree.data(declaration))) {
                    break :blk checkImportExportPosition(
                        parser,
                        declaration,
                        body,
                        head_span,
                        statement_diagnostics,
                    );
                }
                break :blk declaration;
            }
            break :blk parseExpressionOrLabeledStatementOrDirective(parser);
        },
        .@"export" => checkImportExportPosition(
            parser,
            try modules.parseExportDeclaration(parser, body, &decorators),
            body,
            head_span,
            statement_diagnostics,
        ),
        .@"if" => parseIfStatement(parser),
        .@"switch" => parseSwitchStatement(parser),
        .@"for" => for_loop.parseForStatement(parser),
        .@"while" => parseWhileStatement(parser),
        .do => parseDoWhileStatement(parser),
        .with => parseWithStatement(parser),
        .@"break" => parseBreakOrContinueStatement(parser, .@"break"),
        .@"continue" => parseBreakOrContinueStatement(parser, .@"continue"),
        .@"return" => parseReturnStatement(parser),
        .throw => parseThrowStatement(parser),
        .@"try" => parseTryStatement(parser),
        .left_brace => blk: {
            const block = try parseBlockStatement(parser) orelse break :blk null;
            // `{ a, b } = value;` — tsc reports TS2809 on the '=' and keeps parsing;
            // consume the assignment so the statement and the rest of the file survive.
            if (parser.current_token.tag == .assign) {
                try parser.report(
                    parser.current_token.span,
                    "Declaration or statement expected. This '=' follows a block of statements, so" ++
                        " if you intended to write a destructuring assignment, you might need to" ++
                        " wrap the whole assignment in parentheses.",
                    .{
                        .help = "Wrap the assignment in parentheses: '({ a, b } = value)'",
                        .parse_error = true,
                    },
                );
                try parser.advance() orelse break :blk block;
                _ = try expressions.parseAssignment(parser) orelse break :blk block;
                _ = try parser.eatSemicolon(parser.prev_token_end) orelse break :blk block;
            }
            break :blk block;
        },
        .debugger => parseDebuggerStatement(parser),
        .semicolon => parser.leaf(.{ .empty_statement = .{} }),
        else => parseExpressionOrLabeledStatementOrDirective(parser),
    };
    const node = try statement;
    if (decorators.len != 0)
        try parser.recordStatementDecorators(decorators, node, body);
    return ts_decl.afterStatement(parser, node, body, head_span, statement_diagnostics, leading_decorators);
}

pub fn parseSingleStatement(parser: *Parser) Error!?ast.NodeIndex {
    return parseSingleStatementWithClassCheck(parser, true);
}

fn parseSingleStatementWithClassCheck(parser: *Parser, check_class: bool) Error!?ast.NodeIndex {
    const head = parser.current_token.span;
    const from = parser.diagnostics.items.len;
    const saved_single = parser.single_statement_start;
    parser.single_statement_start = if (check_class) head.start else null;
    defer parser.single_statement_start = saved_single;
    const statement = try parseStatement(parser, .single) orelse return null;
    // 单语句位置不是列表，重载集合由 ts_rules 管的那些容器看不到它，TS2391 在这里补
    try ts_decl.reportMissingImplementation(parser, statement);
    // 旧实现在这里对 `declare` 放行，那会吞掉上游的位置诊断；上游照报，tsc 多报的部分
    // 由消费方筛掉

    const tree = &parser.tree;
    const span = tree.span(statement);

    const code: u16, const end: u32, const message: []const u8 = switch (tree.data(statement)) {
        .function => |function| .{
            0,
            tree.span(function.params).end,
            if (function.async and function.generator)
                "Async generators can only be declared at the top level or inside a block"
            else if (function.async)
                "Async functions can only be declared at the top level or inside a block"
            else if (function.generator)
                "Generators can only be declared at the top level or inside a block"
            else
                return statement,
        },
        .class => |declaration| {
            if (!check_class) return statement;
            const at = if (declaration.id == .null) head else tree.span(declaration.id);
            if (ts_decl.skipsEarlyErrors(parser)) {
                // tsc 不进 with 的 body；纯 JS 仍要拒绝 ECMAScript 不允许的单语句类。
                if (!ts_decl.fileIsTs(parser)) try parser.report(
                    .{ .start = span.start, .end = if (declaration.id == .null) span.end else at.end },
                    "Classes can only be declared at the top level or inside a block",
                    .{ .help = "Wrap the declaration in a block" },
                );
            } else try parser.reportBefore(
                parser.insertionBefore(from, at),
                at,
                "'class' declarations can only be declared inside a block.",
                .{ .code = 1156, .help = "Wrap the declaration in a block", .checker_grammar = true },
            );
            return statement;
        },
        .variable_declaration => |declaration| switch (declaration.kind) {
            .@"var" => return statement,
            else => |kind| .{
                1156,
                span.end,
                try parser.fmt("'{s}' declarations can only be declared inside a block.", .{
                    kind.toString(),
                }),
            },
        },
        else => return statement,
    };

    try parser.report(
        .{ .start = span.start, .end = end },
        message,
        .{ .code = code, .help = "Wrap the declaration in a block" },
    );
    return statement;
}

fn parseParenthesizedHead(
    parser: *Parser,
    comptime open_message: []const u8,
    comptime close_message: []const u8,
) Error!?ast.NodeIndex {
    if (!try parser.expect(.left_paren, open_message, null)) return null;
    const expression = try expressions.parseFull(parser) orelse return null;
    if (!try parser.expect(.right_paren, close_message, null)) return null;
    return expression;
}

fn checkImportExportPosition(
    parser: *Parser,
    statement: ?ast.NodeIndex,
    body: Parser.BodyKind,
    head_span: ast.Span,
    from: usize,
) Error!?ast.NodeIndex {
    const node = statement orelse return null;
    const data = parser.tree.data(node);
    const span = parser.tree.span(node);
    std.debug.assert(span.start < span.end);
    // TS1316 来自 parser，`with` 的 body 里也照报；模块 block 里的那条由该 block
    // 的 export 检查按源码顺序报，只有 with 把那个检查停掉时在这里补
    if (data == .ts_namespace_export_declaration) {
        // TS1316 是 TS 专属的规则，`.js` 里一条都不报
        if (!ts_decl.fileIsTs(parser)) return node;
        const block_handles = body == .module_block and !ts_decl.skipsEarlyErrors(parser);
        if (body != .program and !block_handles) try parser.report(
            span,
            ts_decl.global_export_outside_module,
            .{ .code = 1316 },
        );
        return node;
    }
    const outside_module = switch (data) {
        .import_declaration => "Cannot use an import declaration outside a module",
        .export_named_declaration, .export_single_declaration => "Cannot use an export declaration outside a module",
        .export_default_declaration => "Cannot use 'export default' outside a module",
        .export_all_declaration => "Cannot use 'export *' outside a module",
        else => return node,
    };
    if (body == .module_block) std.debug.assert(parser.tree.isTs());

    // JS 的 TS1473 / TS1474 锚语句的首个标记；带声明的 export 走 TS1184。
    const ts_file = ts_decl.fileIsTs(parser);
    const nested = switch (data) {
        .import_declaration => if (ts_file)
            "An import declaration can only be used at the top level of a module."
        else
            "An import declaration can only be used at the top level of a module.",
        .export_named_declaration, .export_single_declaration, .export_all_declaration => if (ts_file)
            "An export declaration can only be used at the top level of a namespace or module."
        else
            "An export declaration can only be used at the top level of a module.",
        .export_default_declaration => if (ts_file)
            "A default export must be at the top level of a file or module declaration."
        else
            "A default export must be at the top level of a file or module declaration.",
        else => return node,
    };

    switch (body) {
        .program => if (!parser.tree.isModule()) try parser.report(span, outside_module, .{}),
        .module_block => {},
        // tsc 的 binder 不进入 `with` 的 body，这四条在那里一条都不报。
        .function, .other, .single => if (!ts_decl.skipsEarlyErrors(parser)) {
            switch (data) {
                // tsc 的 TS1258 只给默认导出的表达式（export assignment）：默认导出的是
                // 声明时归修饰符那条（`{ export default class C {} }` 只剩 TS1184）
                .export_default_declaration => |default| if (parser.tree.data(default.declaration).isExpression()) {
                    // tsc 的 TS1258 锚语句的第一个修饰符（`declare export default 0` 报在
                    // `declare` 上），且排在表达式自己的诊断之前
                    try parser.reportBefore(
                        parser.insertionBefore(from, parser.tree.span(default.declaration)),
                        head_span,
                        nested,
                        .{
                            .code = ts_decl.codes.default_export_placement,
                            .checker_grammar = true,
                        },
                    );
                },
                // tsc 的 TS1233 只给没有声明的 export：带声明的那条由修饰符规则报
                // （TS1184），两条不并存。锚点是语句的第一个标记 —— 装饰器写在前面时
                // 就是那个 `@`
                .export_single_declaration => {},
                .export_named_declaration, .export_all_declaration => try parser.report(head_span, nested, .{
                    .code = if (ts_file)
                        ts_decl.codes.export_declaration_placement
                    else
                        ts_decl.codes.js_export_declaration_placement,
                    .checker_grammar = true,
                }),
                .import_declaration => try parser.report(if (ts_file) span else head_span, nested, .{
                    .code = if (ts_file) 0 else ts_decl.codes.js_import_declaration_placement,
                    .checker_grammar = true,
                }),
                else => unreachable,
            }
        },
    }
    return node;
}

noinline fn parseStatementDecorators(parser: *Parser) Error!?ast.IndexRange {
    const decorators = try class.parseDecorators(parser, .empty) orelse return null;
    if (!decoratedHeadStartsDeclaration(parser)) {
        try reportDeclarationExpected(parser, decorators);
        if (parser.at(.eof)) return null;
        return .empty;
    }
    return decorators;
}

pub fn reportDeclarationExpected(parser: *Parser, decorators: ast.IndexRange) Error!void {
    // tsc 锚在最后一个装饰器的末尾，不含后面的空白或注释。
    const nodes = parser.tree.extra(decorators);
    const after = parser.tree.span(nodes[nodes.len - 1]).end;
    try parser.report(.{ .start = after, .end = after }, "Declaration expected.", .{
        .code = 1146,
        .parse_error = true,
    });
}

/// tsc 也把 `@d let;` 和 `@d import.meta;` 的关键字认作声明头。
pub fn decoratedHeadStartsDeclaration(parser: *Parser) bool {
    return switch (parser.current_token.tag) {
        .@"var", .let, .@"const", .using, .function, .class => true,
        .type, .interface, .@"enum", .namespace, .module, .global => true,
        .import, .@"export" => true,
        // `declare` 只有后面跟着一个声明头时才是修饰符（`@dec declare var n;`）；
        // 单独一个 `declare` 起不了声明，tsc 报 TS1146（实测 7.1.0-beta）
        .declare => ts_decl.isStartOfDeclaration(parser),
        .abstract => class.isClassModifiersNext(parser),
        // `async` 只和函数一起构成声明头；`await` 只在 `using` 前面
        .async => blk: {
            const next = parser.peekAhead();
            break :blk next.tag == .function and !next.hasLineTerminatorBefore();
        },
        .await => variables.isAwaitUsingDeclarationAhead(parser),
        else => false,
    };
}

const ExpressionStatementHead = struct {
    token: Token,
    numeric_suffix: bool,

    inline fn read(parser: *const Parser) ExpressionStatementHead {
        return .{ .token = parser.current_token, .numeric_suffix = parser.atNumericSuffix() };
    }
};

fn parseExpressionOrLabeledStatementOrDirective(parser: *Parser) Error!?ast.NodeIndex {
    const head = ExpressionStatementHead.read(parser);
    const expression = try expressions.parseFull(parser) orelse return null;
    const data = parser.tree.data(expression);

    if (parser.context.directive_prologue and data == .string_literal) {
        const span = parser.tree.span(expression);
        const end = try parser.eatStatementSemicolon(span.end);
        return try parser.tree.addNode(.{
            .directive = .{
                .expression = expression,
                // "use strict" recognition matches exact code units, not the decoded value
                .value = parser.tree.sourceSlice(span.start + 1, span.end - 1),
            },
        }, .{ .start = span.start, .end = end });
    }
    if (data == .identifier_reference and parser.at(.colon)) {
        return parseLabeledStatement(parser, expression);
    }
    return @call(.always_inline, finishExpressionStatement, .{ parser, expression, head });
}

fn parseExpressionStatement(parser: *Parser) Error!?ast.NodeIndex {
    const head = ExpressionStatementHead.read(parser);
    const expression = try expressions.parseFull(parser) orelse return null;
    return finishExpressionStatement(parser, expression, head);
}

fn finishExpressionStatement(
    parser: *Parser,
    expression: ast.NodeIndex,
    head: ExpressionStatementHead,
) Error!?ast.NodeIndex {
    const span = parser.tree.span(expression);
    const split_initializer = parser.takeSplitInitializerTail(span.start);
    const end = blk: {
        if (!parser.at(.semicolon) and !parser.canInsertSemicolon()) {
            if (split_initializer and parser.at(.left_brace) and parser.tree.data(expression) == .identifier_reference) {
                try parser.report(span, "Unexpected keyword or identifier.", .{ .code = 1434, .parse_error = true });
                break :blk span.end;
            }
            if (parser.tree.isTs() and try recoverNumericStatementBoundary(parser, head, expression, span)) {
                break :blk span.end;
            }
        }
        break :blk try parser.eatStatementSemicolon(span.end);
    };
    return try parser.tree.addNode(
        .{ .expression_statement = .{ .expression = expression } },
        .{ .start = span.start, .end = end },
    );
}

noinline fn recoverNumericStatementBoundary(
    parser: *Parser,
    head: ExpressionStatementHead,
    expression: ast.NodeIndex,
    span: ast.Span,
) Error!bool {
    if (span.start != head.token.span.start or span.end != head.token.span.end) return false;
    switch (parser.tree.data(expression)) {
        .identifier_reference => {
            if (parser.current_token.tag.isNumericLiteral()) switch (head.token.tag) {
                .declare => return true,
                .type => {
                    try ts_decl.reportInvalidNumericTypeAliasName(parser);
                    return true;
                },
                else => {},
            };
            // 普通标识符的缺分号诊断会锚在自身；扫描后缀时已解释过这个位置。
            return head.numeric_suffix and head.token.tag == .identifier and
                !parser.lexer.state.after_numeric_suffix;
        },
        .numeric_literal, .bigint_literal => {
            // tsc 扫到数字时就报告词法后缀；若前一条语句随后在数字处报错，
            // 后缀不再是最后一个解释过的位置，分号期望不能被它吞掉。
            if (!parser.atNumericSuffix() or class.reportedHere(parser, span)) {
                try parser.report(parser.current_token.span, "';' expected.", .{ .code = 1005, .parse_error = true });
            }
            return true;
        },
        else => return false,
    }
}

noinline fn parseAwaitUsingOrExpression(parser: *Parser) Error!?ast.NodeIndex {
    if (!variables.isAwaitUsingDeclarationAhead(parser)) {
        return parseExpressionOrLabeledStatementOrDirective(parser);
    }
    const start = try parser.take(.await) orelse return null;
    return variables.parseVariableDeclaration(parser, .{ .await_using = true }, start);
}

noinline fn parseAsyncFunctionOrExpression(parser: *Parser) Error!?ast.NodeIndex {
    const next = parser.peekAhead();
    if (next.tag != .function or next.hasLineTerminatorBefore()) {
        return parseExpressionOrLabeledStatementOrDirective(parser);
    }
    const start = try parser.take(.async) orelse return null;
    return functions.parseFunction(parser, .{ .is_async = true }, start);
}

// https://tc39.es/ecma262/#sec-labelled-statements
fn parseLabeledStatement(parser: *Parser, identifier: ast.NodeIndex) Error!?ast.NodeIndex {
    const span = parser.tree.span(identifier);
    const name = parser.tree.data(identifier).identifier_reference.name;
    const label = try parser.tree.addNode(.{ .label_identifier = .{ .name = name } }, span);

    _ = try parser.take(.colon) orelse return null;
    const body_diagnostics = parser.diagnostics.items.len;
    // 标签本身不引入类的位置限制；只有它所在的单语句位置把限制传给被标记的类。
    const body = try parseSingleStatementWithClassCheck(parser, parser.single_statement_start == span.start) orelse return null;
    // TS1344 锚在 label 上，排在 body 自己的诊断之前。
    if (ts_decl.declaresSomething(parser.tree.data(body))) {
        try parser.reportBefore(
            body_diagnostics,
            span,
            "A label is not allowed here.",
            .{ .code = 1344 },
        );
    }
    return try parser.finishAt(span.start, body, .{
        .labeled_statement = .{ .label = label, .body = body },
    });
}

// https://tc39.es/ecma262/#prod-BlockStatement
fn parseBlockStatement(parser: *Parser) Error!?ast.NodeIndex {
    const start = parser.current_token.span.start;
    if (!try parser.expect(.left_brace, "Expected '{' to start the block", null)) return null;

    const body = try @call(.always_inline, Parser.parseBody, .{ parser, .right_brace, .other });
    if (!try parser.expect(
        .right_brace,
        "Expected '}' to close the block",
        "Check that every '{' in the block has a matching '}'",
    )) return null;
    return try parser.finish(start, .{ .block_statement = .{ .body = body } });
}

// https://tc39.es/ecma262/#sec-switch-statement
noinline fn parseSwitchStatement(parser: *Parser) Error!?ast.NodeIndex {
    const start = try parser.take(.@"switch") orelse return null;
    const discriminant = try parseParenthesizedHead(
        parser,
        "Expected '(' after 'switch'",
        "Expected ')' after the 'switch' expression",
    ) orelse return null;
    if (!try parser.expect(.left_brace, "Expected '{' to start the 'switch' body", null)) {
        return null;
    }

    const cases = parser.list();
    defer cases.deinit();
    while (parser.at(.case) or parser.at(.default)) {
        if (try parseSwitchCase(parser)) |case| {
            try cases.append(case);
        } else {
            // a failed case parks the cursor on a lexical error, resync so the loop cannot spin
            try parser.recover(.right_brace);
        }
    }
    const case_nodes = try cases.finish();

    if (!try parser.expect(.right_brace, "Expected '}' to close the 'switch' body", null)) {
        return null;
    }
    return try parser.finish(start, .{
        .switch_statement = .{ .discriminant = discriminant, .cases = case_nodes },
    });
}

fn parseSwitchCase(parser: *Parser) Error!?ast.NodeIndex {
    const start = parser.current_token.span.start;
    const is_default = parser.at(.default);
    try parser.advance() orelse return null;
    const test_expr: ast.NodeIndex = if (is_default)
        .null
    else
        try expressions.parseFull(parser) orelse return null;

    var end = parser.current_token.span.end;
    const colon_message = if (is_default)
        "Expected ':' after 'default'"
    else
        "Expected ':' after the 'case' expression";
    if (!try parser.expect(.colon, colon_message, null)) return null;

    const consequent = parser.list();
    defer consequent.deinit();
    while (!parser.at(.case) and !parser.at(.default) and !parser.at(.right_brace) and
        !parser.at(.eof))
    {
        const statement = try parseStatement(parser, .single) orelse break;
        end = parser.tree.span(statement).end;

        const data = parser.tree.data(statement);
        if (data == .variable_declaration) {
            const kind = data.variable_declaration.kind;
            if (kind == .using or kind == .await_using) try parser.report(
                parser.tree.span(statement),
                try parser.fmt(
                    "'{s}' declarations are not allowed in 'case' or 'default' clauses" ++
                        " unless contained within a block.",
                    .{kind.toString()},
                ),
                .{
                    .help = "Wrap the clause body in a block",
                    .checker_grammar = true,
                },
            );
        }
        try consequent.append(statement);
    }

    return try parser.tree.addNode(
        .{ .switch_case = .{ .@"test" = test_expr, .consequent = try consequent.finish() } },
        .{ .start = start, .end = end },
    );
}

// https://tc39.es/ecma262/#sec-if-statement
fn parseIfStatement(parser: *Parser) Error!?ast.NodeIndex {
    const start = try parser.take(.@"if") orelse return null;
    const test_expr = try parseParenthesizedHead(
        parser,
        "Expected '(' after 'if'",
        "Expected ')' after the 'if' condition",
    ) orelse return null;
    const consequent = try parseSingleStatement(parser) orelse return null;
    const alternate: ast.NodeIndex = if (try parser.eat(.@"else") orelse return null)
        try parseSingleStatement(parser) orelse return null
    else
        .null;

    return try parser.finishAt(start, if (alternate != .null) alternate else consequent, .{
        .if_statement = .{ .@"test" = test_expr, .consequent = consequent, .alternate = alternate },
    });
}

// https://tc39.es/ecma262/#sec-while-statement
fn parseWhileStatement(parser: *Parser) Error!?ast.NodeIndex {
    const start = try parser.take(.@"while") orelse return null;
    const test_expr = try parseParenthesizedHead(
        parser,
        "Expected '(' after 'while'",
        "Expected ')' after the 'while' condition",
    ) orelse return null;
    const body = try parseSingleStatement(parser) orelse return null;
    return try parser.finishAt(start, body, .{
        .while_statement = .{ .@"test" = test_expr, .body = body },
    });
}

// https://tc39.es/ecma262/#sec-do-while-statement
noinline fn parseDoWhileStatement(parser: *Parser) Error!?ast.NodeIndex {
    const start = try parser.take(.do) orelse return null;
    const body = try parseSingleStatement(parser) orelse return null;
    if (!try parser.expect(.@"while", "Expected 'while' after the 'do' body", null)) return null;
    const test_expr = try parseParenthesizedHead(
        parser,
        "Expected '(' after 'while'",
        "Expected ')' after the 'while' condition",
    ) orelse return null;

    // ASI always inserts a semicolon after the `)` of do-while
    _ = try parser.eat(.semicolon) orelse return null;
    return try parser.finish(start, .{
        .do_while_statement = .{ .body = body, .@"test" = test_expr },
    });
}

// https://tc39.es/ecma262/#sec-with-statement
noinline fn parseWithStatement(parser: *Parser) Error!?ast.NodeIndex {
    const start = try parser.take(.with) orelse return null;
    const object = try parseParenthesizedHead(
        parser,
        "Expected '(' after 'with'",
        "Expected ')' after the 'with' object",
    ) orelse return null;
    // tsc 的 binder 不进入 with 的 body，那批 early error 在整棵子树里都不报
    const saved_with_body = parser.ts_context.with_body;
    defer parser.ts_context.with_body = saved_with_body;
    parser.ts_context.with_body = true;
    const body = try parseSingleStatement(parser) orelse return null;
    return try parser.finishAt(start, body, .{
        .with_statement = .{ .object = object, .body = body },
    });
}

// https://tc39.es/ecma262/#sec-break-statement
// https://tc39.es/ecma262/#sec-continue-statement
fn parseBreakOrContinueStatement(
    parser: *Parser,
    comptime keyword: TokenTag,
) Error!?ast.NodeIndex {
    const start = try parser.take(keyword) orelse return null;
    // break [no LineTerminator here] LabelIdentifier
    const label: ast.NodeIndex = if (parser.canInsertSemicolon() or parser.at(.semicolon))
        .null
    else
        try literals.parseLabelIdentifier(parser) orelse return null;

    return parser.finishStatement(start, switch (keyword) {
        .@"break" => .{ .break_statement = .{ .label = label } },
        .@"continue" => .{ .continue_statement = .{ .label = label } },
        else => comptime unreachable,
    });
}

// https://tc39.es/ecma262/#sec-return-statement
fn parseReturnStatement(parser: *Parser) Error!?ast.NodeIndex {
    const keyword = parser.current_token.span;
    if (!parser.context.@"return") try parser.report(
        keyword,
        "A 'return' statement can only be used within a function body.",
        .{ .help = "Remove the 'return', or move it into a function" },
    );
    try parser.advance() orelse return null;

    // return [no LineTerminator here] Expression?
    const argument: ast.NodeIndex = if (parser.canInsertSemicolon() or parser.at(.semicolon))
        .null
    else
        try expressions.parseFull(parser) orelse return null;
    const end = try parser.eatSemicolon(
        if (argument != .null) parser.tree.span(argument).end else keyword.end,
    ) orelse return null;

    return try parser.tree.addNode(
        .{ .return_statement = .{ .argument = argument } },
        .{ .start = keyword.start, .end = end },
    );
}

// https://tc39.es/ecma262/#sec-throw-statement
fn parseThrowStatement(parser: *Parser) Error!?ast.NodeIndex {
    const start = try parser.take(.throw) orelse return null;
    // throw [no LineTerminator here] Expression
    if (parser.current_token.hasLineTerminatorBefore()) return parser.fail(
        parser.current_token.span,
        "Line break not permitted after 'throw'",
        .{ .help = "Put the thrown expression on the same line as 'throw'" },
    );

    const argument = try expressions.parseFull(parser) orelse return null;
    const end = try parser.eatStatementSemicolon(parser.tree.span(argument).end);
    return try parser.tree.addNode(
        .{ .throw_statement = .{ .argument = argument } },
        .{ .start = start, .end = end },
    );
}

// https://tc39.es/ecma262/#sec-try-statement
noinline fn parseTryStatement(parser: *Parser) Error!?ast.NodeIndex {
    const start = try parser.take(.@"try") orelse return null;
    const block = try parseBlockStatement(parser) orelse return null;
    const handler: ast.NodeIndex = if (parser.at(.@"catch"))
        try parseCatchClause(parser) orelse return null
    else
        .null;
    const finalizer: ast.NodeIndex = if (try parser.eat(.finally) orelse return null)
        try parseBlockStatement(parser) orelse return null
    else
        .null;

    if (handler == .null and finalizer == .null) {
        return parser.failExpected("Expected 'catch' or 'finally' after the 'try' block", .{});
    }
    return try parser.finish(start, .{
        .try_statement = .{ .block = block, .handler = handler, .finalizer = finalizer },
    });
}

// https://tc39.es/ecma262/#prod-Catch
fn parseCatchClause(parser: *Parser) Error!?ast.NodeIndex {
    const start = try parser.take(.@"catch") orelse return null;

    var param: ast.NodeIndex = .null;
    if (try parser.eat(.left_paren) orelse return null) {
        param = try patterns.parseBindingPattern(parser) orelse return null;
        if (parser.tree.isTs() and parser.at(.colon)) {
            param = try ts_types.parsePatternTypeAnnotation(parser, param) orelse return null;
        }
        if (!try parser.expect(.right_paren, "Expected ')' after the 'catch' parameter", null)) {
            return null;
        }
    }

    const body = try parseBlockStatement(parser) orelse return null;
    return try parser.finish(start, .{ .catch_clause = .{ .param = param, .body = body } });
}

// https://tc39.es/ecma262/#sec-debugger-statement
fn parseDebuggerStatement(parser: *Parser) Error!?ast.NodeIndex {
    const start = try parser.take(.debugger) orelse return null;
    return parser.finishStatement(start, .{ .debugger_statement = .{} });
}
