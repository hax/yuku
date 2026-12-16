const std = @import("std");
const Parser = @import("parser.zig").Parser;
const Error = @import("parser.zig").Error;
const RestPropertyName = @import("parser.zig").RestPropertyName;
const ast = @import("ast.zig");
const TokenTag = @import("token.zig").TokenTag;

const object = @import("syntax/object.zig");
const expressions = @import("syntax/expressions.zig");
const ts_statements = @import("syntax/ts/statements.zig");

pub const Bracketed = struct {
    elements: ast.IndexRange,
    start: u32,
    end: u32,
    trailing_comma: ?ast.Span,

    pub fn span(self: Bracketed) ast.Span {
        return .{ .start = self.start, .end = self.end };
    }
};

const Bracket = struct {
    open: TokenTag,
    close: TokenTag,
    separator_message: []const u8,
    separator_help: []const u8,
    unterminated_message: []const u8,
    unterminated_help: []const u8,
};

const BracketKind = enum {
    array,
    object,
    parenthesized,

    fn bracket(comptime kind: BracketKind) Bracket {
        return switch (kind) {
            .array => .{
                .open = .left_bracket,
                .close = .right_bracket,
                .separator_message = "Expected ',' or ']' in the array",
                .separator_help = "Separate the elements with ','",
                .unterminated_message = "Unterminated array literal",
                .unterminated_help = "Add ']' to close the array",
            },
            .object => .{
                .open = .left_brace,
                .close = .right_brace,
                .separator_message = "Expected ',' or '}' in the object",
                .separator_help = "Separate the properties with ','",
                .unterminated_message = "Unterminated object literal",
                .unterminated_help = "Add '}' to close the object",
            },
            .parenthesized => .{
                .open = .left_paren,
                .close = .right_paren,
                .separator_message = "Expected ',' or ')' in the parenthesized expression",
                .separator_help = "Separate the expressions with ','",
                .unterminated_message = "Unterminated parenthesized expression",
                .unterminated_help = "Add ')' to close the expression",
            },
        };
    }
};

/// https://tc39.es/ecma262/#sec-array-initializer
/// https://tc39.es/ecma262/#sec-object-initializer
/// https://tc39.es/ecma262/#prod-CoverParenthesizedExpressionAndArrowParameterList
pub fn parseBracketed(parser: *Parser, comptime kind: BracketKind) Error!?Bracketed {
    const bracket = comptime kind.bracket();
    const start = try parser.take(bracket.open) orelse return null;

    const elements = parser.list();
    defer elements.deinit();
    return readBracketed(parser, kind, start, elements, start + 1, null, .null);
}

/// 参数表不再成立时，cover 从已经读到的元素或分隔符继续。
pub fn resumeParenthesized(
    parser: *Parser,
    start: u32,
    elements: Parser.List,
    end: u32,
    trailing_comma: ?ast.Span,
    first: ast.NodeIndex,
) Error!?Bracketed {
    return readBracketed(parser, .parenthesized, start, elements, end, trailing_comma, first);
}

pub fn reportParenthesizedSeparatorAt(parser: *Parser, token: ast.Token) Error!void {
    return reportBracketSeparator(parser, BracketKind.parenthesized.bracket(), token);
}

fn reportBracketSeparator(parser: *Parser, bracket: Bracket, token: ast.Token) Error!void {
    try parser.report(token.span, try parser.fmt("{s}, but found {s}", .{
        bracket.separator_message, try parser.describeToken(token),
    }), .{ .help = bracket.separator_help, .parse_error = true });
}

pub fn readParameterLiteral(parser: *Parser) Error!?ast.NodeIndex {
    return switch (parser.current_token.tag) {
        .left_bracket => expressions.parseArrayExpression(parser),
        .left_brace => object.parseObjectExpression(parser),
        else => unreachable,
    };
}

