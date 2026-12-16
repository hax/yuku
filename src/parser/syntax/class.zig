const std = @import("std");
const ast = @import("../ast.zig");
const Parser = @import("../parser.zig").Parser;
const Error = @import("../parser.zig").Error;
const TokenTag = @import("../token.zig").TokenTag;

const literals = @import("literals.zig");
const functions = @import("functions.zig");
const expressions = @import("expressions.zig");
const object = @import("object.zig");
const ts = @import("ts/types.zig");
const ts_decl = @import("ts/statements.zig");
const static_semantics = @import("spec").static_semantics;

pub const ParseClassOptions = struct {
    is_expression: bool = false,
    is_default_export: bool = false,
    is_declare: bool = false,
    is_abstract: bool = false,
    decorators: ast.IndexRange = .empty,
    /// 装饰器 / `export` 之后的修饰符仍走同一条声明头规则：位置与是否已带 export
    /// 决定 TS1184 是否让顺序诊断让位，`modifier_order` 延续 `export` / 装饰器之前的扫描。
    placement: ts_decl.Placement = .file,
    exported: bool = false,
    modifier_order: ts_decl.ModifierOrder = .{},
};

pub fn parseDecorators(parser: *Parser, leading: ast.IndexRange) Error!?ast.IndexRange {
    const decorators = parser.list();
    defer decorators.deinit();
    for (parser.tree.extra(leading)) |decorator| try decorators.append(decorator);

    while (parser.at(.at)) {
        const start = try parser.take(.at) orelse return null;
        const expression = try expressions.parseLeftHandSideExpression(parser, .decorator) orelse
            return null;
        try decorators.append(try parser.finishAt(start, expression, .{
            .decorator = .{ .expression = expression },
        }));
    }
    return try decorators.finish();
}

pub fn parseDecoratedClass(parser: *Parser, options: ParseClassOptions) Error!?ast.NodeIndex {
    std.debug.assert(parser.at(.at));
    const start = parser.current_token.span.start;
    var decorated = options;
    decorated.decorators = try parseDecorators(parser, .empty) orelse return null;
    return parseClass(parser, decorated, start);
}

