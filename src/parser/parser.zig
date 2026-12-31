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
const traverser_basic = @import("traverser/basic.zig");
const dialect = @import("dialect.zig");

/// How comments are collected and attached to their nodes.
pub const CommentMode = enum { none, collect, attach };

pub const Options = struct {
    /// How the source is parsed. `.commonjs` treats the top level as a function body.
    source_type: ast.SourceType = .module,
    /// Language variant that decides which syntax features are enabled.
    lang: ast.Lang = .js,
    /// Whether parenthesized expressions are kept as `ParenthesizedExpression` nodes.
    /// When false, only redundant parentheses are removed; recovery-required
    /// parentheses remain.
    preserve_parens: bool = true,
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
    /// 处在 async 函数/箭头的头和体里：这里的无操作数 `await` 是运算符真错，不走
    /// module 顶层的 reserved identifier 恢复。普通 module 顶层也能用 await 运算符，
    /// 所以这个位只区分 async 语法上下文，而不是「能否出现 await 运算符」。
    await_operator: bool = false,
};

pub const TsContext = packed struct {
    ambient: bool = false,
    disallow_conditional_types: bool = false,
};

const ParserState = struct {
    // `{ a = 1 }` defaults not yet part of a pattern, any left at the end are errors
    cover_init_names: u32 = 0,
    // `(a) = b` is legal, but the same node is a syntax error in binding position
    stripped_paren: ?ast.NodeIndex = null,
    // 只有确实恢复了 `()` 或 `(a,)` 才需要在 pp:false 的 strip 里保护其 Paren。
    has_recovery_parens: bool = false,
};

pub const Error = std.mem.Allocator.Error || error{NestedTooDeeply};

pub const PrivateDiagnosticOriginKind = enum(u8) {
    bare_primary,
    invalid_assignable_private,
    invalid_binding_private,
};

pub const PrivateDiagnosticOrigin = struct {
    diagnostic_index: u32,
    node: ast.NodeIndex,
    kind: PrivateDiagnosticOriginKind,
    escaped: bool = false,
};

pub const FunctionBodyEofEvent = struct {
    diagnostic_index: u32,
    owner_node: ast.NodeIndex,
    body: ast.IndexRange,
    body_start: u32,
    body_end: u32,
};

pub const DiagnosticOrigin = union(enum) {
    private_origin: PrivateDiagnosticOrigin,
    function_body_eof: FunctionBodyEofEvent,

    pub inline fn diagnosticIndex(origin: DiagnosticOrigin) u32 {
        return switch (origin) {
            inline else => |part| part.diagnostic_index,
        };
    }
};

