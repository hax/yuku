const std = @import("std");
const Token = @import("token.zig").Token;
const TokenTag = @import("token.zig").TokenTag;
const flagMask = @import("token.zig").flagMask;
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");
const spec = @import("spec");
const util = @import("util");

const statements = @import("syntax/statements.zig");
const Speculation = @import("syntax/ts/expressions.zig").Speculation;
const grammar = @import("grammar.zig");
const comments = @import("comments.zig");

/// How comments are collected and attached to their nodes.
pub const CommentMode = enum { none, collect, attach };

pub const Options = struct {
    /// How the source is parsed. `.commonjs` treats the top level as a function body.
    source_type: ast.SourceType = .module,
    /// Whether a script gets a `"use strict"` directive in its program prologue, so the
    /// whole program is strict mode code. A module is already strict and is left as is,
    /// and so is a prologue that already carries the directive.
    strict: bool = false,
    /// Language variant that decides which syntax features are enabled.
    lang: ast.Lang = .js,
    /// Whether parenthesized expressions are kept as `ParenthesizedExpression` nodes.
    preserve_parens: bool = true,
    /// Whether an optional chain may be the target of a write, such as `a?.b = 1`
    /// or `a?.b++`, which JavaScript rejects today; a proposal would allow it.
    allow_optional_chaining_assignment: bool = false,
    /// Whether comments are collected, and attached to their nodes.
    comments: CommentMode = .collect,
    /// Whether to keep every consumed token in `Tree.tokens`.
    tokens: bool = false,
    max_depth: u32 = 256,
    /// Whether the dialect compiled in reads the source too.
    dialect: bool = false,
};

pub const Context = packed struct {
    /// `[Yield]`
    yield: bool = false,
    /// `[Await]`
    await: bool = false,
    /// `[Return]`
    @"return": bool = false,
    directive_prologue: bool = false,
    /// `await` is the await operator here, not an identifier: an async function's
    /// head and body, where an operand-less `await` is a syntax error rather than
    /// the identifier tsc's binder complains about (TS1262).
    await_operator: bool = false,
    /// 同步函数和类字段不继承程序的顶层 await 位置。
    nested_await_scope: bool = false,
    class_strict: bool = false,
};

pub const AwaitContext = enum(u2) {
    identifier,
    module,
    operator,

    pub fn of(context: Context) AwaitContext {
        return if (context.await_operator) .operator else if (context.await) .module else .identifier;
    }

    pub fn apply(self: AwaitContext, outer: Context) Context {
        var context = outer;
        context.await = self != .identifier;
        context.await_operator = self == .operator;
        return context;
    }

    pub const Set = std.EnumSet(AwaitContext);
};

pub const TsContext = packed struct {
    ambient: bool = false,
    disallow_conditional_types: bool = false,
    /// tsc reads a module declaration directly inside the top level ambient module
    /// declaration of a script file as an external module augmentation.
    augmentation_block: bool = false,
    /// tsc reports TS1036 once per statement container, so the container being
    /// parsed records that it already reported it.
    statement_reported: bool = false,
    /// TS1046 整份 .d.ts 只报一次（tsc 在第一条缺修饰符的顶层声明就停下），
    /// 记在语境里随 checkpoint/rewind 一起回退，不再回头扫诊断表。
    dts_top_level_reported: bool = false,
    /// tsc 的 binder 不进入 `with` 语句的 body，它自己负责的那批「位置」early error
    /// 在那里一条都不报；TS1316 与 TS1344 是 parser 的规则，仍然照报。
    with_body: bool = false,
    /// 当前模块 block 是命名空间（非 ambient 带引号模块）：默认导出先报 TS1319，
    /// 修饰符顺序让位。
    namespace_block: bool = false,
    /// `for...in` 头的表达式正在转成解构图案：tsc 只报 TS2491，不把转换出来的元素
    /// 当作赋值目标再报可选链写位（2779）；显式 `=` 的写位在表达式那一遍已经报过。
    for_in_head: bool = false,
};

const ParserState = struct {
    // `{ a = 1 }` defaults not yet part of a pattern, any left at the end are errors
    cover_init_names: u32 = 0,
    // `(a) = b` is legal, but the same node is a syntax error in binding position
    stripped_paren: ?ast.NodeIndex = null,
    initializer_class: ?InitializerClass = null,
    split_initializer_tail: ?u32 = null,
    split_initializer_parens: u32 = 0,
};

pub const InitializerClass = struct {
    start: u32,
    parens: u32,
    arrow: ?Token = null,
};

pub const Error = std.mem.Allocator.Error || error{NestedTooDeeply};

/// 一个对象字面量里的 `{ ...a: <名字> }`：rest 元素带了属性名。tsc 在对象表达式
/// （`parseObjectLiteralExpression`）里于 `:` 上报解析错误，在绑定图案
/// （`parseObjectBindingPattern`）里于名字上报 checker 的 grammar 规则；同一个对象
/// 落在哪一边要到转换时才知道，所以先按前者报，真按绑定图案转换时再收回。
/// 这是解析期脚手架：不进 `Tree`，解析一结束就清空。
pub const RestPropertyName = struct {
    /// 这个对象字面量的 span，转换时按它找回记录。
    object: ast.Span,
    /// 属性名前的 `:`，对象留在表达式位时解析错误报在这里。
    colon_start: u32,
    /// `:` 右侧的节点：绑定图案里它是名字，按绑定名转换时用。
    value: ast.NodeIndex,
    /// 那条诊断在 `Parser.diagnostics` 里的下标。
    diagnostic: u32,
};

const ScannedStringEscape = struct { end: u32, issue: lexer.StringEscapeIssue };