/// https://tc39.es/ecma262/#sec-class-definitions
pub fn parseClass(
    parser: *Parser,
    options: ParseClassOptions,
    start_from_param: ?u32,
) Error!?ast.NodeIndex {
    std.debug.assert(start_from_param != null or
        parser.at(.class) or parser.at(.abstract) or parser.at(.declare));
    const start = start_from_param orelse parser.current_token.span.start;
    const head_span = if (parser.statement_head) |head| blk: {
        if (head.start == start) break :blk head;
        break :blk parser.current_token.span;
    } else parser.current_token.span;
    const short_initializer = options.is_expression and parser.isVariableInitializerClass(start);
    const is_ts = parser.tree.isTs();
    const previous_class_strict = parser.context.class_strict;
    parser.context.class_strict = true;
    defer parser.context.class_strict = previous_class_strict;

    // 类头上的几条 grammar 规则先攒着：tsc 的 checker 在文件有语法错误时一条都不报，
    // 类自己范围里能判定的那部分要等 body 读完（见 `PendingRules.flush`）
    var rules: PendingRules = .{ .parser = parser, .from = parser.diagnostics.items.len };
    defer rules.deinit();

    var is_abstract = options.is_abstract;
    var is_declare = options.is_declare;
    var modifier_order = options.modifier_order;
    if (is_ts and !options.is_expression and isClassModifiersNext(parser)) {
        const ambient_block = options.placement == .module_block and parser.ts_context.ambient;
        while (!parser.at(.class)) {
            const tag = parser.current_token.tag;
            std.debug.assert(tag == .abstract or tag == .declare);
            if (tag == .abstract) is_abstract = true else is_declare = true;
            modifier_order.see(tag, parser.current_token.span, ambient_block);
            try parser.advance() orelse return null;
        }
        if (modifier_order.violation) |violation| {
            // 命名空间的默认导出在 `default` 处先报 TS1319；嵌套位置的 export 先报
            // TS1184（首修饰符不是 abstract 的 class）
            const namespace_default_export = options.is_default_export and
                options.placement == .module_block and parser.ts_context.namespace_block;
            const suppressed = namespace_default_export or
                (options.placement == .nested and options.exported);
            try ts_decl.reportModifierOrder(parser, violation, suppressed);
        }
    }
    const saved_ambient = parser.ts_context.ambient;
    defer parser.ts_context.ambient = saved_ambient;
    // a JS file parses `declare class` with the modifier reported (TS8009), and
    // nothing about it is ambient there
    if (is_declare and ts_decl.fileIsTs(parser)) parser.ts_context.ambient = true;

    if (!try parser.expect(.class, "Expected 'class'", null)) return null;

    const class_type: ast.ClassType = if (options.is_expression and !options.is_default_export)
        .class_expression
    else
        .class_declaration;

    const id: ast.NodeIndex = if (canStartClassName(parser))
        try literals.parseBindingIdentifier(parser) orelse .null
    else
        .null;

    const numeric_name = id == .null and is_ts and parser.current_token.tag.isNumericLiteral();
    if (id == .null and !numeric_name and !options.is_expression and !options.is_default_export and
        !ts_decl.skipsEarlyErrors(parser))
    {
        try parser.report(
            head_span,
            "A class declaration without the 'default' modifier must have a name.",
            .{ .code = 1211, .help = "Add a name after 'class'", .checker_grammar = true },
        );
    }

    const type_parameters: ast.NodeIndex = if (is_ts) try ts.parseTypeParameters(parser) else .null;

    // `extends Base<T> {` rewinds the instantiation expression and leaves `<T>` here.
    // 子句顺序、条数与尾逗号由 tsc 的 grammar check 报（TS1172 / TS1173 / TS1174 /
    // TS1009），那条 rule 在 checker 层、`with` 的 body 里不报，而且一个类只报第一条：
    // `rules` 跟着整个 heritage 走，谁先成立谁报。tsc 的 `parseHeritageClauses` 两种
    // 子句都读，读到什么顺序都进树，错位与重复只在这里报
    var super_class: ast.NodeIndex = .null;
    var super_type_arguments: ast.NodeIndex = .null;
    // 一个类只留一条 `implements` 列表（tsc 的树里各子句分开）。一条子句时直接用子句
    // 自己的列表，第二条起才按源码顺序攒进临时表、最后进一次 extras：每读一条子句就
    // 并一次会按子句数平方复制索引。
    var implements: ast.IndexRange = .empty;
    var implements_items: std.ArrayList(ast.NodeIndex) = .empty;
    var merging = false;
    defer implements_items.deinit(parser.allocator());
    var heritage_end: ts_decl.HeritageIndexEnd = .{};
    var seen_extends = false;
    var seen_implements = false;
    // tsc 的子句先后规则在 `.js` 里只看 `extends`：重复的 `extends` 照报 TS1172，而
    // `implements` 的重复与错位（TS1175 / TS1173）一条都不报 —— 那边子句整段由 TS8005
    // 报。逐子句的空列表与尾逗号（TS1097 / TS1009）不看语言，但同样在检查的返回点截止。
    const reports_implements_order = ts_decl.fileIsTs(parser);
    // `.js` 里也读 `implements` 子句：tsc 的 parser 不看文件类型，读完由 `checkJSSyntax`
    // 报 TS8005。不读的话关键字后面的标记会被当成类体，连合法的 `extends` 规则一起丢
    while (parser.at(.extends) or parser.at(.implements)) {
        if (parser.at(.extends)) {
            if (seen_extends) {
                try rules.add(parser.current_token.span, .extends_clause_seen);
            } else if (seen_implements) {
                // tsc 的检查在第一条次序错处返回，`.js` 里 TS1173 那条诊断不面世
                // （子句整段已由 TS8005 报过），返回本身照发生：这条 `extends` 与它
                // 后面的子句都不再参与类级规则，包括本子句自己的 TS1174 / TS1009
                if (reports_implements_order) {
                    try rules.add(parser.current_token.span, .extends_after_implements);
                } else {
                    rules.stop();
                }
            }
            seen_extends = true;
            try parseExtendsClause(parser, short_initializer, &super_class, &super_type_arguments, &heritage_end, &rules) orelse
                return null;
        } else {
            // tsc 的 `checkGrammarClassDeclarationHeritageClauses` 按源码顺序逐条看子句，
            // 第二条 `implements` 报 TS1175 就返回：后面的 `extends` 错位因此不再报
            if (seen_implements and reports_implements_order) {
                try rules.add(parser.current_token.span, .implements_clause_seen);
            }
            const clause_start = parser.current_token.span.start;
            const clause_from = parser.diagnostics.items.len;
            var clause_rules: ts_decl.HeritageClauseRules = .{};
            const clause = try ts_decl.parseHeritageClause(
                parser,
                .implements,
                .ts_class_implements,
                &heritage_end,
                &clause_rules,
            ) orelse return null;
            // TS8005：JS 文件里子句整段。这是 tsc 的 jsDiagnostic，不进 parseDiagnostics，
            // 因此不打开 `checker_grammar` 那道闸门（同 TS1206 的 JS 那条）。它排在子句内
            // 部那几条之前：tsc 按位置印，子句的头在它们前面。判据是文件语言：JS 里的
            // `declare class` 会把这棵子树按 TS 读，而那不改变「这个文件是 JS」。
            if (!ts_decl.fileIsTs(parser)) {
                const span: ast.Span = .{ .start = clause_start, .end = parser.prev_token_end };
                try parser.reportBefore(
                    parser.insertionBefore(clause_from, span),
                    span,
                    "'implements' clauses can only be used in TypeScript files.",
                    .{ .code = implements_only_in_ts },
                );
            }
            // 子句自己的 TS1009 / TS1097 与 117x 排在同一条序列里：`extends` 那条先成立
            // 之后，tsc 已经返回，后面子句的这两条不再报
            if (clause_rules.list_empty) |at| try rules.add(at, .implements_list_empty);
            if (clause_rules.trailing_comma) |comma| try rules.add(comma, .trailing_comma);
            if (!seen_implements) {
                implements = clause;
            } else {
                if (!merging) {
                    merging = true;
                    for (parser.tree.extra(implements)) |item| try implements_items.append(
                        parser.allocator(),
                        item,
                    );
                }
                for (parser.tree.extra(clause)) |item| try implements_items.append(
                    parser.allocator(),
                    item,
                );
            }
            seen_implements = true;
        }
    }

    // `implements A<` 把类型实参的期望停在 `}` 上：那个起点已经解释过了，缺 body 的
    // 期望照 tsc 的 `parseErrorAtPosition` 让位，同一个起点只留第一条错误
    if (heritage_end.charged == null and reportedHere(parser, parser.current_token.span)) {
        heritage_end.charged = parser.current_token.span;
    }

    if (merging) implements = try parser.tree.addExtra(implements_items.items);

    const body = try parseClassBody(parser, heritage_end, is_declare) orelse return null;
    try rules.flush();

    return try parser.finish(start, .{ .class = .{
        .type = class_type,
        .decorators = options.decorators,
        .id = id,
        .super_class = super_class,
        .body = body,
        .type_parameters = type_parameters,
        .super_type_arguments = super_type_arguments,
        .implements = implements,
        .declare = is_declare,
        .abstract = is_abstract,
    } });
}