fn readBracketed(
    parser: *Parser,
    comptime kind: BracketKind,
    start: u32,
    elements: Parser.List,
    prev_end: u32,
    trailing_comma: ?ast.Span,
    first: ast.NodeIndex,
) Error!?Bracketed {
    const bracket = comptime kind.bracket();
    var end = prev_end;
    var cover_comma = trailing_comma;
    var pending = first;
    var after_unexpected_assignment = false;
    // 本对象里 `{ ...a: b }` 的记录：对象的 span 到收尾括号才知道，先攒着
    var rest_records: ?std.ArrayListUnmanaged(RestPropertyName) = null;

    while ((kind == .parenthesized and pending != .null) or (!parser.at(bracket.close) and !parser.at(.eof))) {
        if (kind == .array and parser.at(.comma)) {
            try elements.append(.null);
            try parser.advance() orelse return null;
            continue;
        }

        const resumed = kind == .parenthesized and pending != .null;
        const is_spread = if (resumed) parser.tree.data(pending) == .spread_element else parser.at(.spread);
        var stopped_at_assignment = false;
        const element = if (resumed) pending else if (kind == .object and !is_spread)
            try object.parseProperty(parser, after_unexpected_assignment, &stopped_at_assignment) orelse return null
        else
            try expressions.parseSpreadOrAssignment(parser) orelse return null;
        if (kind == .parenthesized) pending = .null;
        if (kind == .object and is_spread and parser.at(.colon)) {
            // `{ ...a: b }` — rest 元素不能带属性名。tsc 的 `parseObjectLiteralExpression`
            // 在 `:` 上报解析错误（`,` 期望），`parseObjectBindingPattern` 在名字上报
            // checker 的 grammar 规则（TS2566）。同一个对象落在哪一边要到转换时才知道
            // （嵌套图案、括号 cover、赋值目标都先按表达式读），所以这里先报表达式位那条，
            // 记下位置；真按绑定图案转换时由 `restoreRestPropertyName` 收回。
            const colon_start = parser.current_token.span.start;
            try parser.advance() orelse return null;
            // `:` 右侧在绑定图案里是名字（`...a: b` 的名字是 `b`），在表达式位是普通
            // 赋值表达式：两边读到的节点形状不同，位置等转换时再定
            const value = try expressions.parseAssignment(parser) orelse return null;
            try parser.report(.{ .start = colon_start, .end = colon_start + 1 }, rest_property_message, .{
                .help = rest_property_help,
                .parse_error = true,
            });
            const record: RestPropertyName = .{
                .object = .{ .start = start, .end = 0 },
                .colon_start = colon_start,
                .value = value,
                .diagnostic = @intCast(parser.diagnostics.items.len - 1),
            };
            if (rest_records == null) rest_records = .empty;
            try rest_records.?.append(parser.allocator(), record);
        }
        try elements.append(element);
        end = parser.tree.span(element).end;

        after_unexpected_assignment = false;
        const separator = parser.current_token.span;
        if (kind == .object and stopped_at_assignment) {
            try parser.report(separator, "',' expected.", .{ .code = 1005, .parse_error = true });
            // 跳过使值位收住的运算符；下一次迭代仍用同一属性入口。
            try parser.advance() orelse return null;
            after_unexpected_assignment = true;
        } else if (try parser.eat(.comma) orelse return null) {
            if (kind == .parenthesized) cover_comma = if (is_spread or parser.at(.right_paren)) separator else null;
        } else if (!parser.at(bracket.close) and !(kind == .parenthesized and is_spread)) {
            try reportBracketSeparator(parser, bracket, parser.current_token);
            return null;
        }
    }

    if (!parser.at(bracket.close)) {
        try parser.report(.{ .start = start, .end = end }, bracket.unterminated_message, .{
            .help = bracket.unterminated_help,
            .label = .{ .span = .{ .start = start, .end = start + 1 }, .message = "opened here" },
            // 未闭合的括号在 tsc 里是 `']' expected` 一类 parse 错（1137/1005）
            .parse_error = true,
        });
        return null;
    }
    try parser.advance() orelse return null;

    const object_end = parser.prev_token_end;
    if (rest_records) |*list| {
        // 记录按收尾位置递增：同一层的对象先于外层收尾，试解析的残留由 rewind 回退
        const records = &parser.rest_property_names;
        std.debug.assert(records.items.len == 0 or
            records.items[records.items.len - 1].object.end <= object_end);
        for (list.items) |record| {
            var placed = record;
            placed.object = .{ .start = start, .end = object_end };
            try records.append(parser.allocator(), placed);
        }
    }

    return .{
        .elements = try elements.finish(),
        .start = start,
        .end = object_end,
        .trailing_comma = cover_comma,
    };
}

pub const ParameterSeparator = union(enum) {
    none,
    between,
    trailing: ast.Span,

    pub fn comma(span: ast.Span, is_trailing: bool) ParameterSeparator {
        return if (is_trailing) .{ .trailing = span } else .between;
    }
};

pub fn reportRestParameterSeparator(parser: *Parser, rest: ast.NodeIndex, separator: ParameterSeparator) Error!void {
    switch (separator) {
        .none => {},
        .between => try parser.report(
            parser.tree.span(rest),
            "A rest parameter must be last in a parameter list.",
            .{ .help = "Move the rest parameter to the end", .checker_grammar = true },
        ),
        .trailing => |span| if (!parser.ts_context.ambient) try parser.report(
            span,
            "A rest parameter or binding pattern may not have a trailing comma.",
            .{ .code = 1013, .help = "Remove the trailing comma", .checker_grammar = true },
        ),
    }
}