pub const Parser = struct {
    tree: ast.Tree,
    source: []const u8,
    options: Options,
    depth: u32 = 0,
    lexer: lexer.Lexer,
    diagnostics: std.ArrayList(ast.Diagnostic) = .empty,
    tokens: std.ArrayList(Token) = .empty,
    collect_tokens: bool,
    // 已有终点的坏字符串与 token 一起归属词法进度，不归属可能被丢弃的候选节点。
    string_escape_issues: std.ArrayList(ScannedStringEscape) = .empty,
    /// 扫描位置先于语法诊断；到收尾再把同位的数值后缀诊断排在语法诊断后。
    numeric_suffix_issues: std.ArrayList(ast.Span) = .empty,
    /// 未定档的 `{ ...a: b }`，见 `RestPropertyName`。
    rest_property_names: std.ArrayListUnmanaged(RestPropertyName) = .empty,

    current_token: Token,
    // spans must stop at a consumed delimiter, not at the next token past trivia
    prev_token_end: u32 = 0,

    scratch: std.ArrayList(ast.NodeIndex) = .empty,
    scratch_side: std.ArrayList(ast.NodeIndex) = .empty,
    scratch_string: std.ArrayList(u8) = .empty,

    context: Context = .{},
    await_reads: ?*AwaitContext.Set = null,
    jsx_recovery_head: bool = false,
    jsx_recovery_log: enum { inactive, private, public } = .inactive,
    jsx_skipped_tokens: std.ArrayList(JsxTokenRange) = .empty,
    discard_jsx_children: bool = false,
    jsx_shared_depth: ?u32 = null,
    ts_context: TsContext = .{},
    single_statement_start: ?u32 = null,
    state: ParserState = .{},

    ts_rejected_speculations: std.AutoHashMapUnmanaged(Speculation, void) = .empty,

    pub inline fn allocator(self: *Parser) std.mem.Allocator {
        return self.tree.allocator();
    }

    fn parse(self: *Parser) Error!ast.Tree {
        errdefer self.tree.arena.deinit();
        const collect_tokens = self.options.tokens;

        self.lexer = lexer.Lexer.init(
            self.source,
            self.allocator(),
            self.tree.source_type,
            self.options.comments != .none,
        );
        self.lexer.setFastOpen(!collect_tokens);
        self.lexer.recover_numeric_suffix = self.tree.isTs();

        // ScriptBody is [~Yield, ~Await, ~Return], ModuleItemList is [+Await], and a
        // commonjs body is [+Return]
        self.context.await = self.tree.isModule();
        self.context.@"return" = self.tree.source_type == .commonjs;
        self.ts_context.ambient = self.tree.lang == .dts;

        var leading_string: ?ast.Span = null;
        try self.advanceToken(&leading_string) orelse {
            self.current_token = try self.recoverNextToken();
        };

        try self.ensureCapacity();

        const body = try self.parseBodyFrom(null, .program, leading_string);
        const strict_directive = if (self.options.strict) try self.strictDirective(body) else null;
        if (self.state.cover_init_names > 0) try grammar.reportCoverInitializedNames(self);
        // 记录只在解析期有意义，转换在 parseBody 里已经走完；诊断表紧接着会被压缩，
        // 留着这些下标只会变成悬空引用
        self.rest_property_names.clearRetainingCapacity();
        if (self.string_escape_issues.items.len != 0 or self.numeric_suffix_issues.items.len != 0) {
            try self.mergeScanIssues();
        }
        if (ast.hasParseError(self.diagnostics.items)) self.dropCheckerGrammarDiagnostics();

        std.debug.assert(self.at(.eof));
        if (collect_tokens) try self.tokens.append(self.allocator(), self.current_token);

        self.tree.root = try self.tree.addNode(.{ .program = .{
            .source_type = if (self.tree.source_type == .module) .module else .script,
            .body = body,
            .hashbang = if (self.lexer.hashbang) |h| .{
                .value = self.tree.sourceSlice(h.start, h.start + h.len),
            } else null,
        } }, .{ .start = 0, .end = self.current_token.span.end });

        self.tree.diagnostics = self.diagnostics;
        if (!self.options.preserve_parens) stripParenthesizedNodes(&self.tree);
        const collected = self.lexer.comments.items;
        if (self.options.comments == .attach) try comments.attach(&self.tree, collected);
        self.tree.comments = collected;
        if (collect_tokens) self.tree.tokens = self.tokens.items;
        // 合成节点没有源码，源码里的注释不该挂到它身上（首个注释会被零宽 span 吸走），
        // 所以等注释归属完成后再拼接 prologue
        if (strict_directive) |directive| try self.prependToProgram(directive);
        return self.tree;
    }

    /// `Options.strict` 时给 program prologue 补一条 `"use strict"`。它得是语义层遍历
    /// 到的第一条语句，根作用域才会在别的语句之前打开 strict；module 本来严格，已有指令
    /// 则保持原样。合成的指令没有源码，span 取零宽，不动任何既有位置。
    fn strictDirective(self: *Parser, body: ast.IndexRange) Error!?ast.NodeIndex {
        if (self.tree.source_type == .module) return null;
        for (self.tree.extra(body)) |statement| {
            const data = self.tree.data(statement);
            if (data != .directive) break;
            if (ast.isUseStrict(&self.tree, data)) return null;
        }

        const value = try self.tree.addString("use strict");
        const raw = try self.tree.addString("\"use strict\"");
        const literal = try self.tree.addNode(.{ .string_literal = .{
            .value = value,
            .raw = raw,
        } }, .{ .start = 0, .end = 0 });
        const directive: ?ast.NodeIndex = try self.tree.addNode(.{ .directive = .{
            .expression = literal,
            .value = value,
        } }, .{ .start = 0, .end = 0 });
        return directive;
    }

    fn prependToProgram(self: *Parser, directive: ast.NodeIndex) Error!void {
        var program = self.tree.data(self.tree.root).program;
        const old = self.tree.extra(program.body);
        const children = try self.tree.allocator().alloc(ast.NodeIndex, old.len + 1);
        children[0] = directive;
        @memcpy(children[1..], old);
        program.body = try self.tree.addExtra(children);
        self.tree.setData(self.tree.root, .{ .program = program });
    }

    /// tsc 的 checker 语法规则整批让位。这些规则都走 checker 的 `grammarError*`，而
    /// `grammarError*` 的第一件事就是 `hasParseDiagnostics(sourceFile)`：整份文件只要
    /// 有一条解析/词法错误，那批规则一条都不报。tsc 在整份文件读完才跑 checker，所以
    /// **后面语句**的解析错误同样压掉前面已经攒下的语法规则 —— 这是单点让位做不到的
    /// 那一半，判据只能放在这里。哪些诊断属于这批只看发射点打的 `checker_grammar`：
    /// 同一个公开码可能有让位与不让位两种语境，按码判会误吞。
    fn dropCheckerGrammarDiagnostics(self: *Parser) void {
        @branchHint(.cold);
        // 压缩会让记录里的下标失效；调用点必须先把记录清掉
        std.debug.assert(self.rest_property_names.items.len == 0);
        const items = self.diagnostics.items;
        var kept: usize = 0;
        for (items) |diagnostic| {
            if (diagnostic.checker_grammar) continue;
            items[kept] = diagnostic;
            kept += 1;
        }
        self.diagnostics.shrinkRetainingCapacity(kept);
    }

    inline fn commitToken(self: *Parser, token: Token) Error!void {
        // 初始占位符和空 JSX 文本没有可输出的标记。
        if (!self.collect_tokens or token.span.start == token.span.end) return;
        if (self.tokens.items.len < self.tokens.capacity) {
            self.tokens.appendAssumeCapacity(token);
        } else {
            try self.tokens.append(self.allocator(), token);
        }
    }

    pub const BodyKind = enum {
        /// The top level of a file.
        program,
        /// The body of a function.
        function,
        /// The body of a `namespace`, `module`, or `global` declaration.
        module_block,
        /// The statement list of a block, a class static block, or a class body.
        other,
        /// The body of `if`, `for`, `while`, `do`, `with`, or a label, and the
        /// statements of a `switch` case: a statement position whose node is not
        /// a block, a module block, or a file.
        single,
    };

    pub fn parseBody(self: *Parser, terminator: ?TokenTag, kind: BodyKind) Error!ast.IndexRange {
        return self.parseBodyFrom(terminator, kind, null);
    }

    fn parseBodyFrom(self: *Parser, terminator: ?TokenTag, kind: BodyKind, leading_string: ?ast.Span) Error!ast.IndexRange {
        self.context.directive_prologue = kind != .other;
        defer self.context.directive_prologue = false;

        const saved_statement_reported = self.ts_context.statement_reported;
        defer self.ts_context.statement_reported = saved_statement_reported;
        // tsc spends a function body's one TS1036 report on TS1183, which anchors
        // on the body itself, so nothing directly inside one reports TS1036.
        self.ts_context.statement_reported = self.ts_context.ambient and kind == .function;

        const saved_split_parens = self.state.split_initializer_parens;
        self.state.split_initializer_parens = 0;
        defer self.state.split_initializer_parens = saved_split_parens;

        const body = self.list();
        defer body.deinit();
        if (leading_string) |span| {
            // 扫描失败的范围只进 AST；没有闭引号，不能当指令或公开 token。
            const expression = try self.tree.addNode(.{ .string_literal = .{
                .raw = self.tree.sourceSlice(span.start, span.end),
                .value = self.tree.sourceSlice(span.start + 1, span.end),
            } }, span);
            try body.append(try self.tree.addNode(.{ .expression_statement = .{ .expression = expression } }, span));
            self.context.directive_prologue = false;
        }

        while (!self.at(.eof) and self.current_token.tag != terminator) {
            if (self.state.split_initializer_parens != 0 and self.at(.right_paren)) {
                self.state.split_initializer_parens -= 1;
                try self.report(self.current_token.span, "Declaration or statement expected.", .{
                    .code = 1128,
                    .parse_error = true,
                });
                try self.advance() orelse try self.recover(terminator);
                continue;
            }
            if (try statements.parseStatement(self, kind)) |statement| {
                try body.append(statement);
            } else {
                try self.recover(terminator);
            }
        }

        return body.finish();
    }

    pub inline fn identifierName(self: *Parser, token: Token) Error!ast.String {
        const is_private = token.tag == .private_identifier;
        const start = token.span.start + @as(u32, @intFromBool(is_private));
        if (token.isEscaped()) return self.decodeEscapedIdentifier(start, token.span.end);
        return self.tree.sourceSlice(start, token.span.end);
    }

    pub inline fn stringValue(self: *Parser, token: Token, span: ast.Span) Error!ast.String {
        if (!token.isEscaped() or token.hasInvalidEscape()) return self.tree.sourceSlice(span.start, span.end);
        return self.decode(spec.escapes.decodeStringEscapes, span.start, span.end);
    }

    pub inline fn jsxValue(self: *Parser, start: u32, end: u32) Error!ast.String {
        if (std.mem.findScalar(u8, self.source[start..end], '&') == null) {
            return self.tree.sourceSlice(start, end);
        }
        return self.decode(spec.jsx_entities.decodeJSXEntities, start, end);
    }

    fn decodeEscapedIdentifier(self: *Parser, start: u32, end: u32) Error!ast.String {
        @branchHint(.cold);
        var buf: [256]u8 = undefined;
        return try self.tree.addString(
            spec.escapes.decodeIdentifierEscapes(self.source[start..end], &buf),
        );
    }

    fn decode(self: *Parser, comptime decoder: anytype, start: u32, end: u32) Error!ast.String {
        @branchHint(.cold);
        self.scratch_string.clearRetainingCapacity();
        try decoder(self.allocator(), self.source[start..end], &self.scratch_string);
        return try self.tree.addString(self.scratch_string.items);
    }

    pub inline fn spanText(self: *const Parser, span: ast.Span) []const u8 {
        return self.source[span.start..span.end];
    }

    pub inline fn descend(self: *Parser) Error!void {
        if (self.depth == self.options.max_depth) return error.NestedTooDeeply;
        self.depth += 1;
    }

    pub inline fn ascend(self: *Parser) void {
        std.debug.assert(self.depth > 0);
        self.depth -= 1;
    }

    const AwaitRead = enum { enabled, reserved, computed_key };

    // 只在真实语法分支上收窄可复用的语境；相同的分支可能对应不同的标志。
    pub inline fn readAwait(self: *const Parser, comptime rule: AwaitRead) bool {
        const actual = AwaitContext.of(self.context);
        const enabled: AwaitContext.Set = switch (rule) {
            .enabled => .initMany(&.{ .module, .operator }),
            .reserved => if (self.tree.isModule()) .full else .initMany(&.{ .module, .operator }),
            .computed_key => .initOne(.module),
        };
        const result = enabled.contains(actual);
        if (self.await_reads) |reads| reads.* = reads.intersectWith(if (result) enabled else enabled.complement());
        return result;
    }

    const FunctionContext = struct { context: Context, await_reads: ?*AwaitContext.Set };

    pub inline fn functionContext(self: *const Parser) FunctionContext {
        return .{ .context = self.context, .await_reads = self.await_reads };
    }

    /// 进入函数的 `[Await]` 和 `[Yield]` 语境，返回待恢复的外层。
    pub inline fn enterFunction(self: *Parser, is_async: bool, is_generator: bool) FunctionContext {
        const outer = self.functionContext();
        self.setAwait(is_async);
        self.context.yield = is_generator;
        self.context.nested_await_scope = true;
        return outer;
    }

    pub inline fn setAwait(self: *Parser, is_async: bool) void {
        self.context.await = is_async;
        self.context.await_operator = is_async;
        self.await_reads = null;
    }

    /// 恢复 `[Await]`、`[Yield]` 和 `[Return]`；其余标志由语句维护。
    pub inline fn leaveFunction(self: *Parser, outer: FunctionContext) void {
        self.leaveAwait(outer);
        self.context.yield = outer.context.yield;
        self.context.@"return" = outer.context.@"return";
        self.context.nested_await_scope = outer.context.nested_await_scope;
    }

    pub inline fn leaveAwait(self: *Parser, outer: FunctionContext) void {
        self.context.await = outer.context.await;
        self.context.await_operator = outer.context.await_operator;
        self.await_reads = outer.await_reads;
    }

    pub fn variableInitializerClass(self: *Parser) ?InitializerClass {
        if (self.at(.class) or self.at(.at)) return .{ .start = self.current_token.span.start, .parens = 0 };
        if (!self.at(.left_paren)) return null;
        var peek = self.beginPeek();
        defer peek.end();
        var parens: u32 = 1;
        while (parens <= self.options.max_depth) : (parens += 1) {
            const token = peek.next();
            switch (token.tag) {
                .left_paren => {},
                .class, .at => return .{ .start = token.span.start, .parens = parens },
                else => return null,
            }
        }
        return null;
    }

    pub fn isVariableInitializerClass(self: *const Parser, start: u32) bool {
        const init = self.state.initializer_class orelse return false;
        return init.start == start;
    }

    pub fn splitInitializerClass(self: *Parser) void {
        std.debug.assert(self.at(.arrow));
        self.state.initializer_class.?.arrow = self.current_token;
        self.state.split_initializer_parens = self.state.initializer_class.?.parens;
        self.setInitializerBoundary();
    }

    fn setInitializerBoundary(self: *Parser) void {
        // 缺失的外层右括号只供当前表达式收尾；真实箭头留给变量声明列表恢复。
        self.current_token = Token.eof(self.prev_token_end);
        if (self.state.initializer_class.?.parens != 0) self.current_token.tag = .right_paren;
    }

    pub fn restoreInitializerClassArrow(self: *Parser) bool {
        const init = self.state.initializer_class orelse return false;
        self.current_token = init.arrow orelse return false;
        return true;
    }

    pub fn enterVariableInitializer(self: *Parser) ?InitializerClass {
        const saved = self.state.initializer_class;
        self.state.initializer_class = self.variableInitializerClass();
        return saved;
    }

    pub fn leaveVariableInitializer(self: *Parser, saved: ?InitializerClass) void {
        self.state.initializer_class = saved;
    }

    pub fn recoverInitializerTail(self: *Parser) Error!?void {
        std.debug.assert(self.at(.arrow));
        try self.advance() orelse return null;
        self.state.split_initializer_tail = self.current_token.span.start;
        return {};
    }

    pub fn atSplitInitializerTail(self: *const Parser) bool {
        return self.state.split_initializer_tail == self.current_token.span.start;
    }

    pub fn takeSplitInitializerTail(self: *Parser, start: u32) bool {
        if (self.state.split_initializer_tail != start) return false;
        self.state.split_initializer_tail = null;
        return true;
    }

    pub inline fn at(self: *const Parser, tag: TokenTag) bool {
        return self.current_token.tag == tag;
    }

    pub inline fn advance(self: *Parser) Error!?void {
        const token = self.current_token;
        if (token.isEscaped()) {
            if (token.tag.isKeyword()) try self.reportEscapedKeyword(token.span);
        }
        return self.advanceWithoutEscapeCheck();
    }

    pub inline fn advanceWithoutEscapeCheck(self: *Parser) Error!?void {
        if (self.current_token.tag == .right_paren and
            self.current_token.span.start == self.current_token.span.end)
        {
            self.state.initializer_class.?.parens -= 1;
            self.setInitializerBoundary();
            return {};
        }
        // Debug 不把完整扫描器的临时值摊到每个递归调用者的栈帧里。
        if (comptime @import("builtin").mode == .debug) return self.advanceDebug();
        return self.advanceToken(null);
    }

    noinline fn advanceDebug(self: *Parser) Error!?void {
        return self.advanceToken(null);
    }

    inline fn advanceToken(self: *Parser, failed_string: ?*?ast.Span) Error!?void {
        self.prev_token_end = self.current_token.span.end;
        if (self.lexer.tryNextToken(&self.current_token)) return {};
        return if (try self.advanceSlow(failed_string)) {} else null;
    }

    noinline fn advanceSlow(self: *Parser, failed_string: ?*?ast.Span) Error!bool {
        const leaving = self.current_token;
        const fast = self.collect_tokens and self.lexer.tryNextTokenAlways(&self.current_token);
        if (!fast) {
            const scanned = @call(.always_inline, nextTokenInto, .{ self, &self.current_token, failed_string });
            if (!try scanned) return false;
        }
        try self.commitToken(leaving);
        return true;
    }

    fn nextTokenInto(self: *Parser, out: *Token, failed_string: ?*?ast.Span) Error!bool {
        var issues: lexer.ScanIssues = .{};
        self.lexer.nextTokenInto(out, &issues) catch |e| {
            if (e == error.OutOfMemory) return error.OutOfMemory;
            if (issues.numeric_suffix) |span| try self.recordNumericSuffix(span);
            if (issues.escape) |bad_escape| {
                try self.reportLexicalErrorAt(bad_escape.reason, bad_escape.offset);
                const incomplete = issues.unterminated.?;
                if (failed_string) |span| span.* = incomplete.span;
                if (incomplete.report_end) {
                    const end = incomplete.span.end;
                    try self.report(.{ .start = end, .end = end }, lexer.getLexicalErrorMessage(e), .{
                        .help = lexer.getLexicalErrorHelp(e),
                        .code = 1002,
                        .layer = .lexical,
                        .parse_error = true,
                    });
                }
            } else try self.reportLexicalError(e);
            return false;
        };
        if (issues.escape) |bad_escape| try self.recordStringEscape(out.span.end, bad_escape);
        if (issues.numeric_suffix) |span| try self.recordNumericSuffix(span);
        return true;
    }

    noinline fn recordNumericSuffix(self: *Parser, span: ast.Span) Error!void {
        @branchHint(.cold);
        while (self.numeric_suffix_issues.getLastOrNull()) |last| {
            if (last.start == span.start) return;
            if (last.start < span.start) break;
            _ = self.numeric_suffix_issues.pop();
        }
        try self.numeric_suffix_issues.append(self.allocator(), span);
    }

    pub inline fn atNumericSuffix(self: *const Parser) bool {
        const span = self.numeric_suffix_issues.getLastOrNull() orelse return false;
        return span.start == self.current_token.span.start;
    }

    noinline fn recordStringEscape(self: *Parser, end: u32, issue: lexer.StringEscapeIssue) Error!void {
        @branchHint(.cold);
        try self.string_escape_issues.append(self.allocator(), .{ .end = end, .issue = issue });
    }

    fn truncateStringEscapes(self: *Parser, offset: u32) void {
        while (self.string_escape_issues.getLastOrNull()) |last| {
            if (last.end <= offset) break;
            _ = self.string_escape_issues.pop();
        }
    }

    noinline fn mergeScanIssues(self: *Parser) Error!void {
        @branchHint(.cold);
        var escapes = self.string_escape_issues.items;
        var suffixes = self.numeric_suffix_issues.items;
        var syntax = self.diagnostics;
        defer syntax.deinit(self.allocator());
        self.diagnostics = .empty;
        try self.diagnostics.ensureTotalCapacity(self.allocator(), syntax.items.len + escapes.len + suffixes.len);
        // 词法事件按游标顺序归并，不改动语法诊断之间原有的发射顺序。
        for (syntax.items) |diagnostic| {
            try self.appendScanIssuesBefore(&escapes, &suffixes, diagnostic.span.start);
            self.diagnostics.appendAssumeCapacity(diagnostic);
        }
        try self.appendScanIssuesBefore(&escapes, &suffixes, @as(u64, std.math.maxInt(u32)) + 1);
    }

    fn appendScanIssuesBefore(
        self: *Parser,
        escapes: *[]ScannedStringEscape,
        suffixes: *[]ast.Span,
        limit: u64,
    ) Error!void {
        while (escapes.len != 0 or suffixes.len != 0) {
            const escape_start = if (escapes.len != 0) @as(u64, escapes.*[0].issue.offset) else std.math.maxInt(u64);
            const suffix_start = if (suffixes.len != 0) @as(u64, suffixes.*[0].start) else std.math.maxInt(u64);
            if (@min(escape_start, suffix_start) >= limit) return;
            if (escape_start <= suffix_start) {
                const issue = escapes.*[0].issue;
                try self.reportLexicalErrorAt(issue.reason, issue.offset);
                escapes.* = escapes.*[1..];
            } else {
                const kind = error.IdentifierAfterNumericLiteral;
                const message = comptime lexer.getLexicalErrorMessage(kind);
                try self.report(suffixes.*[0], message, .{
                    .help = lexer.getLexicalErrorHelp(kind),
                    .code = 1351,
                    .layer = .lexical,
                    .parse_error = true,
                });
                suffixes.* = suffixes.*[1..];
            }
        }
    }

    pub inline fn take(self: *Parser, comptime tag: TokenTag) Error!?u32 {
        std.debug.assert(self.current_token.tag == tag);
        const start = self.current_token.span.start;
        try self.advance() orelse return null;
        return start;
    }

    pub inline fn eat(self: *Parser, comptime tag: TokenTag) Error!?bool {
        var eaten: ?bool = self.current_token.tag == tag;
        if (eaten.?) {
            if (try self.advance() == null) eaten = null;
        }
        return eaten;
    }

    pub inline fn expect(
        self: *Parser,
        comptime tag: TokenTag,
        message: []const u8,
        help: ?[]const u8,
    ) Error!bool {
        var matched = self.current_token.tag == tag;
        if (matched) {
            if (try self.advance() == null) matched = false;
        } else {
            try self.reportExpected(message, .{ .help = help });
        }
        return matched;
    }

    pub inline fn eatSemicolon(self: *Parser, end: u32) Error!?u32 {
        return self.eatSemicolonWithDiagnostic(end, .contextual);
    }

    pub inline fn eatSemicolonWithDiagnostic(
        self: *Parser,
        end: u32,
        comptime diagnostic: enum { contextual, tsc },
    ) Error!?u32 {
        var statement_end: ?u32 = end;
        if (self.current_token.tag == .semicolon) {
            statement_end = self.current_token.span.end;
            if (try self.advance() == null) statement_end = null;
        } else if (!self.canInsertSemicolon()) {
            if (self.atNumericSuffix()) return end;
            switch (diagnostic) {
                .contextual => try self.reportMissingSemicolon(),
                .tsc => try self.report(self.current_token.span, "';' expected.", .{
                    .code = 1005,
                    .parse_error = true,
                }),
            }
            statement_end = null;
        }
        return statement_end;
    }

    fn reportMissingSemicolon(self: *Parser) Error!void {
        @branchHint(.cold);
        try self.reportExpected("Expected ';' after the statement", .{
            .help = "Add ';' or a line break before it",
        });
    }

    /// 语句的终止符：读不到分号时仍给出语句自己的末尾。tsc 的语句入口在缺分号后照样
    /// 建节点（`parseExpressionOrLabeledStatement` 不看 `tryParseSemicolon` 的结果），
    /// 丢掉节点会连带吞掉后面的块与语句（`x {}` 后面的 `{}` 与 `let a`）。
    pub inline fn eatStatementSemicolon(self: *Parser, end: u32) Error!u32 {
        if (self.current_token.tag == .semicolon) {
            const statement_end = self.current_token.span.end;
            _ = try self.advance();
            return statement_end;
        }
        if (self.canInsertSemicolon()) return end;
        // 后缀缺失在扫描时已解释过这个位置，不再报一条分号期望
        if (self.atNumericSuffix()) return end;
        try self.reportMissingSemicolon();
        return end;
    }

    /// https://tc39.es/ecma262/#sec-rules-of-automatic-semicolon-insertion
    pub inline fn canInsertSemicolon(self: *const Parser) bool {
        const token = self.current_token;
        return token.tag == .eof or token.hasLineTerminatorBefore() or token.tag == .right_brace;
    }

    pub noinline fn reportEscapedKeyword(self: *Parser, span: ast.Span) Error!void {
        @branchHint(.cold);
        try self.report(span, "Keywords cannot contain escape characters.", .{
            .help = "Write the keyword without escapes",
            .parse_error = true,
        });
    }

    pub inline fn reportIfEscapedKeyword(self: *Parser, token: Token) Error!void {
        if (token.isEscaped()) try self.reportEscapedKeyword(token.span);
    }

    pub inline fn nextMayStartWith(self: *const Parser, byte: u8) bool {
        const next = self.lexer.peekByte();
        return next == byte or next == 0;
    }

    pub inline fn peekAhead(self: *Parser) Token {
        var peek = self.beginPeek();
        defer peek.end();
        return peek.next();
    }

    pub fn peekSecond(self: *Parser) Token {
        var peek = self.beginPeek();
        defer peek.end();
        _ = peek.next();
        return peek.next();
    }

    pub const Peek = struct {
        parser: *Parser,
        state: lexer.LexerState,
        cursor: u32,
        comments_len: usize,

        pub inline fn next(self: *Peek) Token {
            var token: Token = undefined;
            if (self.parser.lexer.tryNextTokenAlways(&token)) return token;
            return self.parser.lexer.nextToken() catch Token.invalid(self.parser.lexer.cursor);
        }

        pub inline fn end(self: Peek) void {
            self.parser.lexer.state = self.state;
            self.parser.lexer.cursor = self.cursor;
            self.parser.lexer.comments.shrinkRetainingCapacity(self.comments_len);
        }
    };

    pub inline fn beginPeek(self: *Parser) Peek {
        return .{
            .parser = self,
            .state = self.lexer.state,
            .cursor = self.lexer.cursor,
            .comments_len = self.lexer.comments.items.len,
        };
    }

    pub fn checkpoint(self: *const Parser) Checkpoint {
        return .{
            .lexer_cursor = self.lexer.cursor,
            .lexer_state = self.lexer.state,
            .lexer_mode = self.lexer.mode,
            .lexer_comments_len = self.lexer.comments.items.len,
            .current_token = self.current_token,
            .prev_token_end = self.prev_token_end,
            .nodes_len = self.tree.nodes.len,
            .extras_len = self.tree.extras.items.len,
            .decorator_sites_len = self.tree.decorator_sites.items.len,
            .diagnostics_len = self.diagnostics.items.len,
            .tokens_len = self.tokens.items.len,
            .jsx_skipped_tokens_len = self.jsx_skipped_tokens.items.len,
            .rest_property_names_len = self.rest_property_names.items.len,
            .strings_extra_len = self.tree.strings.extra.items.len,
            .context = self.context,
            .ts_context = self.ts_context,
            .state = self.state,
        };
    }

    pub const JsxTokenRange = struct { start: usize, end: usize };

    const JsxChildCheckpoint = struct {
        nodes: usize,
        extras: usize,
        decorator_sites: usize,
        rest_properties: usize,
        tokens: usize,
        skipped: usize,
        state: ParserState,
    };

    pub inline fn jsxChildCheckpoint(self: *const Parser) JsxChildCheckpoint {
        return .{
            .nodes = self.tree.nodes.len,
            .extras = self.tree.extras.items.len,
            .decorator_sites = self.tree.decorator_sites.items.len,
            .rest_properties = self.rest_property_names.items.len,
            .tokens = self.tokens.items.len,
            .skipped = self.jsx_skipped_tokens.items.len,
            .state = self.state,
        };
    }

    pub fn discardJsxChild(self: *Parser, cp: JsxChildCheckpoint, siblings_start: usize) Error!void {
        self.tree.nodes.shrinkRetainingCapacity(cp.nodes);
        self.tree.extras.shrinkRetainingCapacity(cp.extras);
        self.tree.decorator_sites.shrinkRetainingCapacity(cp.decorator_sites);
        self.rest_property_names.shrinkRetainingCapacity(cp.rest_properties);
        self.state = cp.state;
        switch (self.jsx_recovery_log) {
            .inactive => unreachable,
            .private => self.tokens.shrinkRetainingCapacity(cp.tokens),
            .public => {
                // 公开流必须留全；外层回收后，内层区间已被它覆盖。
                self.jsx_skipped_tokens.shrinkRetainingCapacity(cp.skipped);
                const end = self.tokens.items.len;
                if (cp.tokens == end) return;
                // 同一循环里，前一个子元素留到下一轮才消费的 `>` 不贡献恢复层级。
                // 不合并外层检查点仍可能回退的前缀。
                const skipped = self.jsx_skipped_tokens.items;
                if (skipped.len > siblings_start) {
                    const last = &skipped[skipped.len - 1];
                    if (last.end == cp.tokens or
                        (last.end + 1 == cp.tokens and self.tokens.items[last.end].tag == .greater_than))
                    {
                        last.end = end;
                        return;
                    }
                }
                try self.jsx_skipped_tokens.append(self.allocator(), .{ .start = cp.tokens, .end = end });
            },
        }
    }

    pub fn rewind(self: *Parser, cp: Checkpoint) void {
        self.truncateStringEscapes(cp.lexer_cursor);
        while (self.numeric_suffix_issues.getLastOrNull()) |span| {
            if (span.end <= cp.lexer_cursor) break;
            _ = self.numeric_suffix_issues.pop();
        }
        self.lexer.cursor = cp.lexer_cursor;
        self.lexer.state = cp.lexer_state;
        self.lexer.setMode(cp.lexer_mode);
        self.lexer.comments.shrinkRetainingCapacity(cp.lexer_comments_len);
        self.current_token = cp.current_token;
        self.prev_token_end = cp.prev_token_end;
        self.tree.nodes.shrinkRetainingCapacity(cp.nodes_len);
        self.tree.extras.shrinkRetainingCapacity(cp.extras_len);
        self.tree.decorator_sites.shrinkRetainingCapacity(cp.decorator_sites_len);
        self.diagnostics.shrinkRetainingCapacity(cp.diagnostics_len);
        self.tokens.shrinkRetainingCapacity(cp.tokens_len);
        self.jsx_skipped_tokens.shrinkRetainingCapacity(cp.jsx_skipped_tokens_len);
        // 试解析读出来的 `{ ...a: b }` 记录跟着一起回退：不然后面同一收尾位置的
        // 对象会拿到上一遍留下的重复记录
        self.rest_property_names.shrinkRetainingCapacity(cp.rest_property_names_len);
        self.tree.strings.truncate(cp.strings_extra_len);
        self.context = cp.context;
        self.ts_context = cp.ts_context;
        self.state = cp.state;
    }

    pub fn advanceWithRescannedToken(self: *Parser, token: Token) Error!?void {
        var rescanned = token;
        // a rescan past the current token completes it, one inside it supersedes it
        if (token.span.start >= self.current_token.span.end) {
            try self.commitToken(self.current_token);
        } else {
            rescanned.flags |= newlineFlag(self.current_token);
        }
        self.current_token = rescanned;
        return self.advance();
    }

    pub fn reScanCurrent(self: *Parser) Error!?void {
        const replaced = self.current_token;
        if (replaced.tag == .string_literal and replaced.hasInvalidEscape()) {
            self.truncateStringEscapes(replaced.span.start);
        }
        self.lexer.rewindTo(replaced.span.start);
        if (!try self.nextTokenInto(&self.current_token, null)) return null;
        self.current_token.flags |= newlineFlag(replaced);
    }

    // a rescan starts at the token it replaces, past the trivia that set the flag
    inline fn newlineFlag(token: Token) u8 {
        return token.flags & flagMask(.line_terminator_before);
    }

    pub inline fn finish(self: *Parser, start: u32, data: ast.NodeData) Error!ast.NodeIndex {
        return self.tree.addNode(data, .{ .start = start, .end = self.prev_token_end });
    }

    pub inline fn finishAt(
        self: *Parser,
        start: u32,
        last: ast.NodeIndex,
        data: ast.NodeData,
    ) Error!ast.NodeIndex {
        return self.tree.addNode(data, .{ .start = start, .end = self.tree.span(last).end });
    }

    pub fn finishStatement(self: *Parser, start: u32, data: ast.NodeData) Error!?ast.NodeIndex {
        _ = try self.eatSemicolon(self.prev_token_end) orelse return null;
        return try self.finish(start, data);
    }

    pub inline fn leaf(self: *Parser, data: ast.NodeData) Error!?ast.NodeIndex {
        const span = self.current_token.span;
        try self.advance() orelse return null;
        return try self.tree.addNode(data, span);
    }

    pub const List = struct {
        parser: *Parser,
        buffer: *std.ArrayList(ast.NodeIndex),
        start: usize,

        pub inline fn append(self: List, node: ast.NodeIndex) std.mem.Allocator.Error!void {
            if (self.buffer.items.len < self.buffer.capacity) {
                self.buffer.appendAssumeCapacity(node);
            } else {
                try self.grow(node);
            }
        }

        noinline fn grow(self: List, node: ast.NodeIndex) std.mem.Allocator.Error!void {
            @branchHint(.cold);
            try self.buffer.append(self.parser.allocator(), node);
        }

        pub inline fn parseSeparated(
            self: List,
            comptime close: ?TokenTag,
            comptime parseElement: anytype,
            args: anytype,
        ) Error!?void {
            const parser = self.parser;
            while (close == null or (parser.current_token.tag != close.? and !parser.at(.eof))) {
                const element = try @call(.auto, parseElement, .{parser} ++ args);
                try self.append(element orelse return null);
                if (!(try parser.eat(.comma) orelse return null)) break;
            }
        }

        pub inline fn items(self: List) []const ast.NodeIndex {
            return self.buffer.items[self.start..];
        }

        pub inline fn finish(self: List) Error!ast.IndexRange {
            return self.parser.tree.addExtra(self.items());
        }

        pub inline fn deinit(self: List) void {
            self.buffer.shrinkRetainingCapacity(self.start);
        }
    };

    pub inline fn list(self: *Parser) List {
        return .{ .parser = self, .buffer = &self.scratch, .start = self.scratch.items.len };
    }

    pub inline fn sideList(self: *Parser) List {
        return .{
            .parser = self,
            .buffer = &self.scratch_side,
            .start = self.scratch_side.items.len,
        };
    }

    pub noinline fn recordStatementDecorators(self: *Parser, decorators: ast.IndexRange, owner: ?ast.NodeIndex, body: BodyKind) Error!void {
        try self.tree.decorator_sites.append(self.allocator(), .{
            .first = self.tree.extra(decorators)[0],
            .owner = owner orelse .null,
            .context = switch (body) {
                .program => .file,
                .module_block => .module_block,
                else => .nested,
            },
            .with_body = self.ts_context.with_body,
        });
    }

    pub noinline fn recordParameterDecorators(self: *Parser, decorators: ast.IndexRange, owner: ast.NodeIndex) Error!void {
        try self.tree.decorator_sites.append(self.allocator(), .{
            .first = self.tree.extra(decorators)[0],
            .owner = owner,
            .context = .parameter,
            .with_body = self.ts_context.with_body,
        });
    }

    pub const ReportOptions = struct {
        help: ?[]const u8 = null,
        label: ?ast.Label = null,
        /// tsc 的规则码；没有对应 tsc 规则的诊断保持 0。
        code: u16 = 0,
        /// The layer of the rule this reports. A report from the parser is a
        /// grammar rule, and only the lexical error path overrides that.
        layer: ast.Layer = .syntax,
        /// 这条规则走 tsc checker 的 `grammarError*`，文件有解析错误时让位。
        checker_grammar: bool = false,
        /// 这条是真实的解析/词法错误，进 tsc 的 `parseDiagnostics`。
        parse_error: bool = false,
    };

    pub fn report(
        self: *Parser,
        span: ast.Span,
        message: []const u8,
        opts: ReportOptions,
    ) Error!void {
        @branchHint(.cold);
        const diagnostic = try self.buildDiagnostic(span, message, opts);
        try self.diagnostics.append(self.allocator(), diagnostic);
    }

    /// 报在 `index` 之前。tsc 的规则先报语句头、再报它包住的语句，而后者的诊断在
    /// 解析时就已进列表：插到这个位置能保住两段各自的先后，排序会打乱同段内部的顺序。
    pub fn reportBefore(
        self: *Parser,
        index: usize,
        span: ast.Span,
        message: []const u8,
        opts: ReportOptions,
    ) Error!void {
        @branchHint(.cold);
        const diagnostic = try self.buildDiagnostic(span, message, opts);
        try self.diagnostics.insert(self.allocator(), index, diagnostic);
    }

    /// 把诊断插到 `inside` 里已进表的诊断之前。tsc 的语句层规则排在表达式自己的诊断
    /// 之前，而 yuku 把一部分 checker 规则（如 TS17012）放在解析期报，追加会倒序。
    /// `from` 是本语句诊断的起点，扫描只看本语句，长度与文件里已有的诊断无关。
    pub fn insertionBefore(self: *const Parser, from: usize, inside: ast.Span) usize {
        var index = self.diagnostics.items.len;
        while (index > from and self.diagnostics.items[index - 1].span.start >= inside.start) {
            index -= 1;
        }
        return index;
    }

    /// 造一条诊断但不进表：块级规则先按源码顺序收集，最后一次性并回。
    pub fn buildDiagnostic(
        self: *Parser,
        span: ast.Span,
        message: []const u8,
        opts: ReportOptions,
    ) Error!ast.Diagnostic {
        const alloc = self.allocator();
        return .{
            .message = message,
            .span = span,
            .help = opts.help,
            .labels = if (opts.label) |label| try alloc.dupe(ast.Label, &.{label}) else &.{},
            .code = opts.code,
            .layer = opts.layer,
            .checker_grammar = opts.checker_grammar,
            .parse_error = opts.parse_error,
        };
    }

    pub fn reportExpected(self: *Parser, message: []const u8, opts: ReportOptions) Error!void {
        @branchHint(.cold);
        const expected_message = try self.fmt("{s}, but found {s}", .{
            message,
            try self.describeToken(self.current_token),
        });
        var report_opts = opts;
        report_opts.parse_error = true;
        try self.report(self.current_token.span, expected_message, report_opts);
    }

    pub fn fail(
        self: *Parser,
        span: ast.Span,
        message: []const u8,
        opts: ReportOptions,
    ) Error!?ast.NodeIndex {
        @branchHint(.cold);
        try self.report(span, message, opts);
        return null;
    }

    pub fn failExpected(
        self: *Parser,
        message: []const u8,
        opts: ReportOptions,
    ) Error!?ast.NodeIndex {
        @branchHint(.cold);
        try self.reportExpected(message, opts);
        return null;
    }

    pub fn reportLexicalError(self: *Parser, lex_err: lexer.LexicalError) Error!void {
        return self.reportLexicalErrorAt(lex_err, self.lexer.cursor);
    }

    noinline fn reportLexicalErrorAt(self: *Parser, lex_err: lexer.LexicalError, cursor: u32) Error!void {
        @branchHint(.cold);
        std.debug.assert(cursor <= self.source.len);
        const width: u32 = if (cursor == self.source.len)
            0
        else if (util.Utf.codePointAt(self.source, cursor)) |code_point|
            code_point.len
        else |_|
            1;
        try self.report(
            .{ .start = cursor, .end = cursor + width },
            lexer.getLexicalErrorMessage(lex_err),
            .{
                .help = lexer.getLexicalErrorHelp(lex_err),
                .layer = .lexical,
                .parse_error = true,
            },
        );
    }

    pub fn describeToken(self: *Parser, token: Token) Error![]const u8 {
        @branchHint(.cold);
        if (token.tag == .eof) return "end of file";
        const text = token.tag.toString() orelse token.text(self.source);
        if (text.len > 0 and (text[0] == '\'' or text[0] == '"' or text[0] == '`')) return text;
        return self.fmt("'{s}'", .{text});
    }

    pub fn fmt(self: *Parser, comptime format: []const u8, args: anytype) Error![]u8 {
        @branchHint(.cold);
        return self.allocator().print(format, args);
    }

    pub fn recover(self: *Parser, terminator: ?TokenTag) Error!void {
        while (!self.at(.eof)) {
            // a failed rescan leaves the lexer inside the current token, which is then stale
            if (self.current_token.span.end <= self.lexer.cursor) {
                try self.commitToken(self.current_token);
            }
            self.current_token = try self.recoverNextToken();
            if (self.current_token.tag == terminator) break;
            // 语句边界停在行首的语句起始标记上：关键字，或装饰器的 `@`——`@tag function
            // f() {}` 是一条新语句，不是上一条失败语句剩下的标记
            if (self.current_token.hasLineTerminatorBefore() and
                (self.current_token.tag.isKeyword() or self.current_token.tag == .at)) break;
        }
    }

    fn recoverNextToken(self: *Parser) Error!Token {
        while (true) {
            var token: Token = undefined;
            var issues: lexer.ScanIssues = .{};
            self.lexer.nextTokenInto(&token, &issues) catch |e| {
                if (e == error.OutOfMemory) return error.OutOfMemory;
                if (issues.numeric_suffix) |span| try self.recordNumericSuffix(span);
                if (self.lexer.cursor < self.source.len) {
                    self.lexer.cursor += 1;
                } else {
                    return Token.eof(@intCast(self.source.len));
                }
                continue;
            };
            if (issues.escape) |bad_escape| try self.recordStringEscape(token.span.end, bad_escape);
            if (issues.numeric_suffix) |span| try self.recordNumericSuffix(span);
            return token;
        }
    }

    fn stripParenthesizedNodes(tree: *ast.Tree) void {
        const datas = tree.nodes.items(.data);
        const spans = tree.nodes.items(.span);
        for (0..datas.len) |i| {
            var inner: u32 = @intCast(i);
            while (true) {
                inner = switch (datas[inner]) {
                    .parenthesized_expression => |p| @backingInt(p.expression),
                    .ts_parenthesized_type => |p| @backingInt(p.type_annotation),
                    else => break,
                };
            }
            if (inner == i) continue;
            datas[i] = datas[inner];
            spans[i] = spans[inner];
        }
    }

    fn ensureCapacity(self: *Parser) Error!void {
        std.debug.assert(self.tree.nodes.capacity == 0);
        const alloc = self.allocator();
        const source_len = self.source.len;
        const is_small = source_len < 512_000;
        const estimated_nodes = if (is_small) @max(256, source_len / 2) else source_len / 4;
        const estimated_extra = if (is_small) source_len / 6 else source_len / 12;

        try self.tree.nodes.ensureTotalCapacity(alloc, estimated_nodes);
        try self.tree.extras.ensureTotalCapacity(alloc, estimated_extra);
        try self.scratch.ensureTotalCapacity(alloc, 1024);
        try self.scratch_side.ensureTotalCapacity(alloc, 128);
        if (self.options.tokens) {
            try self.tokens.ensureTotalCapacity(alloc, @max(64, source_len / 3));
        }
    }
};