/// `extends A` 或 `extends A, B`：tsc 把子句读成列表，首条目是 super class，其余由
/// checker 报 TS1174。逗号后面没有子句项时那是尾逗号（TS1009），不是又一个父类 ——
/// 没有这一条，`class C extends A, {}` 会把类体当成第二个父类，再为缺 body 报一条。
///
/// 「下一个标记能不能起子句项」只有一条判据：`implements` 子句与接口读同一份列表，
/// 那道规则在 `isStartOfHeritageItem` 里（`{}` 与类体同形，看它后面那个标记）。
fn parseExtendsClause(
    parser: *Parser,
    short_initializer: bool,
    super_class: *ast.NodeIndex,
    super_type_arguments: *ast.NodeIndex,
    heritage_end: *ts_decl.HeritageIndexEnd,
    rules: *PendingRules,
) Error!?void {
    std.debug.assert(parser.at(.extends));
    try parser.advance() orelse return null;

    // 空列表（`extends {}` 把 `{}` 当类体、`extends` 后面直接收在容器结尾）：tsc 照样
    // 建一条空子句，checker 报 TS1097，类体照常读 —— 不能拿 `{` 当父类读掉
    if (!canStartSuperClass(parser)) {
        const at = parser.prev_token_end;
        try rules.add(.{ .start = at, .end = at }, .extends_list_empty);
        return;
    }

    const first = try parseExtendsEntry(parser);
    const entry = first orelse {
        // 表达式读不出来时 tsc 也留着声明（见 `recoverMissingSuperClass`）
        if (try recoverMissingSuperClass(parser, heritage_end)) return;
        return null;
    };
    if (super_class.* == .null) {
        super_class.* = entry.expression;
        super_type_arguments.* = entry.type_arguments;
    }

    while (true) {
        const separator = parser.current_token;
        if (try parser.eat(.comma) orelse return null) {
            if (!canStartSuperClass(parser)) {
                try rules.add(separator.span, .trailing_comma);
                return;
            }
        } else {
            if (reportedHere(parser, separator.span)) return;
            if (separator.tag == .arrow) {
                try reportMissingHeritageComma(parser, separator.span);
                if (short_initializer) {
                    parser.splitInitializerClass();
                    heritage_end.charged = parser.current_token.span;
                    return;
                }
                try parser.advance() orelse return null;
                if (!canStartSuperClass(parser)) {
                    // 箭头后若已到外层分隔符，不再报一条缺类体。
                    switch (parser.current_token.tag) {
                        .comma, .semicolon, .right_paren, .right_bracket, .right_brace => {
                            heritage_end.charged = parser.current_token.span;
                        },
                        else => {},
                    }
                    return;
                }
            } else {
                // 不能为了补逗号把类体或类表达式的外层标记读成 heritage 项。
                if (separator.tag == .left_brace or !canStartSuperClass(parser)) return;
                try reportMissingHeritageComma(parser, separator.span);
            }
        }
        // 公开 AST 只有一个 super 槽：后续项照样解析，不能浮成外层语句。
        const extra_start = parser.current_token.span;
        if (try parseExtendsEntry(parser) == null) {
            if (try recoverMissingSuperClass(parser, heritage_end)) return;
            return null;
        }
        // tsc 的锚点是多出来那条的第一个标记，不是整条表达式：`ns.B` 只盖住 `ns`
        try rules.add(extra_start, .single_super_class);
    }
}

fn reportMissingHeritageComma(parser: *Parser, at: ast.Span) Error!void {
    try parser.report(at, "',' expected.", .{ .code = 1005, .parse_error = true });
}

/// 类头上那几条 tsc 的 grammar check 先攒着，body 读完再决定发不发。
///
/// tsc 的 checker 在文件有语法错误时一条 grammar 规则都不报（语法层的诊断还在），
/// 所以这几条不能像 parse 错那样当场进表：它们打 `checker_grammar`，由文件收尾那道
/// 闸门统一让位 —— 类自己范围里看得见的语法错误和文件里别处的语法错误是同一条事实。
const PendingRules = struct {
    parser: *Parser,
    /// 本类第一条诊断的位置：报告插在这里，tsc 把类的 grammar check 排在成员之前
    from: usize,
    items: std.ArrayList(Rule) = .empty,
    /// 这个类已经报过一条 class 级的：tsc 的 check 报出首条就返回
    reported: bool = false,

    const Rule = struct { span: ast.Span, kind: Kind };

    /// 类头上这几条 tsc 的 grammar 规则，报在 checker 层：`with` 的 body 里 binder 不跑，
    /// 它们在那里一条都不报；文件里有语法错误时也不报（见 `flush`）。空列表一个码两条
    /// 文案（`extends` / `implements`），所以按规则列而不按码列。
    const Kind = enum {
        extends_clause_seen,
        extends_after_implements,
        single_super_class,
        implements_clause_seen,
        trailing_comma,
        extends_list_empty,
        implements_list_empty,

        fn tscCode(self: Kind) u16 {
            return switch (self) {
                .extends_clause_seen => 1172,
                .extends_after_implements => 1173,
                .single_super_class => 1174,
                .implements_clause_seen => 1175,
                .trailing_comma => 1009,
                .extends_list_empty, .implements_list_empty => 1097,
            };
        }

        fn message(self: Kind) []const u8 {
            return switch (self) {
                .extends_clause_seen => "'extends' clause already seen.",
                .extends_after_implements => "'extends' clause must precede 'implements' clause.",
                .single_super_class => "Classes can only extend a single class.",
                .implements_clause_seen => "'implements' clause already seen.",
                .trailing_comma => "Trailing comma not allowed.",
                .extends_list_empty => "'extends' list cannot be empty.",
                .implements_list_empty => "'implements' list cannot be empty.",
            };
        }

        /// 这一位不是按码查表，而是 tsc 那条 check 的两种调用形状：子句顺序错是
        /// `return grammarErrorOnFirstToken(...)`，返回之后整个循环结束；尾逗号与空列表
        /// 走 `checkGrammarHeritageClause(...)`，返回值被丢掉，后面的子句照看。所以它
        /// 是每个发射点自带的控制流事实，和 `checker_grammar` 一样属于发射点。
        fn stopsLaterClauses(self: Kind) bool {
            return switch (self) {
                .trailing_comma, .extends_list_empty, .implements_list_empty => false,
                else => true,
            };
        }
    };

    fn deinit(self: *PendingRules) void {
        self.items.deinit(self.parser.allocator());
    }

    fn add(self: *PendingRules, span: ast.Span, kind: Kind) Error!void {
        // `with` 的 body 里 binder 不跑，这几条在那里一条都不报
        if (ts_decl.skipsEarlyErrors(self.parser)) return;
        if (self.reported) return;
        if (kind.stopsLaterClauses()) self.reported = true;
        try self.items.append(self.parser.allocator(), .{ .span = span, .kind = kind });
    }

    /// 检查在这里返回了，但没有要报的东西：后面的子句不再参与类级规则。`.js` 的
    /// TS1173 走这一条，见 `parseClass`。
    fn stop(self: *PendingRules) void {
        self.reported = true;
    }

    fn flush(self: *PendingRules) Error!void {
        for (self.items.items) |rule| {
            const at = self.parser.insertionBefore(self.from, rule.span);
            try self.parser.reportBefore(at, rule.span, rule.kind.message(), .{
                .code = rule.kind.tscCode(),
                .layer = .semantic,
                .checker_grammar = true,
            });
        }
    }
};

/// tsc 的 TS8005，只在非 TS 文件里发
const implements_only_in_ts: u16 = 8005;
/// tsc 的 TS1042：`async` 修饰符落在一个字段上
const async_on_element: u16 = 1042;

const ExtendsEntry = struct {
    expression: ast.NodeIndex,
    type_arguments: ast.NodeIndex,
};