const rest_property_message = "A rest element cannot have a property name.";
const rest_property_help = "Remove the name after the rest element";

/// 对象按绑定图案转换时，把表达式位那条解析错误收回成 tsc 的 grammar 规则：
/// `{ ...a: b }` 在绑定图案里报在名字上（TS2566）。判据只有「这个对象是不是按绑定
/// 图案转换」，不看码也不看层。`:` 右侧的节点这时按绑定名递归转换 —— 名字本身可以是
/// 嵌套图案（`{ ...a: { ...b: c } }`），里面记的规则也要一起收回。
fn restoreRestPropertyName(parser: *Parser, literal_span: ast.Span, edits: ?*PatternEdits) Error!void {
    const records = parser.rest_property_names.items;
    // 记录按收尾位置递增：二分到本对象那一段，代价与文件里别的对象无关
    var lo: usize = 0;
    var hi: usize = records.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (records[mid].object.end < literal_span.end) lo = mid + 1 else hi = mid;
    }
    var i = lo;
    while (i < records.len and records[i].object.end == literal_span.end) : (i += 1) {
        if (records[i].object.start != literal_span.start) continue;
        try restPropertyToGrammar(parser, records[i], edits);
    }
}

fn restPropertyToGrammar(parser: *Parser, record: RestPropertyName, edits: ?*PatternEdits) Error!void {
    // 重解析会把记录与它那条诊断一起丢掉：下标在列表外、位置或内容对不上，说明这条
    // 记录是上一遍读出来的，不能再改判
    if (record.diagnostic >= parser.diagnostics.items.len) return;
    const before = parser.diagnostics.items[record.diagnostic];
    if (before.span.start != record.colon_start or !before.parse_error) return;
    if (!std.mem.eql(u8, before.message, rest_property_message)) return;
    // 名字位置不是合法绑定名（`0`、`b.c`）时这一步自己报解析错，下面改档的规则
    // 仍按 grammar 记，文件级让位会把它压掉 —— 与 tsc 的分类一致
    try expressionToPatternWithEdits(parser, record.value, .binding, edits);
    // 转换可能追加诊断、让切片搬家，改档前重新取下标
    const diagnostic = &parser.diagnostics.items[record.diagnostic];
    if (edits) |undo| try undo.diagnostics.append(parser.allocator(), .{ .index = record.diagnostic, .data = diagnostic.* });
    // 规则报在名字上：绑定元素的默认值（`...a: b = 1`）不属于名字
    diagnostic.span = switch (parser.tree.data(record.value)) {
        .assignment_pattern => |pattern| parser.tree.span(pattern.left),
        else => parser.tree.span(record.value),
    };
    diagnostic.parse_error = false;
    diagnostic.checker_grammar = true;
}

pub fn reportCoverInitializedNames(parser: *Parser) Error!void {
    for (parser.tree.nodes.items(.data), 0..) |data, i| {
        if (data != .object_property) continue;
        const prop = data.object_property;
        if (!prop.shorthand or !isCoverInitializedName(parser, prop.value)) continue;
        try parser.report(
            parser.tree.span(@fromBackingInt(@intCast(i))),
            "An '=' can only follow a property name when the containing object literal is" ++
                " part of a destructuring pattern.",
            .{
                .help = "Use ':' to give the property a value, or destructure into the object",
                // TS1312 由 checker 的 grammar 路径报，文件有解析错误时让位
                .checker_grammar = true,
            },
        );
    }
}

inline fn isCoverInitializedName(parser: *Parser, node: ast.NodeIndex) bool {
    const data = parser.tree.data(node);
    return data == .assignment_expression and data.assignment_expression.operator == .assign;
}

fn isFollowedByComma(parser: *Parser, node: ast.NodeIndex) bool {
    var peek = parser.beginPeek();
    defer peek.end();
    parser.lexer.rewindTo(parser.tree.span(node).end);
    return peek.next().tag == .comma;
}

pub const PatternContext = enum {
    binding,
    assignable,
};

/// 可选链写位的文案，对齐 tsc 的 2779；`for...in` / `for...of` 的 2780 / 2781
/// 是语句头的专用文案，由 `for_loop` 自己给出。
fn optionalChainWriteMessage(comptime context: PatternContext) []const u8 {
    return if (context == .binding)
        "Optional chaining is not allowed in binding patterns"
    else
        "The left-hand side of an assignment expression may not be an optional property access.";
}

/// `with` 的 body 里 tsc 的 binder 不跑，它负责的写位规则（TS2779 与赋值目标那条）
/// 在那里不报；绑定位置的报错是 parser 自己的规则，body 里照报（实测 inside/outside
/// 只差 `with` 自己的 1101，1005 一条不少）。所以闸门只跟着 `.assignable` 走。
inline fn skipsWriteReport(parser: *const Parser, comptime context: PatternContext) bool {
    return context == .assignable and ts_statements.skipsEarlyErrors(parser);
}