pub const Parser = struct {
    tree: ast.Tree,
    source: []const u8,
    options: Options,
    depth: u32 = 0,
    lexer: lexer.Lexer,
    diagnostics: if (dialect.bound)
        std.ArrayList(ast.Diagnostic)
    else
        std.ArrayList(DiagnosticOrigin) = .empty,
    tokens: std.ArrayList(Token) = .empty,

    current_token: Token,
    // spans must stop at a consumed delimiter, not at the next token past trivia
    prev_token_end: u32 = 0,

    scratch: std.ArrayList(ast.NodeIndex) = .empty,
    scratch_side: std.ArrayList(ast.NodeIndex) = .empty,
    scratch_string: std.ArrayList(u8) = .empty,

    context: Context = .{},
    ts_context: TsContext = .{},
    state: ParserState = .{},

    /// 当前箭头参数头试读的冲突槽。只在这次试读的形参头解析期间有效；嵌套函数
    /// 体、方法和另一层箭头试读要么清空、要么换自己的槽，不能写到外层。事实不在
    /// checkpoint 里，由拥有局部槽的调用方在回卷前自行读取。
    await_head_conflict: ?*bool = null,

    ts_rejected_speculations: std.AutoHashMapUnmanaged(Speculation, bool) = .empty,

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

        // ScriptBody is [~Yield, ~Await, ~Return], ModuleItemList is [+Await], and a
        // commonjs body is [+Return]
        self.context.await = self.tree.isModule();
        self.context.@"return" = self.tree.source_type == .commonjs;
        self.ts_context.ambient = self.tree.lang == .dts;

        try self.advance() orelse {
            self.current_token = try self.recoverNextToken();
        };

        try self.ensureCapacity();

        const body = try self.parseBody(null, .program);
        if (self.state.cover_init_names > 0) try grammar.reportCoverInitializedNames(self);

        std.debug.assert(self.at(.eof));
        if (collect_tokens) try self.tokens.append(self.allocator(), self.current_token);

        self.tree.root = try self.tree.addNode(.{ .program = .{
            .source_type = if (self.tree.source_type == .module) .module else .script,
            .body = body,
            .hashbang = if (self.lexer.hashbang) |h| .{
                .value = self.tree.sourceSlice(h.start, h.start + h.len),
            } else null,
        } }, .{ .start = 0, .end = self.current_token.span.end });

        if (comptime dialect.bound) {
            self.tree.diagnostics = self.diagnostics;
        } else {
            self.trimPrivateOrigins(self.tree.diagnostics.items.len);
            if (self.diagnostics.items.len != 0) try self.normalizePrivateDestructuring();
        }
        if (!self.options.preserve_parens) {
            if (self.state.has_recovery_parens)
                stripParenthesizedNodes(&self.tree, true)
            else
                stripParenthesizedNodes(&self.tree, false);
        }
        const collected = self.lexer.comments.items;
        if (self.options.comments == .attach) try comments.attach(&self.tree, collected);
        self.tree.comments = collected;
        if (collect_tokens) self.tree.tokens = self.tokens.items;
        return self.tree;
    }

    pub inline fn diagnosticCount(self: *const Parser) usize {
        if (comptime dialect.bound) return self.diagnostics.items.len;
        return self.tree.diagnostics.items.len;
    }

    fn activeDiagnostics(self: *Parser) *std.ArrayList(ast.Diagnostic) {
        if (comptime dialect.bound) return &self.diagnostics;
        return &self.tree.diagnostics;
    }

    pub fn trimPrivateOrigins(self: *Parser, diagnostic_count: usize) void {
        if (comptime !dialect.bound) {
            var len = self.diagnostics.items.len;
            while (len > 0 and
                self.diagnostics.items[len - 1].diagnosticIndex() >= diagnostic_count)
            {
                len -= 1;
            }
            self.diagnostics.shrinkRetainingCapacity(len);
        }
    }

    pub fn recordPrivateDiagnosticOrigin(
        self: *Parser,
        node: ast.NodeIndex,
        kind: PrivateDiagnosticOriginKind,
        escaped: bool,
    ) Error!void {
        if (comptime !dialect.bound) {
            if (self.tree.lang != .ts and self.tree.lang != .tsx) return;
            const count = self.tree.diagnostics.items.len;
            std.debug.assert(count > 0);
            try self.diagnostics.append(self.allocator(), .{ .private_origin = .{
                .diagnostic_index = @intCast(count - 1),
                .node = node,
                .kind = kind,
                .escaped = escaped,
            } });
        }
    }

    pub fn recordFunctionBodyEofEvent(
        self: *Parser,
        owner_node: ast.NodeIndex,
        body: ast.IndexRange,
        body_start: u32,
        body_end: u32,
    ) Error!void {
        if (comptime !dialect.bound) {
            std.debug.assert(self.depth == 1);
            const count = self.diagnosticCount();
            std.debug.assert(count > 0);
            try self.diagnostics.append(self.allocator(), .{ .function_body_eof = .{
                .diagnostic_index = @intCast(count - 1),
                .owner_node = owner_node,
                .body = body,
                .body_start = body_start,
                .body_end = body_end,
            } });
        }
    }

    fn collectAcceptedPrivateLeaves(
        self: *Parser,
        root: ast.NodeIndex,
        accepted: *std.AutoHashMapUnmanaged(ast.NodeIndex, void),
    ) std.mem.Allocator.Error!void {
        var pending: std.ArrayList(ast.NodeIndex) = .empty;
        defer pending.deinit(self.allocator());
        try pending.append(self.allocator(), root);

        while (pending.pop()) |node| {
            switch (self.tree.data(node)) {
                .private_identifier => try accepted.put(self.allocator(), node, {}),
                .array_pattern => |pattern| {
                    for (self.tree.extra(pattern.elements)) |element| {
                        if (element != .null) try pending.append(self.allocator(), element);
                    }
                    if (pattern.rest != .null) try pending.append(self.allocator(), pattern.rest);
                },
                .object_pattern => |pattern| {
                    for (self.tree.extra(pattern.properties)) |property| {
                        const property_data = self.tree.data(property);
                        if (property_data != .binding_property) continue;
                        try pending.append(self.allocator(), property_data.binding_property.value);
                    }
                    if (pattern.rest != .null) try pending.append(self.allocator(), pattern.rest);
                },
                .assignment_pattern => |pattern| try pending.append(self.allocator(), pattern.left),
                .binding_rest_element => |rest| try pending.append(self.allocator(), rest.argument),
                else => {},
            }
        }
    }

    fn normalizePrivateDestructuring(self: *Parser) Error!void {
        if (comptime dialect.bound) return;
        if (self.tree.lang != .ts and self.tree.lang != .tsx) return;
        if (self.diagnostics.items.len == 0) return;

        var has_binding_origin = false;
        scan: for (self.diagnostics.items) |origin| {
            switch (origin) {
                .private_origin => |private| {
                    if (private.kind == .invalid_binding_private) {
                        has_binding_origin = true;
                        break :scan;
                    }
                },
                .function_body_eof => {},
            }
        }
        if (!has_binding_origin) return;

        var accepted: std.AutoHashMapUnmanaged(ast.NodeIndex, void) = .empty;
        defer accepted.deinit(self.allocator());
        var collector: PrivateLeafCollector = .{ .parser = self, .accepted = &accepted };
        try traverser_basic.traverse(PrivateLeafCollector, &self.tree, &collector);
        if (accepted.count() == 0) return;

        var first_diag: std.AutoHashMapUnmanaged(ast.NodeIndex, u32) = .empty;
        defer first_diag.deinit(self.allocator());
        for (self.diagnostics.items) |entry| switch (entry) {
            .private_origin => |origin| {
                if (!accepted.contains(origin.node) or first_diag.contains(origin.node)) continue;
                if (self.tree.data(origin.node) != .private_identifier or
                    origin.kind != .bare_primary or origin.escaped)
                {
                    _ = accepted.remove(origin.node);
                    continue;
                }
                try first_diag.put(self.allocator(), origin.node, origin.diagnostic_index);
            },
            .function_body_eof => {},
        };
        if (first_diag.count() == 0) return;

        var owned: std.AutoHashMapUnmanaged(u32, ast.NodeIndex) = .empty;
        defer owned.deinit(self.allocator());
        for (self.diagnostics.items) |entry| switch (entry) {
            .private_origin => |origin| {
                if (first_diag.contains(origin.node)) {
                    try owned.put(self.allocator(), origin.diagnostic_index, origin.node);
                }
            },
            .function_body_eof => {},
        };

        var write: usize = 0;
        for (self.tree.diagnostics.items, 0..) |diagnostic, index| {
            if (owned.get(@intCast(index))) |node| {
                if (first_diag.get(node).? != @as(u32, @intCast(index))) continue;
                var replacement = diagnostic;
                replacement.message = "Private identifiers are not allowed outside class bodies";
                replacement.help = null;
                replacement.labels = &.{};
                replacement.code = 18016;
                replacement.layer = .syntax;
                replacement.severity = .@"error";
                self.tree.diagnostics.items[write] = replacement;
                write += 1;
                const span = self.tree.span(node);
                self.tree.setData(node, .{ .binding_identifier = .{
                    .name = .{ .start = span.start, .end = span.end },
                } });
            } else {
                if (write != index) self.tree.diagnostics.items[write] = diagnostic;
                write += 1;
            }
        }
        self.tree.diagnostics.shrinkRetainingCapacity(write);
    }

    inline fn commitToken(self: *Parser, token: Token) Error!void {
        if (!self.options.tokens) return;
        // the initial placeholder or an empty jsx text run
        if (token.span.start == token.span.end) return;
        if (self.tokens.items.len < self.tokens.capacity) {
            self.tokens.appendAssumeCapacity(token);
        } else {
            try self.tokens.append(self.allocator(), token);
        }
    }

    pub const BodyKind = enum { program, function, module_block, other };

    pub fn parseBody(self: *Parser, terminator: ?TokenTag, kind: BodyKind) Error!ast.IndexRange {
        self.context.directive_prologue = kind != .other;
        defer self.context.directive_prologue = false;

        const body = self.list();
        defer body.deinit();

        while (!self.at(.eof) and self.current_token.tag != terminator) {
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
        if (!token.isEscaped()) return self.tree.sourceSlice(span.start, span.end);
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

    pub const FunctionContext = struct {
        context: Context,
        await_head_conflict: ?*bool,
    };

    /// Saves the context around a nested function and suspends the enclosing
    /// arrow-head conflict sink. Like `[Await]`/`[Yield]`, the sink belongs to the
    /// function boundary: a nested parameter list or body cannot write through it.
    pub inline fn saveFunctionContext(self: *Parser) FunctionContext {
        const outer: FunctionContext = .{
            .context = self.context,
            .await_head_conflict = self.await_head_conflict,
        };
        self.await_head_conflict = null;
        return outer;
    }

    /// Sets `[Await]` and `[Yield]` for a nested function and returns the context around it,
    pub inline fn enterFunction(
        self: *Parser,
        is_async: bool,
        is_generator: bool,
    ) FunctionContext {
        const outer = self.saveFunctionContext();
        self.context.await = is_async;
        self.context.await_operator = is_async;
        self.context.yield = is_generator;
        return outer;
    }

    /// Restores `[Await]`, `[Yield]`, and `[Return]`. The other flags follow statements.
    pub inline fn leaveFunction(self: *Parser, outer: FunctionContext) void {
        self.context.await = outer.context.await;
        self.context.await_operator = outer.context.await_operator;
        self.context.yield = outer.context.yield;
        self.context.@"return" = outer.context.@"return";
        self.await_head_conflict = outer.await_head_conflict;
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
        self.prev_token_end = self.current_token.span.end;
        var advanced: ?void = {};
        if (!self.lexer.tryNextToken(&self.current_token)) {
            if (!try self.advanceSlow()) advanced = null;
        }
        return advanced;
    }

    noinline fn advanceSlow(self: *Parser) Error!bool {
        const leaving = self.current_token;
        const fast = self.options.tokens and self.lexer.tryNextTokenAlways(&self.current_token);
        if (!fast) {
            const scanned = @call(.always_inline, nextTokenInto, .{ self, &self.current_token });
            if (!try scanned) return false;
        }
        try self.commitToken(leaving);
        return true;
    }

    fn nextTokenInto(self: *Parser, out: *Token) Error!bool {
        self.lexer.nextTokenInto(out) catch |e| {
            if (e == error.OutOfMemory) return error.OutOfMemory;
            try self.reportLexicalError(@errorCast(e));
            return false;
        };
        return true;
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
        var statement_end: ?u32 = end;
        if (self.current_token.tag == .semicolon) {
            statement_end = self.current_token.span.end;
            if (try self.advance() == null) statement_end = null;
        } else if (!self.canInsertSemicolon()) {
            try self.reportMissingSemicolon();
            statement_end = null;
        }
        return statement_end;
    }

    /// 读完一条普通表达式语句后的终止符：真正的分号和合法 ASI 与
    /// eatSemicolon 同路径；只有已完整读出的表达式遇到无法开始 ASI 的下一
    /// token 时，报一次分隔符错误，保留这条表达式语句，不消费该 token。
    /// 检查顺序与 eatSemicolon 一致，合法输入的路径不增加一次 token 判断。
    pub inline fn eatExpressionStatementSemicolon(
        self: *Parser,
        end: u32,
    ) Error!?u32 {
        if (self.current_token.tag == .semicolon) {
            const statement_end = self.current_token.span.end;
            if (try self.advance() == null) return null;
            return statement_end;
        }
        if (!self.canInsertSemicolon()) try self.reportMissingSemicolon();
        return end;
    }

    fn reportMissingSemicolon(self: *Parser) Error!void {
        @branchHint(.cold);
        try self.reportExpected("Expected ';' after the statement", .{
            .help = "Add ';' or a line break before it",
        });
    }

    /// https://tc39.es/ecma262/#sec-rules-of-automatic-semicolon-insertion
    pub inline fn canInsertSemicolon(self: *const Parser) bool {
        const token = self.current_token;
        return token.tag == .eof or token.hasLineTerminatorBefore() or token.tag == .right_brace;
    }

    pub noinline fn reportEscapedKeyword(self: *Parser, span: ast.Span) Error!void {
        @branchHint(.cold);
        try self.report(span, "Keywords cannot contain escape characters", .{
            .help = "Write the keyword without escapes",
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
            .diagnostics_len = self.diagnosticCount(),
            .tokens_len = self.tokens.items.len,
            .context = self.context,
            .ts_context = self.ts_context,
            .state = self.state,
        };
    }

    pub fn rewind(self: *Parser, cp: Checkpoint) void {
        self.lexer.cursor = cp.lexer_cursor;
        self.lexer.state = cp.lexer_state;
        self.lexer.setMode(cp.lexer_mode);
        self.lexer.comments.shrinkRetainingCapacity(cp.lexer_comments_len);
        self.current_token = cp.current_token;
        self.prev_token_end = cp.prev_token_end;
        self.tree.nodes.shrinkRetainingCapacity(cp.nodes_len);
        self.tree.extras.shrinkRetainingCapacity(cp.extras_len);
        self.activeDiagnostics().shrinkRetainingCapacity(cp.diagnostics_len);
        self.tokens.shrinkRetainingCapacity(cp.tokens_len);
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
        self.lexer.rewindTo(replaced.span.start);
        if (!try self.nextTokenInto(&self.current_token)) return null;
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

    pub const ReportOptions = struct {
        help: ?[]const u8 = null,
        label: ?ast.Label = null,
        /// The layer of the rule this reports. A report from the parser is a
        /// grammar rule, and only the lexical error path overrides that.
        layer: ast.Layer = .syntax,
        /// 该规则的 TypeScript 诊断码；0 表示映射尚未确认或尚未分配，或该规则
        /// 没有对应的 tsc 码。
        code: u16 = 0,
    };

    pub fn report(
        self: *Parser,
        span: ast.Span,
        message: []const u8,
        opts: ReportOptions,
    ) Error!void {
        @branchHint(.cold);
        const alloc = self.allocator();
        const diagnostic: ast.Diagnostic = .{
            .message = message,
            .span = span,
            .help = opts.help,
            .labels = if (opts.label) |label| try alloc.dupe(ast.Label, &.{label}) else &.{},
            .layer = opts.layer,
            .code = opts.code,
        };
        if (comptime dialect.bound) {
            try self.diagnostics.append(alloc, diagnostic);
        } else {
            self.trimPrivateOrigins(self.tree.diagnostics.items.len);
            try self.tree.diagnostics.append(alloc, diagnostic);
        }
    }

    pub fn reportExpected(self: *Parser, message: []const u8, opts: ReportOptions) Error!void {
        @branchHint(.cold);
        const expected_message = try self.fmt("{s}, but found {s}", .{
            message,
            try self.describeToken(self.current_token),
        });
        try self.report(self.current_token.span, expected_message, opts);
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

    pub noinline fn reportLexicalError(self: *Parser, lex_err: lexer.LexicalError) Error!void {
        @branchHint(.cold);
        const cursor = self.lexer.cursor;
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
                // code 属于规则本身，各词法规则自报其码；tsc 码未确认的保持 0
                .code = switch (lex_err) {
                    error.UnterminatedString => 1002,
                    error.NonTerminatedTemplateLiteral => 1160,
                    error.UnterminatedMultiLineComment => 1010,
                    else => 0,
                },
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
            if (self.current_token.hasLineTerminatorBefore() and
                self.current_token.tag.isKeyword()) break;
        }
    }

    fn recoverNextToken(self: *Parser) Error!Token {
        while (true) {
            return self.lexer.nextToken() catch |e| {
                if (e == error.OutOfMemory) return error.OutOfMemory;
                if (self.lexer.cursor < self.source.len) {
                    self.lexer.cursor += 1;
                } else {
                    return Token.eof(@intCast(self.source.len));
                }
                continue;
            };
        }
    }

    fn sequenceEndsWithMissingExpression(tree: *const ast.Tree, index: ast.NodeIndex) bool {
        const data = tree.data(index);
        if (data != .sequence_expression) return false;
        const expressions = tree.extra(data.sequence_expression.expressions);
        if (expressions.len == 0) return false;
        return tree.isEmptyExpressionPlaceholder(expressions[expressions.len - 1]);
    }

    fn stripParenthesizedNodes(tree: *ast.Tree, comptime keep_recovery_parens: bool) void {
        const datas = tree.nodes.items(.data);
        const spans = tree.nodes.items(.span);
        for (0..datas.len) |i| {
            var inner: u32 = @intCast(i);
            while (true) {
                switch (datas[inner]) {
                    .parenthesized_expression => |p| {
                        if (comptime keep_recovery_parens) {
                            // `()` / `(a,)` 恢复的括号是恢复必需的：去掉 Seq 的括号会
                            // 把 `[a, ]` / `[a, ] = x` 洗成另一个合法树。其余 Paren 链
                            // 照旧 unwrap；检查只在确实有过这类恢复后才编译进来。
                            if (tree.isEmptyExpressionPlaceholder(p.expression) or
                                sequenceEndsWithMissingExpression(tree, p.expression)) break;
                        }
                        inner = @backingInt(p.expression);
                    },
                    .ts_parenthesized_type => |p| inner = @backingInt(p.type_annotation),
                    else => break,
                }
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

const PrivateLeafCollector = struct {
    parser: *Parser,
    accepted: *std.AutoHashMapUnmanaged(ast.NodeIndex, void),
    ambient_depth: u32 = 0,

    fn startsAmbient(data: ast.NodeData) bool {
        return switch (data) {
            .class => |class| class.declare,
            .variable_declaration => |decl| decl.declare,
            .function => |function| function.declare,
            .ts_type_alias_declaration => |decl| decl.declare,
            .ts_interface_declaration => |decl| decl.declare,
            .ts_enum_declaration => |decl| decl.declare,
            .ts_module_declaration => |decl| decl.declare,
            .ts_global_declaration => |decl| decl.declare,
            else => false,
        };
    }

    pub fn enter_node(
        self: *PrivateLeafCollector,
        data: ast.NodeData,
        _: ast.NodeIndex,
        _: *traverser_basic.Ctx,
    ) void {
        if (startsAmbient(data)) self.ambient_depth += 1;
    }

    pub fn exit_node(
        self: *PrivateLeafCollector,
        data: ast.NodeData,
        _: ast.NodeIndex,
        _: *traverser_basic.Ctx,
    ) void {
        if (startsAmbient(data)) self.ambient_depth -= 1;
    }

    pub fn enter_variable_declaration(
        self: *PrivateLeafCollector,
        decl: ast.VariableDeclaration,
        node: ast.NodeIndex,
        ctx: *traverser_basic.Ctx,
    ) std.mem.Allocator.Error!void {
        if (decl.kind != .@"const" or decl.declare or self.ambient_depth != 0) return;

        if (ctx.path.parent()) |parent| {
            switch (ctx.tree.data(parent)) {
                .for_statement => |statement| if (statement.init == node) return,
                .for_in_statement => |statement| if (statement.left == node) return,
                .for_of_statement => |statement| if (statement.left == node) return,
                else => {},
            }
        }

        for (ctx.tree.extra(decl.declarators)) |declarator| {
            const declarator_data = ctx.tree.data(declarator);
            if (declarator_data != .variable_declarator) continue;
            const id = declarator_data.variable_declarator.id;
            const id_data = ctx.tree.data(id);
            if (id_data != .array_pattern and id_data != .object_pattern) continue;
            try self.parser.collectAcceptedPrivateLeaves(id, self.accepted);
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
    diagnostics_len: usize,
    tokens_len: usize,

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
        .lexer = undefined,
        .current_token = Token.eof(0),
    };
    parser.tree.source_type = options.source_type;
    parser.tree.lang = options.lang;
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

test "owned diagnostic origins survive rewind until the next report retires them" {
    if (comptime dialect.bound) return error.SkipZigTest;
    const testing = std.testing;
    const source = "/* owned diagnostic ABA test */";
    var p: Parser = .{
        .tree = ast.Tree.init(testing.allocator, source),
        .source = source,
        .options = .{ .lang = .ts },
        .lexer = undefined,
        .current_token = Token.eof(0),
    };
    defer p.tree.deinit();
    p.tree.lang = .ts;
    p.tree.source_type = .module;
    p.lexer = lexer.Lexer.init(source, testing.allocator, .module, false);
    p.lexer.setFastOpen(true);

    try p.report(.{ .start = 0, .end = 1 }, "first", .{});
    const cp = p.checkpoint();
    const trial = try p.tree.addNode(.{ .null_literal = .{} }, .{ .start = 0, .end = 0 });
    try p.report(.{ .start = 1, .end = 2 }, "trial", .{});
    try p.recordPrivateDiagnosticOrigin(trial, .bare_primary, false);
    try testing.expectEqual(@as(usize, 1), p.diagnostics.items.len);

    p.rewind(cp);
    p.rewind(cp);
    try testing.expectEqual(@as(usize, 1), p.tree.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), p.diagnostics.items.len); // old record still live before next report

    const reused = try p.tree.addNode(.{ .null_literal = .{} }, .{ .start = 0, .end = 0 });
    try testing.expectEqual(trial, reused);
    try p.report(.{ .start = 2, .end = 3 }, "ordinary", .{}); // must retire stale index 1 first
    try testing.expectEqual(@as(usize, 2), p.tree.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 0), p.diagnostics.items.len);

    try p.recordPrivateDiagnosticOrigin(reused, .invalid_binding_private, false);
    try testing.expectEqual(@as(usize, 1), p.diagnostics.items.len);
    try testing.expectEqual(@as(u32, 1), p.diagnostics.items[0].private_origin.diagnostic_index);
    try testing.expectEqual(reused, p.diagnostics.items[0].private_origin.node);
}

test "owned diagnostic origins are retired at finalization when no report follows rewind" {
    if (comptime dialect.bound) return error.SkipZigTest;
    const testing = std.testing;
    const source = "/* owned diagnostic final-only ABA test */";
    var p: Parser = .{
        .tree = ast.Tree.init(testing.allocator, source),
        .source = source,
        .options = .{ .lang = .ts },
        .lexer = undefined,
        .current_token = Token.eof(0),
    };
    defer p.tree.deinit();
    p.tree.lang = .ts;
    p.tree.source_type = .module;
    p.lexer = lexer.Lexer.init(source, testing.allocator, .module, false);
    p.lexer.setFastOpen(true);

    try p.report(.{ .start = 0, .end = 1 }, "first", .{});
    const cp = p.checkpoint();
    try p.report(.{ .start = 1, .end = 2 }, "trial", .{});
    try p.recordPrivateDiagnosticOrigin(@fromBackingInt(@intCast(0)), .bare_primary, false);
    try testing.expectEqual(@as(usize, 1), p.diagnostics.items.len); // old record exists

    p.rewind(cp);
    try testing.expectEqual(@as(usize, 1), p.diagnostics.items.len);
    p.trimPrivateOrigins(p.tree.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 0), p.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), p.tree.diagnostics.items.len);
}

test "ordinary report and private origin allocation failures return OutOfMemory" {
    const testing = std.testing;
    for ([_][]const u8{
        "const x = ;",
        "const [#x]=arr;",
    }) |source| {
        var index: usize = 0;
        while (true) : (index += 1) {
            var failing: std.testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = index });
            var tree = parse(failing.allocator(), source, .{ .lang = .ts }) catch |err| {
                try testing.expectEqual(error.OutOfMemory, err);
                continue;
            };
            defer tree.deinit();
            try testing.expect(!failing.has_induced_failure);
            break;
        }
    }
}

test "cold EOF event origins survive rewind until the next trim" {
    if (comptime dialect.bound) return error.SkipZigTest;
    const testing = std.testing;
    const source = "/* cold EOF event rewind test */";
    var p: Parser = .{
        .tree = ast.Tree.init(testing.allocator, source),
        .source = source,
        .options = .{ .lang = .ts },
        .lexer = undefined,
        .current_token = Token.eof(0),
    };
    defer p.tree.deinit();
    p.tree.lang = .ts;
    p.tree.source_type = .module;
    p.lexer = lexer.Lexer.init(source, testing.allocator, .module, false);
    p.lexer.setFastOpen(true);

    try p.report(.{ .start = 0, .end = 1 }, "first", .{});
    const cp = p.checkpoint();
    try p.report(.{ .start = 1, .end = 2 }, "trial", .{});
    p.depth = 1;
    try p.recordFunctionBodyEofEvent(
        @fromBackingInt(@intCast(p.tree.nodes.len)),
        .empty,
        0,
        1,
    );
    try testing.expectEqual(@as(usize, 1), p.diagnostics.items.len);

    p.rewind(cp);
    try testing.expectEqual(@as(usize, 1), p.tree.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), p.diagnostics.items.len);
    try testing.expectEqual(std.meta.Tag(DiagnosticOrigin).function_body_eof, std.meta.activeTag(p.diagnostics.items[0]));

    p.trimPrivateOrigins(p.tree.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 0), p.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), p.tree.diagnostics.items.len);
}