/// super class 那个位置还能从哪起。子句项判据是共享的（见 `isStartOfHeritageItem`），
/// 但 `extends` 的元素位是表达式：`parseExtendsEntry` 走
/// `parseLeftHandSideExpression`，`implements` / 接口的类型引用位只读名字。两处差三个
/// 标记，都在这里补：
///
/// - `.slash` / `.slash_assign`：这个位置从运算符标记直接起正则表达式
///   （`expressions.zig` 的 `.slash, .slash_assign => parseRegExpLiteral`，`/x/` 与
///   `/=/` 都算）。共享判据里列的是**重扫过**的 `.regex_literal`：`implements` 那边先
///   读名字、到不了正则，这一条只在这里成立。
/// - `.less_than`：类型断言与 JSX 只在表达式位成立，同样读不了名字。
fn canStartSuperClass(parser: *Parser) bool {
    return parser.at(.less_than) or
        parser.at(.slash) or
        parser.at(.slash_assign) or
        ts_decl.isStartOfHeritageItem(parser);
}

/// `extends Base<T>` 里 tsc 把 instance 化成 `Base` + 类型实参：这里同样拆开，好让
/// super class 与它自己的类型实参分开进树。
fn parseExtendsEntry(parser: *Parser) Error!?ExtendsEntry {
    var expression = try ts_decl.parseHeritageEntryExpression(parser) orelse return null;
    var type_arguments: ast.NodeIndex = .null;
    if (parser.tree.isTs()) switch (parser.tree.data(expression)) {
        .ts_instantiation_expression => |inst| {
            expression = inst.expression;
            type_arguments = inst.type_arguments;
        },
        else => if (ts.isAngleOpen(parser.current_token.tag)) {
            type_arguments = try ts.parseTypeArguments(parser);
        },
    };
    return .{ .expression = expression, .type_arguments = type_arguments };
}

/// `class C extends <T>x` 的 `<` 不是表达式的起点，但 tsc 的
/// `parseExpressionWithTypeArguments` 只把「缺表达式」报出来，随后照样读类型实参：
/// 声明留在树里，body 缺了也不再另报一条（`<T>` 后面的 `x {}` 归语句层）。
/// 恢复照这个形状：`<T>` 归这次失败，类体期望让位给恢复停下的位置。
///
/// 只在 `.ts` / `.d.ts` 成立：`.tsx` / `.jsx` 的 `<` 是 JSX 元素，
/// `parsePrimaryExpression` 在读表达式时就已经收下它，到不了这里。
fn recoverMissingSuperClass(
    parser: *Parser,
    heritage_end: *ts_decl.HeritageIndexEnd,
) Error!bool {
    if (!parser.tree.isTs() or parser.tree.isJsx()) return false;
    if (!parser.at(.less_than)) return false;
    // 失败停在 `<` 上：表达式一个标记都没读走，上一条诊断解释的就是这个位置
    if (!reportedHere(parser, parser.current_token.span)) return false;
    _ = try ts.parseTypeArguments(parser);
    heritage_end.charged = parser.current_token.span;
    return true;
}

pub fn isClassModifiersNext(parser: *Parser) bool {
    var peek = parser.beginPeek();
    defer peek.end();

    var seen_declare = false;
    var seen_abstract = false;
    var token = parser.current_token;
    // each modifier at most once bounds the loop
    while (true) {
        const seen = switch (token.tag) {
            .declare => &seen_declare,
            .abstract => &seen_abstract,
            .class => return seen_declare or seen_abstract,
            else => return false,
        };
        if (seen.*) return false;
        seen.* = true;
        token = peek.next();
        if (token.hasLineTerminatorBefore()) return false;
    }
}

pub inline fn isAbstractClassNext(parser: *Parser) bool {
    std.debug.assert(parser.at(.abstract));
    const next = parser.peekAhead();
    return next.tag == .class and !next.hasLineTerminatorBefore();
}

/// `implements` 是类名还是子句头，由它后面那个标记决定：子句项在的时候它是关键字
/// （`implements I`），否则当名字读（`class implements {}`，`.ts` 再报 TS1213 的保留字）。
/// 这条不看文件语言 —— tsc 的 parser 两种语言读同一棵树，`.js` 的 `export default
/// class implements I {}` 同样没有名字、`implements I` 是子句。
inline fn canStartClassName(parser: *Parser) bool {
    const tag = parser.current_token.tag;
    if (!tag.isIdentifierLike() or tag == .extends) return false;
    if (tag == .implements) return !parser.peekAhead().tag.isIdentifierLike();
    return true;
}

/// 坏成员之后的恢复：跳到类体自己的 `}`。成员体里的 `{` 连它自己的 `}` 一起计入，
/// 否则那道 `}` 会被当成类体的结尾，外层容器随后多报一条无关的恢复诊断。
fn skipBrokenMember(parser: *Parser) Error!void {
    var depth: u32 = 0;
    while (!parser.at(.eof)) {
        switch (parser.current_token.tag) {
            .left_brace => depth += 1,
            .right_brace => {
                if (depth == 0) return;
                depth -= 1;
            },
            else => {},
        }
        try parser.advance() orelse return;
    }
}

/// 上一条诊断就落在当前标记上：同一个起点只留第一条错误（tsc 的
/// `parseErrorAtPosition`），缺 body 的期望据此让位。只看最后一条 —— 解释过这个起点
/// 的诊断总是紧邻的那条，遍历整张表会让坏文件上的报告变成二次复杂度。
pub fn reportedHere(parser: *const Parser, token: ast.Span) bool {
    const diagnostics = parser.diagnostics.items;
    if (diagnostics.len == 0) return false;
    return diagnostics[diagnostics.len - 1].span.start == token.start;
}