/// `for...in` 的解构头由 checker 报 TS2491：tsc 不再把转换出来的元素当赋值目标报
/// 可选链写位（显式 `=` 的写位在表达式那一遍已经报过）；其余模式转换规则照旧。
inline fn skipsOptionalChainWrite(parser: *const Parser, comptime context: PatternContext) bool {
    return context == .assignable and parser.ts_context.for_in_head;
}

/// 这个表达式此刻是不是当前赋值符的左操作数，而它又不是 `LeftHandSideExpression`。
/// 两者同时成立时 tsc 的 parser 根本不读那个赋值符，在赋值符上发 parse 级错误
/// （1005），不走 binder 那条「必须是变量或属性访问」。`prev_token_end` 是刚吃掉
/// 的 token 的结尾：图案元素（`[a + b] = x` 的 `a + b`）转换时逗号与收尾括号已经
/// 读过，达不到这里；`for (a + b of x)` 的当前 token 是 `of`，同样进不来。
///
/// ECMAScript 的 `AssignmentExpression` 只让 `LeftHandSideExpression` 站在赋值符左边。
/// 哪些节点种类算左值只由解析器的 `maxLeftPrecedence` 定义（`expressions.zig`），
/// 这里用它的导出，不另抄一份种类清单。
fn isNonLeftHandSideAssignmentLeft(parser: *const Parser, expr: ast.NodeIndex) bool {
    return parser.at(.assign) and
        parser.prev_token_end == parser.tree.span(expr).end and
        !expressions.isLeftHandSideExpression(parser.tree.data(expr));
}

/// 返回类型试读只能撤销绑定转换写过的节点；默认值里的子树不参与回滚。
pub const PatternEdits = struct {
    nodes: std.ArrayList(struct { index: ast.NodeIndex, data: ast.NodeData, span: ast.Span }) = .empty,
    diagnostics: std.ArrayList(struct { index: u32, data: ast.Diagnostic }) = .empty,

    pub fn save(self: *PatternEdits, parser: *Parser, index: ast.NodeIndex) Error!void {
        try self.nodes.append(parser.allocator(), .{ .index = index, .data = parser.tree.data(index), .span = parser.tree.span(index) });
    }

    pub fn undo(self: *PatternEdits, parser: *Parser) void {
        while (self.nodes.pop()) |node| {
            parser.tree.setData(node.index, node.data);
            parser.tree.setSpan(node.index, node.span);
        }
        while (self.diagnostics.pop()) |d| parser.diagnostics.items[d.index] = d.data;
    }

    pub fn deinit(self: *PatternEdits, parser: *Parser) void {
        self.nodes.deinit(parser.allocator());
        self.diagnostics.deinit(parser.allocator());
    }
};

fn setPatternData(parser: *Parser, node: ast.NodeIndex, data: ast.NodeData, edits: ?*PatternEdits) Error!void {
    if (edits) |undo| try undo.save(parser, node);
    parser.tree.setData(node, data);
}

pub fn expressionToPattern(parser: *Parser, expr: ast.NodeIndex, comptime context: PatternContext) Error!void {
    return expressionToPatternWithEdits(parser, expr, context, null);
}