pub const Checkpoint = struct {
    lexer_cursor: u32,
    lexer_state: lexer.LexerState,
    lexer_mode: lexer.LexerMode,
    lexer_comments_len: usize,

    current_token: Token,
    prev_token_end: u32,

    nodes_len: usize,
    extras_len: usize,
    decorator_sites_len: usize,
    diagnostics_len: usize,
    tokens_len: usize,
    jsx_skipped_tokens_len: usize,
    rest_property_names_len: usize,
    strings_extra_len: usize,

    context: Context,
    ts_context: TsContext,
    state: ParserState,
};

/// Parses JavaScript or TypeScript source into a `Tree`. Call `deinit()` to free it.
pub fn parse(
    child_allocator: std.mem.Allocator,
    source: []const u8,
    options: Options,
) std.mem.Allocator.Error!ast.Tree {
    if (source.len >= std.math.maxInt(u32)) return error.OutOfMemory;
    var parser: Parser = .{
        .tree = ast.Tree.init(child_allocator, source),
        .source = source,
        .options = options,
        .collect_tokens = options.tokens,
        .lexer = undefined,
        .current_token = Token.eof(0),
    };
    parser.tree.source_type = options.source_type;
    parser.tree.lang = options.lang;
    parser.tree.max_depth = options.max_depth;
    return parser.parse() catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.NestedTooDeeply => nestedTooDeeply(
            child_allocator,
            source,
            options,
            parser.current_token.span,
        ),
    };
}

fn nestedTooDeeply(
    child_allocator: std.mem.Allocator,
    source: []const u8,
    options: Options,
    span: ast.Span,
) std.mem.Allocator.Error!ast.Tree {
    const end: u32 = @intCast(source.len);
    var tree: ast.Tree = .init(child_allocator, source);
    errdefer tree.deinit();
    tree.source_type = options.source_type;
    tree.lang = options.lang;
    tree.max_depth = options.max_depth;
    try tree.addDiagnostic(.{
        .message = "Code is nested too deeply to parse",
        .span = span,
        .help = "Split the code into smaller functions or expressions",
    });
    tree.root = try tree.addNode(.{ .program = .{
        .source_type = if (tree.source_type == .module) .module else .script,
        .body = .empty,
    } }, .{ .start = 0, .end = end });
    if (options.tokens) tree.tokens = try tree.allocator().dupe(Token, &.{.eof(end)});
    return tree;
}