/// tsc 的 `parseClassBody` 不让声明消失：缺 body 时类照样进树，只在挡路的标记上报
/// 一条期望。那个位置已经解释过（`[}` 的下标恢复停在这里）时不再叠一条，空 body
/// 因此零宽。
///
/// 类自己这里解析不下去时不再另记一个状态：那条失败本身已经是 `parse_error`，文件
/// 收尾的闸门据此让位，和文件里别处的语法错误走同一条路径。
fn parseClassBody(
    parser: *Parser,
    heritage_end: ts_decl.HeritageIndexEnd,
    is_declare: bool,
) Error!?ast.NodeIndex {
    var start = parser.prev_token_end;
    const elements = parser.list();
    defer elements.deinit();
    if (parser.at(.left_brace)) {
        start = try parser.take(.left_brace) orelse return null;
        while (!parser.at(.right_brace) and !parser.at(.eof)) {
            if (try parser.eat(.semicolon) orelse return null) continue;
            // tsc 的成员列表不让一个坏成员带走整个类：跳过坏成员后 body 收在自己的
            // `}` 上。丢下这个 `}` 会让外层容器提前收尾，多出一串与成员无关的恢复诊断
            if (try parseClassElement(parser, is_declare)) |element| {
                try elements.append(element);
            } else {
                try skipBrokenMember(parser);
            }
        }

        if (!try parser.expect(
            .right_brace,
            "Expected '}' to close the class body",
            "Check that every '{' in the class has a matching '}'",
        )) return null;
    } else if (!ts_decl.chargedHere(heritage_end, parser.current_token.span)) {
        if (parser.tree.isTs() and parser.current_token.tag.isNumericLiteral()) {
            try parser.report(parser.current_token.span, "'{' expected.", .{ .code = 1005, .parse_error = true });
        } else try parser.reportExpected("Expected '{' to start the class body", .{});
    }
    return try parser.finish(start, .{ .class_body = .{ .body = try elements.finish() } });
}

fn parseClassElement(parser: *Parser, is_declare: bool) Error!?ast.NodeIndex {
    const is_ts = parser.tree.isTs();
    const start = parser.current_token.span.start;
    const decorators: ast.IndexRange = if (parser.at(.at))
        try parseDecorators(parser, .empty) orelse return null
    else
        .empty;

    if (try tryStaticBlock(parser, decorators)) |block| return block;

    var modifiers: Modifiers = .{};
    var key = try parseModifiers(parser, &modifiers);

    if (key == .null) modifiers.generator = try parser.eat(.star) orelse return null;

    // `get` / `set` / `*` 在索引签名之前就定下了成员种类；带它们的 `[x: T]` 是计算
    // 属性名，缺 `]` 要照报解析错误，只有其余修饰符才落到索引签名上（报 TS1071）
    if (key == .null and modifiers.kind == .method and !modifiers.generator and
        is_ts and parser.at(.left_bracket) and ts.isIndexSignatureStart(parser))
    {
        return parseIndexSignatureElement(parser, start, decorators, modifiers);
    }

    var computed = false;
    if (key == .null) {
        key, computed = try object.parsePropertyKey(parser, .class) orelse return null;
    }

    if (is_ts) switch (parser.current_token.tag) {
        .question => {
            modifiers.optional = true;
            try parser.advance() orelse return null;
        },
        .logical_not => if (!parser.current_token.hasLineTerminatorBefore()) {
            modifiers.definite = true;
            try parser.advance() orelse return null;
        },
        else => {},
    };

    if (!computed) try detectConstructor(parser, key, &modifiers);

    if (parser.at(.left_paren) or (is_ts and parser.at(.less_than))) {
        if (modifiers.accessor and !ts_decl.skipsEarlyErrors(parser)) return parser.fail(
            parser.current_token.span,
            "'accessor' modifier can only appear on a property declaration.",
            .{ .help = "Remove 'accessor', or remove the parameter list", .checker_grammar = true },
        );
        if (modifiers.definite) try parser.report(
            parser.tree.span(key),
            "A method cannot have a definite assignment assertion",
            .{ .help = "Remove the '!'", .parse_error = true },
        );
        return parseMethodDefinition(parser, start, decorators, key, computed, modifiers, is_declare);
    }

    // `*x;` 是解析错误：tsc 读到名字后要 `(`（TS1005），那一条在 `with` 的 body 里照报
    if (modifiers.generator) {
        return parser.failExpected("Expected '(' to start the method parameters", .{});
    }
    // `async x;` 不是：tsc 把它读成带 `async` 修饰符的字段，再在 checker 里报
    // `'async' modifier cannot be used here.`（syntactic 为空）。这条不打开让位闸门，
    // 同文件里前面的 TS1174 照报。声明里的那一份（类的 `declare`、成员的 `declare`、
    // ambient 模块的 body）跳过：tsc 在那里报的是 TS1040 / TS1243，`.js` 的
    // `declare class` 更是一条都不报 —— 那几条跟着抽象成员的放置规则一起未建模，
    // 这里不拿 1042 顶替。
    if (modifiers.async and !is_declare and !modifiers.abstract and !modifiers.declare and
        !parser.ts_context.ambient and !ts_decl.skipsEarlyErrors(parser))
    {
        try parser.report(
            modifiers.async_span.?,
            "'async' modifier cannot be used here.",
            .{ .code = async_on_element, .layer = .semantic, .checker_grammar = true },
        );
    }
    if (modifiers.kind == .constructor) {
        // 裸标识符写法在 tsc 里是 parse 级 TS1005（读成构造函数、缺 `(`），那一条与
        // 修饰符无关，照旧当场失败，锚点就是名字后的那个 token（tsc 的锚点）。字符串名字
        // 是 checker 的字段名规则（TS18006），交给字段那条路：成员照样进树，修饰符先
        // 判错时它让位
        if (parser.tree.data(key) != .string_literal) return parser.failExpected(
            "Expected '(' to start the method parameters",
            .{},
        );
        modifiers.kind = .method;
    }
    if (modifiers.kind != .method) {
        return parser.failExpected("Expected '(' to start the accessor parameters", .{});
    }
    return parsePropertyDefinition(parser, start, decorators, key, computed, modifiers);
}

fn parseIndexSignatureElement(
    parser: *Parser,
    start: u32,
    decorators: ast.IndexRange,
    modifiers: Modifiers,
) Error!?ast.NodeIndex {
    if (decorators.len != 0 and !ts_decl.skipsEarlyErrors(parser)) try parser.report(
        parser.tree.span(parser.tree.extra(decorators)[0]),
        "Decorators cannot be applied to index signatures",
        .{ .help = "Remove the decorator", .checker_grammar = true },
    );

    if ((modifiers.async or modifiers.accessor or modifiers.declare or
        modifiers.abstract or modifiers.override) and !ts_decl.skipsEarlyErrors(parser))
    {
        try parser.report(
            .{ .start = start, .end = parser.current_token.span.end },
            "Index signatures only accept 'readonly', 'static', and accessibility modifiers",
            .{ .checker_grammar = true },
        );
    }

    const node = try ts.parseIndexSignature(parser, start, .{
        .readonly = modifiers.readonly,
        .static = modifiers.static,
    }) orelse return null;

    if (parser.at(.semicolon)) {
        const span = parser.tree.span(node);
        parser.tree.setSpan(node, .{ .start = span.start, .end = parser.current_token.span.end });
        try parser.advance() orelse return null;
    }
    return node;
}