pub fn expressionToPatternWithEdits(
    parser: *Parser,
    expr: ast.NodeIndex,
    comptime context: PatternContext,
    edits: ?*PatternEdits,
) Error!void {
    const data = parser.tree.data(expr);

    // including a paren the `.assignable` pass stripped from a legal `(a) = b`
    if (context == .binding and
        (data == .parenthesized_expression or parser.state.stripped_paren == expr))
    {
        return parser.report(
            parser.tree.span(expr),
            "Parentheses are not allowed in binding patterns",
            .{ .help = "Remove the parentheses", .parse_error = true },
        );
    }

    switch (data) {
        .identifier_reference => |id| if (context == .binding) {
            try setPatternData(parser, expr, .{ .binding_identifier = .{ .name = id.name } }, edits);
        },

        .assignment_expression => |assign| {
            if (assign.operator != .assign) return parser.report(
                parser.tree.span(expr),
                "Only '=' can assign a default value in a destructuring pattern",
                .{
                    .help = "Replace the operator with '='",
                    // 绑定图案由 tsc 的 parser 直接解析，这个写位是 parse 错（1181/1005）；
                    // 赋值目标位归 binder 的 2364，文件有解析错误时照报
                    .parse_error = context == .binding,
                },
            );
            // 赋值符的左侧写位在表达式那一遍就报过了（`parseAssignmentExpression` 对
            // 每个 `=` 的左值都跑一次转换）。这里再下潜一次会就同一个链发第二条
            // TS2779；绑定位置报的是另一条规则，仍要下潜。
            if (context == .binding) try expressionToPatternWithEdits(parser, assign.left, context, edits);
            try setPatternData(parser, expr, .{ .assignment_pattern = .{
                .left = assign.left,
                .right = assign.right,
            } }, edits);
        },

        .array_expression => |literal| {
            const span = parser.tree.span(expr);
            const pattern = try arrayToPatternWithEdits(parser, literal.elements, span, context, edits);
            try setPatternData(parser, expr, .{ .array_pattern = pattern }, edits);
        },

        .object_expression => |literal| {
            const span = parser.tree.span(expr);
            const pattern = try objectToPatternWithEdits(parser, literal.properties, span, context, edits);
            try setPatternData(parser, expr, .{ .object_pattern = pattern }, edits);
        },

        .spread_element => |spread| {
            try expressionToPatternWithEdits(parser, spread.argument, context, edits);
            if (parser.tree.data(spread.argument) == .assignment_pattern) try parser.report(
                parser.tree.span(expr),
                "A rest element cannot have an initializer.",
                .{
                    .help = "Remove the initializer",
                    // TS1186 只在绑定图案里走 checker 的 grammar 路径；赋值目标位的同一条
                    // 规则是 binder 的，文件有解析错误时照报
                    .checker_grammar = context == .binding,
                },
            );
            try setPatternData(parser, expr, .{
                .binding_rest_element = .{ .argument = spread.argument },
            }, edits);
        },

        // `with` 的 body 里 binder 不跑，TS2779 在那里不报（tsc 7.1.0-beta 实测：
        // 链写、括号、断言、复合赋值、解构目标各形态都只剩 1101）；绑定位置的同一条
        // 链照报，那里 tsc 报的是 parse 级的 1005
        .chain_expression => if (!skipsWriteReport(parser, context) and
            !skipsOptionalChainWrite(parser, context)) try parser.report(
            parser.tree.span(expr),
            optionalChainWriteMessage(context),
            .{
                .help = if (context == .binding)
                    "Use an identifier instead"
                else
                    "Use '.' instead of '?.'",
                .code = if (context == .assignable) ts_statements.codes.optional_chain_write else 0,
                // 绑定位置的链写 tsc 报 parse 级 1005；赋值目标位的 2779 归 binder，照报
                .parse_error = context == .binding,
            },
        ),

        .member_expression => if (context == .binding) try parser.report(
            parser.tree.span(expr),
            "Member expressions are not allowed in binding patterns",
            .{ .help = "Use an identifier instead", .parse_error = true },
        ),

        .ts_non_null_expression,
        .ts_as_expression,
        .ts_satisfies_expression,
        .ts_type_assertion,
        => if (context == .binding) {
            try parser.report(
                parser.tree.span(expr),
                "Non-null and type assertions are not allowed in binding patterns",
                .{ .help = "Remove the assertion", .parse_error = true },
            );
        } else if (!expressions.isSimpleAssignmentTarget(parser, expr)) {
            // 断言的写位同样归 binder，`with` 的 body 里 2779 与 2364 都不报
            if (skipsWriteReport(parser, context)) return;
            const chain = expressions.isOptionalChainOperand(parser, expr);
            if (chain and skipsOptionalChainWrite(parser, context)) return;
            try parser.report(
                parser.tree.span(expr),
                if (chain)
                    optionalChainWriteMessage(context)
                else
                    "The left-hand side of an assignment expression must be a variable or a" ++
                        " property access.",
                .{
                    .help = if (chain)
                        "Use '.' instead of '?.'"
                    else
                        "Only a variable or a property access can be asserted here",
                    .code = if (chain) ts_statements.codes.optional_chain_write else 0,
                },
            );
        },

        .parenthesized_expression => |paren| {
            std.debug.assert(context == .assignable);

            if (!expressions.isSimpleAssignmentTarget(parser, paren.expression)) {
                // 诊断覆盖整个写位目标，括号也算，tsc 的 2779 / 2364 都如此；
                // `with` 的 body 里两条都不报
                if (skipsWriteReport(parser, context)) return;
                const chain = expressions.isOptionalChainOperand(parser, paren.expression);
                if (!(chain and skipsOptionalChainWrite(parser, context))) return parser.report(
                    parser.tree.span(expr),
                    if (chain)
                        optionalChainWriteMessage(context)
                    else
                        "A parenthesized assignment target must be a variable or a property access",
                    .{
                        .help = if (chain) "Use '.' instead of '?.'" else "Remove the parentheses",
                        .code = if (chain) ts_statements.codes.optional_chain_write else 0,
                    },
                );
            }

            switch (parser.tree.data(paren.expression)) {
                .ts_as_expression,
                .ts_satisfies_expression,
                .ts_type_assertion,
                .ts_non_null_expression,
                => {},
                else => try expressionToPatternWithEdits(parser, paren.expression, context, edits),
            }

            // assignment targets drop outer parens regardless of `preserve_parens`
            parser.state.stripped_paren = expr;
            try setPatternData(parser, expr, parser.tree.data(paren.expression), edits);
            parser.tree.setSpan(expr, parser.tree.span(paren.expression));
        },

        .binding_identifier => {},

        // `.binding` re-descends what `.assignable` converted, as in `([a.b] = []) => {}`
        .assignment_pattern => |pattern| if (context == .binding) {
            try expressionToPatternWithEdits(parser, pattern.left, context, edits);
        },

        .array_pattern => |pattern| if (context == .binding) {
            for (parser.tree.extra(pattern.elements)) |element| {
                if (element == .null) continue;
                try expressionToPatternWithEdits(parser, element, context, edits);
            }
            if (pattern.rest != .null) try expressionToPatternWithEdits(parser, pattern.rest, context, edits);
        },

        .object_pattern => |pattern| if (context == .binding) {
            // 先按赋值目标位转换过一遍的对象已经是图案：绑定图案这一遍仍要把它记的
            // `{ ...a: b }` 收回成名字上那条规则
            try restoreRestPropertyName(parser, parser.tree.span(expr), edits);
            for (parser.tree.extra(pattern.properties)) |property| {
                const property_data = parser.tree.data(property);
                // a method or accessor keeps its object_property shape and is already diagnosed
                if (property_data != .binding_property) continue;
                try expressionToPatternWithEdits(parser, property_data.binding_property.value, context, edits);
            }
            if (pattern.rest != .null) try expressionToPatternWithEdits(parser, pattern.rest, context, edits);
        },

        .binding_rest_element => |rest| if (context == .binding) {
            try expressionToPatternWithEdits(parser, rest.argument, context, edits);
        },

        // 同一条赋值目标规则：`with` 的 body 里 binder 不跑，这里也不报；绑定位置那条
        // 归 parser，body 里照报。赋值符左边不是 `LeftHandSideExpression` 时 tsc 报的
        // 是 parse 级错误而不是 binder 那条，它连 `with` 的 body 里也照报。
        else => {
            const non_lhs_left = context == .assignable and
                isNonLeftHandSideAssignmentLeft(parser, expr);
            if (!non_lhs_left and skipsWriteReport(parser, context)) return;
            try parser.report(
                parser.tree.span(expr),
                if (context == .binding)
                    "Binding patterns can only contain identifiers and nested patterns"
                else
                    "The left-hand side of an assignment expression must be a variable or a" ++
                        " property access.",
                // 绑定图案里的非法元素在 tsc 是 parse 错（1181/1005）；赋值目标位的 2364
                // 归 binder，文件有解析错误时照报 —— 除非赋值符左边根本不是左值表达式，
                // 那一位在 tsc 的 parseDiagnostics 里，要进文件闸门
                .{ .parse_error = context == .binding or non_lhs_left },
            );
        },
    }
}

pub fn arrayToPattern(
    parser: *Parser,
    elements: ast.IndexRange,
    literal_span: ast.Span,
    comptime context: PatternContext,
) Error!ast.ArrayPattern {
    return arrayToPatternWithEdits(parser, elements, literal_span, context, null);
}

fn arrayToPatternWithEdits(
    parser: *Parser,
    elements: ast.IndexRange,
    literal_span: ast.Span,
    comptime context: PatternContext,
    edits: ?*PatternEdits,
) Error!ast.ArrayPattern {
    // rest 之后的元素仍要转换进图案：tsc 保留它们并继续做类型检查，截断会让
    // 那些位置的诊断无从发出。rest 只占一个字段，所以列表按源码顺序重建，rest
    // 本身不进列表（否则同一节点会从两个字段各访问一次）。于是不变量是：
    // elements 只含非 rest 元素且保持源码顺序，rest 在源里的位置看它的 span。
    var rest: ast.NodeIndex = .null;
    var rest_index: u32 = 0;
    var kept = parser.list();
    defer kept.deinit();

    var i: u32 = 0;
    while (i < elements.len) : (i += 1) {
        // 转换可能给 pattern 分配 extra，逐次重取而不是持有切片
        const element = parser.tree.extra(elements)[i];
        if (element == .null) {
            try kept.append(.null);
            continue;
        }
        if (parser.tree.data(element) != .spread_element) {
            try expressionToPatternWithEdits(parser, element, context, edits);
            try kept.append(element);
            continue;
        }
        if (rest != .null) {
            // 第二个 rest 没有 rest 位可用，转换后留在列表里以保住绑定名
            try expressionToPatternWithEdits(parser, element, context, edits);
            try kept.append(element);
            continue;
        }
        rest = element;
        rest_index = i;
        try restToPattern(parser, literal_span, element, i == elements.len - 1, context, edits);
    }

    if (rest == .null) return .{ .elements = elements, .rest = .null };
    // rest 在末尾时保持既有形状：元素列表就是 rest 之前那一段
    if (rest_index + 1 == elements.len) {
        return .{ .elements = .{ .start = elements.start, .len = rest_index }, .rest = rest };
    }
    return .{ .elements = try kept.finish(), .rest = rest };
}