const Modifiers = struct {
    static: bool = false,
    async: bool = false,
    /// `async` token 本身：元素规则报在它上面，不报在名字上。
    async_span: ?ast.Span = null,
    generator: bool = false,
    accessor: bool = false,
    kind: ast.MethodDefinitionKind = .method,
    declare: bool = false,
    /// The `declare` token, which the placement rule reports.
    declare_span: ?ast.Span = null,
    abstract: bool = false,
    override: bool = false,
    readonly: bool = false,
    accessibility: ast.Accessibility = .none,
    optional: bool = false,
    definite: bool = false,

    fn conflicts(self: Modifiers, tag: TokenTag) bool {
        // `accessor` sits directly before the key, so a following modifier word is the key
        if (self.accessor) return true;
        return switch (tag) {
            .async, .get, .set => self.async or self.kind != .method,
            inline .static, .accessor, .declare, .abstract, .override, .readonly => |flag| {
                return @field(self, @tagName(flag));
            },
            .public, .private, .protected => self.accessibility != .none,
            else => unreachable,
        };
    }

    fn set(self: *Modifiers, tag: TokenTag) void {
        switch (tag) {
            inline .static, .async, .accessor, .declare, .abstract, .override, .readonly => |flag| {
                @field(self, @tagName(flag)) = true;
            },
            .get => self.kind = .get,
            .set => self.kind = .set,
            inline .public, .private, .protected => |access| {
                self.accessibility = @field(ast.Accessibility, @tagName(access));
            },
            else => unreachable,
        }
    }

    /// tsc 的成员检查先跑 `checkGrammarModifiers`，它一失败就不再跑成员自己那几条
    /// （`checkGrammarProperty`：字段名、ambient 初值）。字段上必错、这里已建模的
    /// 修饰符只有 `async`（普通类里 TS1042，声明里 TS1040）。
    fn reportsModifierError(self: Modifiers) bool {
        return self.async;
    }
};

fn parseModifiers(parser: *Parser, modifiers: *Modifiers) Error!ast.NodeIndex {
    while (isModifier(parser.current_token.tag, parser.tree.isTs())) {
        const token = parser.current_token;
        const next = parser.peekAhead();

        // an accessor can never be a generator, so `get *` keeps `get` as a field key
        const accessor_before_star = next.tag == .star and
            (token.tag == .get or token.tag == .set);
        const may_break_line = token.tag == .static or token.tag == .get or token.tag == .set;

        const is_modifier =
            !token.isEscaped() and
            canStartElementKey(next.tag) and
            !accessor_before_star and
            (may_break_line or !next.hasLineTerminatorBefore()) and
            !modifiers.conflicts(token.tag);
        if (!is_modifier) return try literals.parseIdentifierName(parser) orelse .null;

        if (token.tag == .declare) modifiers.declare_span = token.span;
        if (token.tag == .async) modifiers.async_span = token.span;
        try parser.advance() orelse return .null;
        modifiers.set(token.tag);
    }
    return .null;
}

// runs before modifiers so a decorated static block still parses
fn tryStaticBlock(parser: *Parser, decorators: ast.IndexRange) Error!?ast.NodeIndex {
    if (!parser.at(.static) or parser.peekAhead().tag != .left_brace) return null;

    if (decorators.len != 0 and !ts_decl.skipsEarlyErrors(parser)) try parser.report(
        parser.tree.span(parser.tree.extra(decorators)[0]),
        "Decorators cannot be applied to static blocks",
        .{ .help = "Remove the decorator, or apply it to a method or field instead", .checker_grammar = true },
    );
    const start = try parser.take(.static) orelse return null;
    if (!try parser.expect(.left_brace, "Expected '{' to start the static block", null)) {
        return null;
    }

    // ClassStaticBlockStatementList is [~Yield, +Await, ~Return]
    const outer = parser.enterFunction(true, false);
    defer parser.leaveFunction(outer);
    parser.context.@"return" = false;

    const body = try parser.parseBody(.right_brace, .other);
    if (!try parser.expect(.right_brace, "Expected '}' to close the static block", null)) {
        return null;
    }
    return try parser.finish(start, .{ .static_block = .{ .body = body } });
}

inline fn isModifier(tag: TokenTag, is_ts: bool) bool {
    return switch (tag) {
        .static, .async, .get, .set, .accessor => true,
        .declare, .public, .private, .protected, .override, .readonly, .abstract => is_ts,
        else => false,
    };
}

inline fn canStartElementKey(tag: TokenTag) bool {
    return tag.isIdentifierLike() or
        tag.isNumericLiteral() or
        tag == .string_literal or
        tag == .private_identifier or
        tag == .left_bracket or
        tag == .star;
}

fn parseMethodDefinition(
    parser: *Parser,
    start: u32,
    decorators: ast.IndexRange,
    key: ast.NodeIndex,
    computed: bool,
    modifiers: Modifiers,
    /// 类自己的 `declare`：`.js` 的 `declare class` 不算 ambient 语境，但成员照样是
    /// 声明；tsc 的 `NodeFlagsAmbient` 两种语言都置位
    class_declare: bool,
) Error!?ast.NodeIndex {
    const kind = modifiers.kind;
    if (modifiers.static and !computed) try validateElementName(parser, key, modifiers, .method);
    try validateMethodModifiers(parser, key, modifiers);

    const outer = parser.enterFunction(modifiers.async, modifiers.generator);
    defer parser.leaveFunction(outer);

    const is_ts = parser.tree.isTs();
    const function_start = parser.current_token.span.start;

    const type_parameters: ast.NodeIndex = if (is_ts) try ts.parseTypeParameters(parser) else .null;
    if (kind == .constructor and type_parameters != .null and !ts_decl.skipsEarlyErrors(parser)) {
        try parser.report(
            parser.tree.span(type_parameters),
            "Type parameters cannot appear on a constructor declaration.",
            .{ .help = "Declare the type parameters on the class instead", .checker_grammar = true },
        );
    }

    const params = try functions.parseFormalParameters(
        parser,
        .unique_formal_parameters,
        kind == .constructor,
    ) orelse return null;
    _ = try functions.checkAccessorArity(parser, kind, params);

    var end = parser.tree.span(params).end;
    var return_type: ast.NodeIndex = .null;
    if (is_ts and parser.at(.colon)) {
        // 返回类型不是 TS8010：tsc 在 JS 里不报它
        return_type = try ts.parseReturnTypeAnnotation(parser) orelse return null;
        end = parser.tree.span(return_type).end;
    }

    const body_start = parser.current_token;
    const body = try functions.parseFunctionBody(parser, .optional) orelse return null;
    if (body != .null) {
        end = parser.tree.span(body).end;
        // An implementation cannot be declared in ambient contexts. tsc marks a
        // method ambient from its own `declare`, but an accessor or constructor
        // only from the class around it.
        const element_ambient = parser.ts_context.ambient or
            (modifiers.declare and kind == .method);
        if (element_ambient and !ts_decl.skipsEarlyErrors(parser)) try parser.report(
            body_start.span,
            "An implementation cannot be declared in ambient contexts.",
            .{
                .code = functions.ambient_implementation_code,
                .help = "Remove the body, or the surrounding 'declare' modifier",
                .checker_grammar = true,
            },
        );
        // an abstract constructor is already reported as a misplaced modifier
        if (modifiers.abstract and kind != .constructor and
            !ts_decl.skipsEarlyErrors(parser)) try parser.report(
            parser.tree.span(body),
            if (kind == .method)
                try parser.fmt(
                    "Method '{s}' cannot have an implementation because it is marked abstract.",
                    .{parser.spanText(parser.tree.span(key))},
                )
            else
                "An abstract accessor cannot have an implementation.",
            .{ .help = "Remove the body, or remove the 'abstract' modifier", .checker_grammar = true },
        );
    } else {
        // 没有 body 的成员：tsc 两种语言都读成签名 —— `.ts` 合法，`.js` 报 TS8017 那条
        // jsDiagnostic。8017 不进 parseDiagnostics，所以这里不是解析错误，也不打开让位
        // 闸门（有一份 `.js` 里前一个类合法的 TS1174 照报的用例）。参数属性那条只对 TS
        // 文件成立：TS2369 说的是声明的那个字段。
        if (is_ts and kind == .constructor and ts_decl.fileIsTs(parser)) {
            try reportParameterProperties(parser, params);
        }
        end = try parser.eatSemicolon(end) orelse return null;
        // TS8017：没有 body 的成员签名只有 TypeScript 才有，锚整条成员（到分号）
        try ts_decl.reportNonTsSignature(parser, .{ .start = start, .end = end });

        // tsc 的 `checkGrammarAccessor`：类里没有 body 的访问器只在能省 body 的地方合法
        // （ambient 与 abstract 成员），其余报缺 `{`，锚在成员的最后一个字符上。它排在
        // `checkGrammarFunctionLikeDeclaration` 之后：修饰符先判错、成员带装饰器（没有
        // 实现的访问器不能被装饰，TS1206）时整条不跑；名字上带 `?` 的访问器 tsc 的
        // parser 就不收（TS1068 那一批），那份文件里这条同样不面世。
        if ((kind == .get or kind == .set) and
            !modifiers.abstract and
            !modifiers.declare and
            !modifiers.readonly and
            !modifiers.optional and
            decorators.len == 0 and
            !class_declare and
            !parser.ts_context.ambient and
            !ts_decl.skipsEarlyErrors(parser))
        {
            try parser.report(.{ .start = end - 1, .end = end }, "'{' expected.", .{
                .help = "Add a body, or remove the accessor",
                .checker_grammar = true,
            });
        }
    }

    const function = try parser.tree.addNode(.{ .function = .{
        .type = if (body == .null) .ts_empty_body_function_expression else .function_expression,
        .id = .null,
        .generator = modifiers.generator,
        .async = modifiers.async,
        .params = params,
        .body = body,
        .type_parameters = type_parameters,
        .return_type = return_type,
    } }, .{ .start = function_start, .end = end });

    return try parser.tree.addNode(.{ .method_definition = .{
        .decorators = decorators,
        .key = key,
        .value = function,
        .kind = kind,
        .computed = computed,
        .static = modifiers.static,
        .override = modifiers.override,
        .optional = modifiers.optional,
        .abstract = modifiers.abstract,
        .accessibility = modifiers.accessibility,
        .declare = modifiers.declare,
    } }, .{ .start = start, .end = end });
}

fn reportParameterProperties(parser: *Parser, params: ast.NodeIndex) Error!void {
    if (ts_decl.skipsEarlyErrors(parser)) return;
    for (parser.tree.extra(parser.tree.data(params).formal_parameters.items)) |parameter| {
        if (parser.tree.data(parameter) != .ts_parameter_property) continue;
        try parser.report(
            parser.tree.span(parameter),
            "A parameter property is only allowed in a constructor implementation.",
            .{},
        );
    }
}

fn parsePropertyDefinition(
    parser: *Parser,
    start: u32,
    decorators: ast.IndexRange,
    key: ast.NodeIndex,
    computed: bool,
    modifiers: Modifiers,
) Error!?ast.NodeIndex {
    if (!computed) try validateElementName(parser, key, modifiers, .field);

    var end = parser.prev_token_end;

    var type_annotation: ast.NodeIndex = .null;
    if (parser.tree.isTs() and parser.at(.colon)) {
        type_annotation = try ts.parseTypeAnnotation(parser) orelse return null;
        try ts_decl.reportNonTsTypeAnnotation(parser, type_annotation);
        end = parser.tree.span(type_annotation).end;
    }

    var value: ast.NodeIndex = .null;
    if (try parser.eat(.assign) orelse return null) {
        // field initializers reset [Await] and [Yield]
        // https://github.com/tc39/ecma262/issues/3333
        // https://github.com/tc39/ecma262/issues/2437
        const outer = parser.enterFunction(false, false);
        defer parser.leaveFunction(outer);

        value = try expressions.parseAssignment(parser) orelse return null;
        end = parser.tree.span(value).end;

        // tsc allows a const-like or readonly initializer in an ambient context: a
        // readonly property with no type annotation is a const, so its initializer
        // must be a literal (TS1254); a written type annotation takes that exemption
        // away and the initializer is TS1039 again. JS 文件里的 `declare class` 不算
        // ambient。修饰符先判错时这一条不跑：`async f = 0` 在 ambient 里报的是
        // TS1040，不是 TS1039。
        const ambient = !modifiers.reportsModifierError() and
            !ts_decl.skipsEarlyErrors(parser) and
            ts_decl.fileIsTs(parser) and
            (modifiers.declare or parser.ts_context.ambient);
        if (ambient) {
            // 写了类型注解，tsc 不再把 readonly 字段当 const-like，就连字面量初值也报 1039
            if (!modifiers.readonly or type_annotation != .null) {
                try parser.report(
                    parser.tree.span(value),
                    ts_decl.ambient_initializer,
                    .{ .code = 1039, .checker_grammar = true },
                );
            } else if (!ts_decl.isAmbientConstInitializer(&parser.tree, value)) {
                try parser.report(
                    parser.tree.span(value),
                    ts_decl.ambient_const_initializer,
                    .{ .code = 1254, .checker_grammar = true },
                );
            }
        }

        if (modifiers.abstract and !ts_decl.skipsEarlyErrors(parser)) try parser.report(
            parser.tree.span(value),
            try parser.fmt(
                "Property '{s}' cannot have an initializer because it is marked abstract.",
                .{parser.spanText(parser.tree.span(key))},
            ),
            .{ .help = "Remove the initializer, or remove the 'abstract' modifier", .checker_grammar = true },
        );
    }

    if (modifiers.definite) try ts.checkDefiniteAssignment(
        parser,
        parser.tree.span(key),
        type_annotation != .null,
        value != .null,
    );

    if (try parser.eat(.semicolon) orelse return null) {
        end = parser.prev_token_end;
    } else if (!parser.canInsertSemicolon() and !parser.atNumericSuffix()) {
        return parser.failExpected("Expected ';' after the class field", .{});
    }

    return try parser.tree.addNode(.{ .property_definition = .{
        .decorators = decorators,
        .key = key,
        .value = value,
        .computed = computed,
        .static = modifiers.static,
        .accessor = modifiers.accessor,
        .type_annotation = type_annotation,
        .declare = modifiers.declare,
        .override = modifiers.override,
        .optional = modifiers.optional,
        .definite = modifiers.definite,
        .readonly = modifiers.readonly,
        .abstract = modifiers.abstract,
        .accessibility = modifiers.accessibility,
    } }, .{ .start = start, .end = end });
}