fn restToPattern(
    parser: *Parser,
    literal_span: ast.Span,
    rest: ast.NodeIndex,
    is_last: bool,
    comptime context: PatternContext,
    edits: ?*PatternEdits,
) Error!void {
    if (!is_last) {
        try parser.report(
            parser.tree.span(rest),
            "A rest element must be last in a destructuring pattern.",
            .{
                .help = "Move the rest element to the end",
                // 绑定图案里的 TS2462 是 checker 的 grammar 规则；赋值目标位的同一条
                // 规则由 binder 报，文件有解析错误时照报
                .checker_grammar = context == .binding,
            },
        );
    } else if (isFollowedByComma(parser, rest)) {
        try parser.report(
            literal_span,
            "A rest element cannot have a trailing comma",
            // TS1013 两种语境都走 checker 的 grammar 路径
            .{ .help = "Remove the trailing comma", .checker_grammar = true },
        );
    }
    try expressionToPatternWithEdits(parser, rest, context, edits);
}

pub fn objectToPattern(
    parser: *Parser,
    properties: ast.IndexRange,
    literal_span: ast.Span,
    comptime context: PatternContext,
) Error!ast.ObjectPattern {
    return objectToPatternWithEdits(parser, properties, literal_span, context, null);
}

fn objectToPatternWithEdits(
    parser: *Parser,
    properties: ast.IndexRange,
    literal_span: ast.Span,
    comptime context: PatternContext,
    edits: ?*PatternEdits,
) Error!ast.ObjectPattern {
    // 绑定图案里的 `{ ...a: b }` 报在名字上，表达式位与赋值目标位报 `:` 上的解析错误：
    // 解析时先按后者报，走到这里才定得下来是不是图案
    if (context == .binding) try restoreRestPropertyName(parser, literal_span, edits);
    // 同 arrayToPattern：rest 之后的属性仍要转换进图案。rest 不进 properties
    // （那里只收 binding_property），列表按源码顺序重建，rest 的位置看 span。
    var rest: ast.NodeIndex = .null;
    var rest_index: u32 = 0;
    var kept = parser.list();
    defer kept.deinit();

    var i: u32 = 0;
    while (i < properties.len) : (i += 1) {
        const property = parser.tree.extra(properties)[i];
        const data = parser.tree.data(property);

        if (data == .spread_element) {
            // 第二个 rest 在 properties 里没有位置可放，与既有行为一致丢弃
            if (rest != .null) continue;

            try restToPattern(parser, literal_span, property, i == properties.len - 1, context, edits);

            // BindingRestProperty only allows a BindingIdentifier
            const argument = parser.tree.data(property).binding_rest_element.argument;
            switch (parser.tree.data(argument)) {
                .array_pattern, .object_pattern => try parser.report(
                    parser.tree.span(argument),
                    "An object rest element cannot contain a binding pattern",
                    // 绑定图案里 tsc 报 parse 级的 1003；赋值目标位的写法 tsc 不报
                    .{
                        .help = "Collect the rest into an identifier, then destructure it",
                        .parse_error = context == .binding,
                    },
                ),
                else => {},
            }

            rest = property;
            rest_index = i;
            continue;
        }

        if (data != .object_property) {
            try parser.report(
                parser.tree.span(property),
                "Invalid property in a destructuring pattern",
                .{},
            );
            continue;
        }

        const prop = data.object_property;
        if (prop.method or prop.kind != .init) {
            try parser.report(
                parser.tree.span(property),
                if (prop.method)
                    "Methods are not allowed in destructuring patterns"
                else
                    "Getters and setters are not allowed in destructuring patterns",
                // 绑定图案里 tsc 报 parse 级的 1005/1128；赋值目标位的 1136 照报
                .{ .help = "Use a property instead", .parse_error = context == .binding },
            );
            continue;
        }

        if (prop.shorthand and isCoverInitializedName(parser, prop.value)) {
            std.debug.assert(parser.state.cover_init_names > 0);
            parser.state.cover_init_names -= 1;
        }
        const value = parser.tree.data(prop.value);
        // 缺失的属性值已报解析错，不再按非法写位报一次。
        if (value != .sequence_expression or value.sequence_expression.expressions.len != 0 or
            parser.tree.span(prop.value).start != parser.tree.span(prop.value).end)
        {
            try expressionToPatternWithEdits(parser, prop.value, context, edits);
        }

        try setPatternData(parser, property, .{ .binding_property = .{
            .key = prop.key,
            .value = prop.value,
            .shorthand = prop.shorthand,
            .computed = prop.computed,
        } }, edits);
        try kept.append(property);
    }

    if (rest == .null) return .{ .properties = properties, .rest = .null };
    // rest 在末尾时保持既有形状：属性列表就是 rest 之前那一段
    if (rest_index + 1 == properties.len) {
        return .{ .properties = .{ .start = properties.start, .len = rest_index }, .rest = rest };
    }
    return .{ .properties = try kept.finish(), .rest = rest };
}

/// 找到唯一的某类节点，多于一个视为测试写错。
fn onlyNode(tree: *const ast.Tree, comptime tag: ast.NodeTag) !ast.NodeIndex {
    var found: ?ast.NodeIndex = null;
    var index: u32 = 0;
    while (index < tree.nodes.len) : (index += 1) {
        const node: ast.NodeIndex = @fromBackingInt(index);
        if (std.meta.activeTag(tree.data(node)) != tag) continue;
        if (found != null) return error.MoreThanOneNode;
        found = node;
    }
    return found orelse error.NodeNotFound;
}

fn expectBinding(tree: *const ast.Tree, node: ast.NodeIndex, name: []const u8) !void {
    switch (tree.data(node)) {
        .binding_identifier => |id| try std.testing.expectEqualStrings(name, tree.string(id.name)),
        else => return error.NotABindingIdentifier,
    }
}

// #33：rest 不在末尾时，它之后的元素仍要进图案 —— tsc 保留它们并继续做
// 类型检查（`TS2493` / `TS2339` 需要那些位置的绑定），截断会让诊断发不出来。
test "a rest element before other elements keeps them in the array pattern" {
    const testing = std.testing;
    const source = "let [a, ...c, b] = [1, 2];\nexport {};\n";
    var tree = try @import("parser.zig").parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();

    const node = try onlyNode(&tree, .array_pattern);
    const pattern = tree.data(node).array_pattern;

    // 元素列表是 `a`, `b`；rest 只出现在 rest 字段，同一节点不从两处各走一次
    try testing.expectEqual(@as(u32, 2), pattern.elements.len);
    try expectBinding(&tree, tree.extra(pattern.elements)[0], "a");
    try expectBinding(&tree, tree.extra(pattern.elements)[1], "b");
    try testing.expect(pattern.rest != .null);
    const rest = tree.data(pattern.rest).binding_rest_element;
    try expectBinding(&tree, rest.argument, "c");

    // TS2462 的文案与锚点（`...`）不变
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const diagnostic = tree.diagnostics.items[0];
    try testing.expectEqualStrings(
        "A rest element must be last in a destructuring pattern.",
        diagnostic.message,
    );
    try testing.expectEqual(@as(u32, 8), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 12), diagnostic.span.end);
}

test "a rest property before other properties keeps them in the object pattern" {
    const testing = std.testing;
    const source = "let { p, ...rest, q } = { p: 1 };\nexport {};\n";
    var tree = try @import("parser.zig").parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();

    const node = try onlyNode(&tree, .object_pattern);
    const pattern = tree.data(node).object_pattern;

    // 属性列表是 `p`, `q`；rest 只出现在 rest 字段
    try testing.expectEqual(@as(u32, 2), pattern.properties.len);
    for ([_][]const u8{ "p", "q" }, 0..) |name, i| {
        switch (tree.data(tree.extra(pattern.properties)[i])) {
            .binding_property => |property| {
                try expectBinding(&tree, property.value, name);
                switch (tree.data(property.key)) {
                    .identifier_name => |key| try testing.expectEqualStrings(name, tree.string(key.name)),
                    else => return error.NotAName,
                }
            },
            else => return error.NotABindingProperty,
        }
    }
    try testing.expect(pattern.rest != .null);
    const rest = tree.data(pattern.rest).binding_rest_element;
    try expectBinding(&tree, rest.argument, "rest");

    // TS2462 的文案与锚点（`...`）不变
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const diagnostic = tree.diagnostics.items[0];
    try testing.expectEqualStrings(
        "A rest element must be last in a destructuring pattern.",
        diagnostic.message,
    );
    try testing.expectEqual(@as(u32, 9), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 16), diagnostic.span.end);
}