fn detectConstructor(parser: *Parser, key: ast.NodeIndex, modifiers: *Modifiers) Error!void {
    const data = parser.tree.data(key);
    if (data == .private_identifier) {
        if (std.mem.eql(u8, parser.tree.string(data.private_identifier.name), "constructor")) {
            try parser.report(
                parser.tree.span(key),
                "Classes may not have a private member named '#constructor'",
                .{ .help = "Rename the private member" },
            );
        }
        return;
    }
    if (modifiers.static or modifiers.optional and data == .string_literal) return;
    const prop = static_semantics.propName(&parser.tree, key) orelse return;
    if (!prop.eql("constructor")) return;

    switch (modifiers.kind) {
        .method => modifiers.kind = .constructor,
        .get, .set => if (!ts_decl.skipsEarlyErrors(parser)) try parser.report(
            prop.span,
            "Class constructor may not be an accessor.",
            .{ .help = "Remove the 'get' or 'set' keyword", .checker_grammar = true },
        ),
        .constructor => {},
    }
}

fn validateMethodModifiers(parser: *Parser, key: ast.NodeIndex, modifiers: Modifiers) Error!void {
    const is_constructor = modifiers.kind == .constructor;
    const is_generator = modifiers.generator;
    // 修饰符规则归 tsc 的 binder：`with` 的 body 里一条都不报
    if (!ts_decl.skipsEarlyErrors(parser)) {
        // tsc anchors this one on the modifier, not on the key
        if (modifiers.declare) try parser.report(
            modifiers.declare_span.?,
            "'declare' modifier cannot appear on class elements of this kind.",
            .{ .help = "Remove 'declare'", .checker_grammar = true },
        );
        const checks = [_]struct { bool, []const u8, []const u8 }{
            .{
                modifiers.readonly,
                "'readonly' modifier can only appear on a property declaration or index signature.",
                "Remove 'readonly'",
            },
            .{
                is_constructor and modifiers.abstract,
                "'abstract' modifier cannot appear on a constructor declaration",
                "Remove 'abstract'",
            },
            .{
                is_constructor and modifiers.async,
                "'async' modifier cannot appear on a constructor declaration.",
                "Remove 'async'",
            },
            .{
                is_constructor and is_generator,
                "Class constructor may not be a generator.",
                "Remove the '*'",
            },
        };
        for (checks) |check| {
            if (check[0]) try parser.report(parser.tree.span(key), check[1], .{
                .help = check[2],
                .checker_grammar = true,
            });
        }
    }
    // `*get` / `*set` 不在上面这批：tsc 那边是 parse 错误，`with` 的 body 里照报
    if (is_generator and (modifiers.kind == .get or modifiers.kind == .set)) try parser.report(
        parser.tree.span(key),
        if (modifiers.kind == .get)
            "A 'get' accessor cannot be a generator"
        else
            "A 'set' accessor cannot be a generator",
        .{ .help = "Remove the '*'", .parse_error = true },
    );
}

fn validateElementName(
    parser: *Parser,
    key: ast.NodeIndex,
    modifiers: Modifiers,
    comptime kind: enum { method, field },
) Error!void {
    const prop = static_semantics.propName(&parser.tree, key) orelse return;
    if (modifiers.static and prop.eql("prototype")) {
        // tsc 这条是 checker 的 TS2699（静态 prototype 与内建的冲突），`with` 的 body
        // 整个不进类型检查，所以那里不报；body 里照报的是 binder 的重名判定 TS2300，
        // 那是另一条规则，这里不建模。
        if (!ts_decl.skipsEarlyErrors(parser)) try parser.report(
            prop.span,
            "Classes may not have a static property named 'prototype'",
            .{ .help = "Rename the property, or remove 'static'", .checker_grammar = true },
        );
    } else if (kind == .field and !modifiers.reportsModifierError() and
        prop.eql("constructor") and reportsConstructorFieldName(parser, key))
    {
        const named = parser.tree.data(key) == .string_literal;
        try parser.report(
            prop.span,
            if (modifiers.static)
                "Classes may not have a static field named 'constructor'"
            else
                "Classes may not have a field named 'constructor'.",
            .{ .help = "Rename the field", .checker_grammar = named, .parse_error = !named },
        );
    }
}

/// tsc 把裸标识符写法的 `constructor` 读成构造函数声明，缺 `(` 时报的是 parse 级的
/// TS1005，那一条在 `with` 的 body 里照报；写成字符串名字才是 binder 的 TS18006，
/// 随 `with` 的 body 一起沉默。
fn reportsConstructorFieldName(parser: *const Parser, key: ast.NodeIndex) bool {
    return !ts_decl.skipsEarlyErrors(parser) or parser.tree.data(key) != .string_literal;
}
