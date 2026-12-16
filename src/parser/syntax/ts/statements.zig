const std = @import("std");
const spec = @import("spec");
const util = @import("util");
const ast = @import("../../ast.zig");
const Parser = @import("../../parser.zig").Parser;
const Error = @import("../../parser.zig").Error;
const Token = @import("../../token.zig").Token;
const TokenTag = @import("../../token.zig").TokenTag;

const literals = @import("../literals.zig");
const functions = @import("../functions.zig");
const expressions = @import("../expressions.zig");
const variables = @import("../variables.zig");
const class = @import("../class.zig");
const types = @import("types.zig");
const ts_expressions = @import("expressions.zig");
const modules = @import("../modules.zig");

pub const Modifiers = struct {
    declare: bool = false,
    abstract: bool = false,
    is_const: bool = false,
};

/// 声明头修饰符顺序的统一状态：`export` 在 `declare` 前，`declare` 在 `abstract` 前。
/// tsc 的 `checkGrammarModifiers` 遇到第一条修饰符错误就返回，后面的修饰符不再看。
/// `ambient_block` 是已 ambient 的模块 block：那里的 `declare` 先报 TS1038 并让后面的
/// 顺序错让位，而 `declare` 写在 `abstract` 后面时顺序错排在 TS1038 之前。
pub const ModifierOrder = struct {
    seen_declare: bool = false,
    seen_abstract: bool = false,
    stopped: bool = false,
    violation: ?Violation = null,

    pub const Violation = struct {
        span: ast.Span,
        modifier: []const u8,
        preceding: []const u8,
    };

    pub fn see(self: *ModifierOrder, tag: TokenTag, span: ast.Span, ambient_block: bool) void {
        if (self.stopped) return;
        switch (tag) {
            .declare => {
                if (self.seen_abstract) {
                    self.violation = .{
                        .span = span,
                        .modifier = "declare",
                        .preceding = "abstract",
                    };
                    self.stopped = true;
                } else if (ambient_block) {
                    self.stopped = true;
                }
                self.seen_declare = true;
            },
            .abstract => self.seen_abstract = true,
            .@"export" => {
                const preceding: ?[]const u8 = if (self.seen_declare)
                    "declare"
                else if (self.seen_abstract)
                    "abstract"
                else
                    null;
                if (preceding) |name| {
                    self.violation = .{
                        .span = span,
                        .modifier = "export",
                        .preceding = name,
                    };
                    self.stopped = true;
                }
            },
            else => {},
        }
    }

    /// 装饰器之后剩下的修饰符仍属于同一条声明：已经报过的错不再重报，已见修饰符保留。
    pub fn continued(self: ModifierOrder) ModifierOrder {
        return .{
            .seen_declare = self.seen_declare,
            .seen_abstract = self.seen_abstract,
            .stopped = self.stopped,
        };
    }
};

/// Where a declaration sits, for the placement rules tsc applies to module and
/// global declarations.
pub const Placement = enum {
    /// The top level of a file.
    file,
    /// The body of a `namespace`, `module`, or `global` declaration.
    module_block,
    /// Any statement position inside a function or a block.
    nested,
};

pub inline fn placementOf(body: Parser.BodyKind) Placement {
    return switch (body) {
        .program => .file,
        .module_block => .module_block,
        .function, .other, .single => .nested,
    };
}

/// The language of the file. A JS `declare` parses its declaration as TypeScript,
/// so `Tree.isTs` is true inside it and only the option tells them apart.
pub inline fn fileIsTs(parser: *const Parser) bool {
    return switch (parser.options.lang) {
        .ts, .tsx, .dts => true,
        .js, .jsx => false,
    };
}

/// tsc 的 binder 不进入 `with` 语句的 body，因此它负责的模块、修饰符与 export
/// 位置规则在那里不报；TS1316 与 TS1344 是 parser 的规则，仍然照报。
pub inline fn skipsEarlyErrors(parser: *const Parser) bool {
    return parser.ts_context.with_body;
}

pub fn isStartOfTsDeclaration(parser: *Parser) bool {
    if (!parser.tree.isTs()) return false;
    return isStartOfDeclarationHead(parser);
}

/// tsc parses a `declare`-modified declaration in every language and reports the
/// modifier afterwards (TS8009), so a JS file enters this path for those shapes.
/// A declaration that only TypeScript has enters it too and reports TS8006 /
/// TS8008; an ambient module declaration is legal there and reports nothing.
pub fn isStartOfDeclaration(parser: *Parser) bool {
    if (parser.tree.isTs()) return isStartOfDeclarationHead(parser);
    // tsc 在 JS 里照样解析这些声明，只把「只有 TypeScript 才有」报成 TS8006 / TS8008；
    // 这里按同一形态放行，好让诊断落在码上而不是解析错误上。
    if (!parser.at(.declare)) {
        return switch (parser.current_token.tag) {
            .type, .interface, .@"enum", .namespace, .module => isStartOfDeclarationHead(parser),
            // tsc 在 `.js` 里照样解析注解与 `const enum`，只把「只有 TypeScript 才有」
            // 报成 TS8010 / TS8006，所以这些头要按 TS 声明读
            .@"var", .let => isJsAnnotatedVariableHead(parser),
            .@"const" => isConstEnumHead(parser.peekAhead()) or isJsAnnotatedVariableHead(parser),
            .import => isImportEqualsHead(parser),
            else => false,
        };
    }
    return switch (parser.peekAhead().tag) {
        .@"var",
        .let,
        .@"const",
        .function,
        .async,
        .class,
        .abstract,
        .type,
        .interface,
        .@"enum",
        .namespace,
        .module,
        .import,
        .@"export",
        => isStartOfDeclarationHead(parser),
        else => false,
    };
}

/// `.js` 里的变量声明带类型注解时按 TS 声明读：注解本身报 TS8010（由变量解析器
/// 报在类型上）。名字按绑定标识符认——`type`、`of`、`let`、`await` 这些上下文关键字
/// 也是合法的变量名，只认 `.identifier` 会把它们漏成解析错误。解构模式与确定赋值
/// 断言不在这个头里判，它们没有注解时仍是原来的解析错误。
pub fn isJsAnnotatedVariableHead(parser: *Parser) bool {
    var peek = parser.beginPeek();
    defer peek.end();
    const name = peek.next();
    // 无条件保留字（`enum`、`class` …）不是名字：tsc 那边那是别的声明
    if (!name.tag.isIdentifierLike() or name.tag.isUnconditionallyReserved()) return false;
    return peek.next().tag == .colon;
}

/// `.js` 里 tsc 照样解析 `import x = ...` 并报 TS8002，所以这里也认这个头。
/// `import type x = require("m")` 的 `type` 是修饰符；`import type = y` 里它是别名。
pub fn isImportEqualsHead(parser: *Parser) bool {
    std.debug.assert(parser.at(.import));
    var peek = parser.beginPeek();
    defer peek.end();
    return isAliasHeadAfterImport(&peek);
}

/// `import` 之后是不是 import 别名的头：`name =` 或 `type name =`。别名的 `=`
/// 不是 ASI 的分号点，所以换行不影响判定（实测 7.1.0-beta）。
fn isAliasHeadAfterImport(peek: *Parser.Peek) bool {
    // 名字和 `declare import` 一样只收标识符：`import function = y` 在 tsc 那边不是
    // import 别名，而是别的东西起头
    const name = peek.next();
    if (!name.tag.isIdentifierLike() or name.tag.isUnconditionallyReserved()) return false;
    const next = peek.next();
    if (next.tag == .assign) return true;
    if (name.tag != .type or !next.tag.isIdentifierLike() or
        next.tag.isUnconditionallyReserved()) return false;
    return peek.next().tag == .assign;
}

fn isStartOfDeclarationHead(parser: *Parser) bool {
    var peek = parser.beginPeek();
    defer peek.end();
    return declarationHead(parser.current_token, &peek, .ts_declaration);
}

const DeclarationHeadContext = enum { ts_declaration, after_export };

fn declarationHead(head: Token, peek: *Parser.Peek, context: DeclarationHeadContext) bool {
    const after_export = context == .after_export;
    var token = head;
    var has_declare = false;
    var has_abstract = false;
    var has_export = false;

    // tsc 按出现顺序收集修饰符，写错顺序（`abstract export class`）照样解析成声明、
    // 再报 TS1029，所以这里也按顺序扫过而不是要求固定次序。同一种修饰符重复出现
    // 不是声明头；`export` 写在最前面则属于 export 语句那条路径。
    while (true) {
        switch (token.tag) {
            .declare => {
                if (has_declare) return false;
                has_declare = true;
            },
            .abstract => {
                if (has_abstract) return false;
                has_abstract = true;
            },
            .@"export" => {
                if (has_export or (!has_declare and !has_abstract)) return false;
                has_export = true;
            },
            // `declare export default class`：`default` 只跟在错位的 `export` 后面。
            // 它后面是表达式，扫描到这里就停：`declare export default declare;` 里第二个
            // `declare` 是默认导出的名字，不是重复的修饰符。
            .default => return has_export,
            else => break,
        }
        // `declare` / `abstract` 必须和它修饰的东西同一行；`export` 后面换行则是
        // 正常的 export 写法（`declare export\nclass A {}`）
        const modifier = token.tag;
        token = peek.next();
        if (modifier != .@"export" and token.hasLineTerminatorBefore()) return false;
    }
    // `abstract` 只出现在 class 上
    if (has_abstract and token.tag != .class) return false;
    switch (token.tag) {
        .@"const" => return has_declare or after_export or isConstEnumHead(peek.next()),
        .@"enum" => return true,
        .type => {
            const next = peek.next();
            return (after_export and !has_declare and (next.tag == .star or next.tag == .left_brace)) or
                isDeclarationName(next);
        },
        .interface, .namespace => return isDeclarationName(peek.next()),
        .module => {
            const name = peek.next();
            return isDeclarationName(name) or
                (name.tag == .string_literal and !name.hasLineTerminatorBefore());
        },
        .global => return peek.next().tag == .left_brace,
        .class => return has_declare or has_abstract or after_export,
        .function, .@"var", .let => return has_declare or after_export,
        .async => {
            if (!has_declare and !after_export) return false;
            return followsAsyncFunction(peek.next()) and
                (!has_declare or isDeclarationName(peek.next()));
        },
        .import => return if (has_declare)
            isAliasHeadAfterImport(peek)
        else
            after_export,
        // 装饰器只给 `export` 后面的声明头：`declare export @dec class` 是声明，
        // `declare @dec class` 不是（tsc 把那里的 `declare` 读成表达式）
        .at => return has_export or after_export,
        else => return false,
    }
}

fn followsAsyncFunction(next: Token) bool {
    return next.tag == .function and !next.hasLineTerminatorBefore();
}

pub fn isConstEnumHead(after_const: Token) bool {
    return after_const.tag == .@"enum";
}

/// `interface` 后面跟一个当不了名字的保留字：tsc 照样把它解析成 interface 声明，
/// 只在名字上报 TS2427（由类型检查给出），所以声明要进树、后面的文件也要照常解析。
/// `in` / `instanceof` 是运算符，tsc 不按声明恢复（实测 7.1.0-beta），这里同样不认。
pub fn isInterfaceWithReservedName(parser: *Parser) bool {
    if (!parser.tree.isTs()) return false;
    if (parser.current_token.tag != .interface) return false;

    var peek = parser.beginPeek();
    defer peek.end();

    const name = peek.next();
    return name.tag.isUnconditionallyReserved() and
        !name.tag.isBinaryOperator() and
        !name.hasLineTerminatorBefore();
}

fn isDeclarationName(token: Token) bool {
    return token.tag.isIdentifierLike() and
        !token.tag.isUnconditionallyReserved() and
        !token.hasLineTerminatorBefore();
}

/// `default` 之后 tsc 还当声明读的只有这几种头：class、function、async function 与
/// interface。其余标记（`const`、`var`、`enum`、`let`、`type`、`namespace`、表达式）
/// 都走默认导出的表达式那条路。
fn isDefaultDeclarationHead(parser: *Parser) bool {
    return defaultDeclarationHead(parser.current_token, parser.peekAhead());
}

fn defaultDeclarationHead(head: Token, next: Token) bool {
    return switch (head.tag) {
        // 装饰器后面跟的是 class：tsc 也把它读成声明
        .at, .class, .function, .interface => true,
        .async => followsAsyncFunction(next),
        else => false,
    };
}

/// `export default <表达式>`：装饰器贴在它上面时报位置错误（TS1258 / TS1319），不是
/// TS1206；语句从装饰器起，位置规则的锚点在那里。`default` 后面是声明头时归
/// `modules.parseExportDeclaration` 那条路。
pub fn exportDefaultExpression(parser: *Parser) bool {
    std.debug.assert(parser.at(.@"export"));
    var peek = parser.beginPeek();
    defer peek.end();
    if (peek.next().tag != .default) return false;
    const head = peek.next();
    return !defaultDeclarationHead(head, peek.next());
}

/// `default` 后面能起表达式的保留字：字面量、`this`、`super`、`new`、`import` 与一元
/// 算子。其余保留字（`const`、`enum`、`in` …）tsc 那边也起不了表达式，停在标记上报
/// TS1109；能起表达式的那些照常解析，`null` 之类的结果由 TS2714 判。
fn startsExpression(parser: *Parser) bool {
    return switch (parser.current_token.tag) {
        .null_literal, .true, .false, .this, .super, .new => true,
        // 只有动态 `import()` 与 `import.meta` 是表达式：单独一个 `import` 起不了
        .import => switch (parser.peekAhead().tag) {
            .left_paren, .dot => true,
            else => false,
        },
        else => parser.current_token.tag.isUnaryOperator(),
    };
}

/// `default` 后面第一个标记起不了表达式（不可当标识符读的保留字，且不在能起表达式的那几条
/// 里）：tsc 的表达式入口返回缺表达式，报 TS1109 并停在那个标记上，语句到 `default` 末尾
/// 为止。普通入口与装饰器 / `declare` 入口共用这一条分类 —— 失败之前先认同一个事实，
/// 两条路才不会在同一个输入上给出两种结果。
///
/// 能起语句或声明的标记留给下一条语句；其余由缺表达式这条语句吃掉，避免重复报错。
pub fn parseMissingDefaultExport(
    parser: *Parser,
    start: u32,
    default_end: u32,
) Error!?ast.NodeIndex {
    const token = parser.current_token;
    if (!token.tag.isUnconditionallyReserved() or startsExpression(parser)) return null;
    try parser.report(token.span, expression_expected, .{
        .code = codes.expression_expected,
        .parse_error = true,
        .help = "Write a declaration or an expression after 'default'",
    });
    switch (missingDefaultTail(parser)) {
        .statement => {},
        .consume => try parser.advance() orelse return null,
        .declaration => |separator| {
            try parser.advance() orelse return null;
            try parser.report(separator.span, try parser.fmt("Expected ';' after the statement, but found {s}", .{
                try parser.describeToken(separator),
            }), .{ .help = "Add ';' or a line break before it", .parse_error = true });
        },
    }
    // 语句本身仍然进树：tsc 留下来的是缺表达式的 export assignment，模块 block 的
    // TS1319 要在它上面报，容器剩下的 `}` 归容器
    return @as(?ast.NodeIndex, try modules.finishDefaultExport(
        parser,
        start,
        default_end,
        true,
        null,
    ));
}

const MissingDefaultTail = union(enum) {
    consume,
    statement,
    declaration: Token,
};

/// 起不了下一条语句的标记由缺表达式的导出吃掉，避免在同一位置再报一次。
fn missingDefaultTail(parser: *Parser) MissingDefaultTail {
    const starts = switch (parser.current_token.tag) {
        .@"const", .@"var" => blk: {
            var peek = parser.beginPeek();
            defer peek.end();
            const next = peek.next();
            // 跨行的名字也可能是下一条声明的头。如果当绑定读会撞上缺分隔符，
            // 留下整条声明，让列表读它，而不是把它交给通用跳过恢复。
            if (parser.tree.isTs() and next.hasLineTerminatorBefore() and !next.isEscaped() and
                variables.canStartBindingIdentifier(next.tag))
            {
                const after_head = parser.beginPeek();
                if (declarationHead(next, &peek, .ts_declaration)) {
                    after_head.end();
                    const separator = peek.next();
                    if (!separator.hasLineTerminatorBefore()) return .{ .declaration = separator };
                }
            }
            break :blk variables.canEndEmptyVariableDeclaration(parser, next) or
                variables.startsVariableDeclarator(parser, next.tag) or
                (parser.at(.@"const") and isConstEnumHead(next));
        },
        .@"if", .@"for", .@"while", .do, .@"switch", .@"try", .with, .debugger => true,
        .import => switch (parser.peekAhead().tag) {
            .string_literal, .star, .left_brace => true,
            else => |tag| tag.isIdentifierLike(),
        },
        .@"export" => blk: {
            var peek = parser.beginPeek();
            defer peek.end();
            const head = peek.next();
            break :blk switch (head.tag) {
                .default, .star, .left_brace => true,
                else => declarationHead(head, &peek, .after_export),
            };
        },
        else => false,
    };
    return if (starts) .statement else .consume;
}

/// 空变量表紧跟缺表达式的导出时，关键字上已经有这次恢复的诊断。单语句容器
/// （例如 if）也可能在同一位置收尾；只回看共享这个边界的节点。
pub fn followsMissingDefaultExport(parser: *const Parser, boundary: u32) bool {
    return hasMissingDefaultExportAt(parser, parser.tree.nodes.len, boundary);
}

fn hasMissingDefaultExportAt(parser: *const Parser, limit: usize, boundary: u32) bool {
    const spans = parser.tree.nodes.items(.span);
    var i = limit;
    while (i != 0 and spans[i - 1].end == boundary) {
        i -= 1;
        const node: ast.NodeIndex = @fromBackingInt(@as(u32, @intCast(i)));
        if (defaultExpressionMissing(parser, node)) {
            const declaration = parser.tree.data(node).export_default_declaration.declaration;
            return parser.tree.span(declaration).end == boundary;
        }
    }
    return false;
}

fn isClauseKeyword(tag: TokenTag) bool {
    return switch (tag) {
        .@"else", .@"catch", .finally, .case, .default => true,
        else => false,
    };
}

fn recoverStrayClausesAfterSplit(parser: *Parser, node: ast.NodeIndex, body: Parser.BodyKind, head: ast.Span) Error!void {
    // 单语句位置和 switch 子句列表共用 .single，尾部标记仍可能属于外层容器。
    if (body == .single or !isClauseKeyword(parser.current_token.tag)) return;
    const limit = @backingInt(node);
    if (limit == 0) return;
    const previous = parser.tree.nodes.items(.span)[limit - 1];
    if (!hasMissingDefaultExportAt(parser, limit, previous.end)) return;

    // 恢复丢掉的语句可能不留节点；节点相邻不代表标记相邻。
    var lexer = parser.lexer;
    lexer.cursor = previous.end;
    lexer.collect_comments = false;
    lexer.blocks = .{};
    const next = lexer.nextToken() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return,
    };
    if (next.span.start != head.start) return;

    // 尾部没有所属子句；冒号也不能起语句。只越过这些标记，后继语句留给列表。
    while (true) {
        if (isClauseKeyword(parser.current_token.tag)) {
            try parser.report(parser.current_token.span, "Declaration or statement expected.", .{ .parse_error = true });
        } else if (parser.at(.colon)) {
            try parser.reportExpected("Expected an expression", .{});
        } else return;
        try parser.advanceWithoutEscapeCheck() orelse {
            try parser.recover(if (body == .program) null else .right_brace);
            return;
        };
    }
}

/// `declare export default <expression>`：tsc 把它读成带修饰符的 export assignment，
/// 不读成声明。保留字连表达式都起不了（TS1109），停在语句边界；其余按表达式解析。
/// `declare` 的 TS1120 只在文件顶层报——block 里的 TS1258 与模块 block 里的 TS1319
/// 不让位给它（实测 7.1.0-beta）。
fn parseDefaultExportAssignment(
    parser: *Parser,
    placement: Placement,
    start: u32,
    declare_span: ast.Span,
    modifiers: Modifiers,
) Error!?ast.NodeIndex {
    // `default` 的末尾：表达式读不成时 tsc 的语句就停在这里（见 finishDefaultExport）
    const default_end = parser.prev_token_end;
    if (try parseMissingDefaultExport(parser, start, default_end)) |statement| return statement;
    const saved_ambient = parser.ts_context.ambient;
    defer parser.ts_context.ambient = saved_ambient;
    const declares = modifiers.declare and fileIsTs(parser);
    // 这条按 ambient 报：`export default` 的表达式在 ambient 语境里只能是名字
    if (declares) parser.ts_context.ambient = true;
    // 表达式读不成（`new;`、`typeof;`、单独一个 `import`）时 tsc 那条 export assignment
    // 只有残缺表达式，TS1120 与 TS2714 都不报，留下的只有表达式自己那条错误
    const before = parser.diagnostics.items.len;
    const expression = try expressions.parseAssignment(parser);
    if (expression) |parsed| {
        // 语句没读完（`declare export default null const tail=1;`）时不报 TS1120 / TS2714：
        // tsc 那时只有缺分号那条，残缺语句上的修饰符与 ambient 规则都不成立。语句本身仍进树，
        // 后面的标记留给下一条语句（`declare export default declare class C {}` 的 class）。
        // TS1120 与 TS2714 是 tsc 的 checker grammar 规则：整份文件有没有解析错误是文件收尾
        // 那一道闸门（`dropCheckerGrammarDiagnostics`）的事实，这里不另判。表达式自己那条
        // parse 错（`super;` 起不了表达式）由同一道闸门让这两条让位；语法层之上的诊断
        // （`import.foo` 的 TS17012 由 checker 报）不算解析错误，两条照报。
        if (declares and placement == .file and !skipsEarlyErrors(parser)) {
            // tsc 把这两条排在表达式自己的诊断之前（`import.foo` 的 TS17012 在最后）：
            // 表达式已经读完，插回它那一段的起点
            try parser.reportBefore(
                before,
                declare_span,
                export_assignment_modifiers,
                .{ .code = codes.export_assignment_modifiers, .checker_grammar = true },
            );
            // TS2714：`declare` 让这条语句自己成为 ambient，而 afterStatement 读的是语境
            // 进入之前的值；语境本来就 ambient（`.d.ts` 顶层）时那边已经报过，这里不重复
            if (!saved_ambient) try reportAmbientExportAssignment(
                parser,
                parsed,
                .{ .before = before + 1 },
            );
        }
    }
    return @as(?ast.NodeIndex, try modules.finishDefaultExport(
        parser,
        start,
        default_end,
        true,
        expression,
    ));
}

/// `export default declare ...`：`declare` 不在 tsc 的声明头里（class / function /
/// interface / abstract class / 装饰器才是），所以这条是默认导出的表达式。装饰器写在
/// `export` 前面时同一条判定照用，调用点因此只是把这类语句交给同一条表达式入口。
pub fn isDeclaredDefaultExport(parser: *Parser) bool {
    var peek = parser.beginPeek();
    defer peek.end();
    if (peek.next().tag != .default) return false;
    return peek.next().tag == .declare;
}

/// 读 `export default declare ...` 的表达式部分。`declare` 不是修饰符，TS1120 与
/// TS2714 都不成立，与 `declare export default <表达式>` 共用同一条路径。
pub fn parseDeclaredDefaultExport(
    parser: *Parser,
    body: Parser.BodyKind,
    start: u32,
) Error!?ast.NodeIndex {
    _ = try parser.take(.@"export") orelse return null;
    _ = try parser.take(.default) orelse return null;
    // 装饰器不是声明头，`declare` 也不是修饰符：TS1120 与 TS2714 都不成立
    return parseDefaultExportAssignment(
        parser,
        placementOf(body),
        start,
        parser.current_token.span,
        .{},
    );
}

/// 装饰器只能贴在 class 声明上。TS 里 tsc 从 checker 报这条，锚第一个装饰器的 `@`；
/// `.js` 里是 parser 的规则，锚整个装饰器——两处的位置与层都照 tsc 分。
pub fn reportDecoratorsHere(parser: *Parser, decorator: ast.Span) Error!void {
    // tsc 的 binder 不进入 `with` 的 body，TS 里那条（checker 报的）在那里不报；
    // `.js` 里的 TS1206 是 parser 的规则，body 里照报
    if (fileIsTs(parser) and skipsEarlyErrors(parser)) return;
    if (!fileIsTs(parser)) {
        return parser.report(decorator, decorators_here, .{ .code = codes.decorators_here });
    }
    // TS 里 tsc 从 checker 报这条，锚第一个装饰器的 `@`；调用方给的是语句的第一个标记
    try parser.report(
        .{ .start = decorator.start, .end = decorator.start + 1 },
        decorators_here,
        .{ .code = codes.decorators_here, .layer = .semantic, .checker_grammar = true },
    );
}

/// `export`（可带 `default`）后面的头是不是 class 声明：装饰器贴在 class 上才合法。
pub fn exportHeadIsClass(parser: *Parser) bool {
    std.debug.assert(parser.at(.@"export"));
    var peek = parser.beginPeek();
    defer peek.end();
    var token = peek.next();
    const is_default = token.tag == .default;
    if (is_default) token = peek.next();
    return switch (token.tag) {
        // `export @dec class`、`export abstract class` 是 class 声明头；其余（`var`、
        // 函数、表达式）装饰器都不合法
        .at, .class, .abstract => true,
        // `export declare class` 是声明；`export default declare` 不是——`declare` 在那里
        // 是默认导出的表达式
        .declare => !is_default,
        else => false,
    };
}

/// `statement_start` 是整条语句从哪个字节起：`export` / `declare` 包在外面的写法
/// 里声明节点自己不包含它们，而 tsc 报 TS8002 时锚整条语句。`head` 是语句的第一个
/// 标记；位置错误现在只在 `afterStatement` 那一处发射，这里只校验两个起点一致。
pub fn parseTsDeclaration(
    parser: *Parser,
    placement: Placement,
    statement_start: u32,
    head: ast.Span,
) Error!?ast.NodeIndex {
    std.debug.assert(head.start == statement_start);
    const start = parser.current_token.span.start;
    // 这条语句自己的诊断从哪里开始：import 别名要把 TS1392 按位置插回修饰符诊断之前
    const statement_diagnostics = parser.diagnostics.items.len;
    // 这条语句所在的语境是不是已经 ambient：下面的 `declare` 会改 ambient 标志，
    // 而 TS1029 / TS1079 判的是「语境自己有没有报错」，读的是进入之前的那个值。
    const parent_ambient = parser.ts_context.ambient;
    const ambient_block = placement == .module_block and parent_ambient;
    // 嵌套位置的 TS1184 只放过首修饰符是 `abstract` 的 class；`export` 已经由调用方
    // 吃掉时语句首标记不是 `abstract`，TS1184 先报，修饰符顺序让位。
    const statement_first_is_abstract =
        statement_start == start and parser.current_token.tag == .abstract;
    var modifiers: Modifiers = .{};
    var order: ModifierOrder = .{};
    var declare_span = parser.current_token.span;
    var abstract_span = parser.current_token.span;
    var export_span: ?ast.Span = null;
    var first_modifier: ?TokenTag = null;
    var is_default = false;

    while (true) {
        if (first_modifier == null and parser.current_token.tag != .@"export") {
            first_modifier = parser.current_token.tag;
        }
        switch (parser.current_token.tag) {
            // 重复的修饰符不是声明，和 isStartOfDeclarationHead 同一条判据；这里退出
            // 是为了即使两个扫描不一致也不会掉进下面的 `unreachable`
            .declare => {
                if (order.seen_declare) return null;
                declare_span = parser.current_token.span;
                modifiers.declare = true;
                order.see(.declare, declare_span, ambient_block);
            },
            .abstract => {
                if (order.seen_abstract) return null;
                abstract_span = parser.current_token.span;
                modifiers.abstract = true;
                order.see(.abstract, abstract_span, ambient_block);
            },
            .@"export" => {
                // 开头的 `export` 属于 export 语句那条路径，这里只收它后面的写法
                if (export_span != null) return null;
                if (!order.seen_declare and !order.seen_abstract) return null;
                export_span = parser.current_token.span;
                order.see(.@"export", export_span.?, ambient_block);
            },
            .default => {
                // `declare export default ...` 仍是 default 导出，声明节点不变。它后面是
                // 默认导出的表达式，修饰符扫描到此为止：`declare export default declare;`
                // 里第二个 `declare` 是名字，不是重复的修饰符
                if (is_default or export_span == null) return null;
                is_default = true;
                try parser.advance() orelse return null;
                break;
            },
            else => break,
        }
        try parser.advance() orelse return null;
    }
    // `default` 后面只有 class / function / interface 还是声明，其余都是默认导出的
    // 表达式：修饰符在那里一条都不报（`declare` 让它成了带修饰符的 export assignment，
    // 见 parseDefaultExportAssignment），`export` 的顺序也就无从谈起。
    if (is_default and !isDefaultDeclarationHead(parser)) {
        return parseDefaultExportAssignment(parser, placement, start, declare_span, modifiers);
    }
    // tsc 在解析声明体之前就报这条，但语境自己报错时它让位，`with` 的 body 里 binder
    // 不跑也不报
    if (order.violation) |violation| {
        try reportModifierOrder(parser, violation, placement == .nested and !statement_first_is_abstract);
    }
    if (parser.at(.@"const") and isConstEnumHead(parser.peekAhead())) {
        modifiers.is_const = true;
        try parser.advance() orelse return null;
    }

    // 顺序错在 ambient block 里排在 TS1038 之前：已经报了顺序错就不再补 TS1038
    if (modifiers.declare and order.violation == null) {
        try reportRedundantDeclare(parser, placement, declare_span);
    }
    const file_is_ts = fileIsTs(parser);
    // tsc 给 interface / type / enum / namespace / module 报的是声明形态那条
    // （TS8006 / TS8008），不再补 `declare` 的 TS8009
    const declaration_only_in_ts = switch (parser.current_token.tag) {
        .type, .interface, .@"enum", .namespace, .module, .import => true,
        else => false,
    };
    // tsc parses the declaration itself as TypeScript in a JS file too, and reports
    // the modifiers instead of a syntax error on every type annotation. The modifier
    // does not make the declaration ambient there.
    const saved_lang = parser.tree.lang;
    defer parser.tree.lang = saved_lang;
    if (!file_is_ts) {
        if (!declaration_only_in_ts) try reportNonTsModifiers(
            parser,
            modifiers,
            declare_span,
            abstract_span,
        );
        parser.tree.lang = .ts;
    }

    // tsc 把修饰符位置错误报在声明体之前：`declare class C { m() {} }` 里 TS1184
    // 排在 TS1183 之前。锚点是语句的第一个修饰符 token，而声明头可能是装饰器
    // （`declare export default @dec class`），所以判定放在声明读完之后，再按位置插回
    // 本语句诊断的起点。只有 `export` 语句那条路径（`export class C {}`）留到
    // afterStatement 报——它的声明体不报别的码，顺序无从错开。

    const saved_ambient = parser.ts_context.ambient;
    defer parser.ts_context.ambient = saved_ambient;
    // tsc marks a `declare`d variable statement ambient in a JS file too, which is
    // what keeps a const there from needing an initializer; nothing else about the
    // declaration is ambient outside TypeScript.
    if (modifiers.declare and
        (file_is_ts or parser.at(.@"var") or parser.at(.let) or parser.at(.@"const")))
    {
        parser.ts_context.ambient = true;
    }

    const declaration = try switch (parser.current_token.tag) {
        .type => parseTypeAliasDeclaration(parser, modifiers, start),
        .interface => parseInterfaceDeclaration(parser, modifiers, start),
        .@"enum" => parseEnumDeclaration(parser, modifiers, start),
        .namespace, .module => parseModuleDeclaration(parser, modifiers, start, placement),
        .global => parseGlobalDeclaration(parser, modifiers, start, placement),
        .@"var", .let, .@"const" => variables.parseVariableDeclaration(
            parser,
            .{ .is_declare = modifiers.declare },
            start,
        ),
        .function => functions.parseFunction(parser, .{
            .is_declare = modifiers.declare,
            .is_default_export = is_default,
        }, start),
        .async => blk: {
            try parser.advance() orelse return null;
            break :blk functions.parseFunction(parser, .{
                .is_declare = modifiers.declare,
                .is_async = true,
                .is_default_export = is_default,
            }, start);
        },
        .class => class.parseClass(
            parser,
            .{
                .is_declare = modifiers.declare,
                .is_abstract = modifiers.abstract,
                .is_default_export = is_default,
            },
            start,
        ),
        .at => class.parseDecoratedClass(parser, .{
            .is_declare = modifiers.declare,
            .is_abstract = modifiers.abstract,
            .is_default_export = is_default,
            .placement = placement,
            .exported = true,
            .modifier_order = order.continued(),
        }),
        .import => {
            try parser.advance() orelse return null;
            var import_kind: ast.ImportOrExportKind = .value;
            if (parser.at(.type) and
                parser.peekAhead().tag.isIdentifierLike() and
                parser.peekSecond().tag == .assign)
            {
                import_kind = .type;
                try parser.advance() orelse return null;
            }
            // TS 里 `declare` 只能用在 import 别名上报 TS1079；错位的 `export` 让 tsc
            // 改报 TS1029，语境自己报错时也让位（实测 7.1.0-beta）。两条都是 binder
            // 的规则，`with` 的 body 里一条都不报
            if (file_is_ts and modifiers.declare and order.violation == null and
                !skipsEarlyErrors(parser) and
                !contextErrorSuppressesModifiers(parent_ambient, placement, first_modifier))
            {
                try parser.report(
                    declare_span,
                    declare_with_import,
                    .{ .code = codes.declare_with_import, .checker_grammar = true },
                );
            }
            const import_equals = try parseImportEqualsBody(
                parser,
                start,
                statement_start,
                import_kind,
                statement_diagnostics,
            );
            if (!file_is_ts) if (import_equals) |declaration| try parser.report(
                .{ .start = statement_start, .end = parser.tree.span(declaration).end },
                non_ts_import_equals,
                .{ .code = codes.non_ts_import_equals },
            );
            return import_equals;
        },
        else => unreachable,
    };
    const node = declaration orelse return null;
    if (export_span == null) return node;
    if (is_default) return try parser.finishAt(start, node, .{
        .export_default_declaration = .{ .declaration = node },
    });
    // 和 `export declare class` 那条路径同一形态：export 包在声明外面，`declare`
    // 仍留在声明节点上，ambient 判定照旧。
    return try parser.finishAt(start, node, .{ .export_named_declaration = .{
        .declaration = node,
        .specifiers = .empty,
        .source = .null,
        .attributes = .empty,
        .export_kind = if (modifiers.declare) .type else .value,
    } });
}

const ambient_module_placement =
    "An ambient module declaration is only allowed at the top level in a file.";
const ambient_module_nesting =
    "Ambient modules cannot be nested in other modules or namespaces.";
const import_nesting =
    "An import declaration can only be used at the top level of a namespace or module.";
const modifiers_here = "Modifiers cannot appear here.";
const decorators_here = "Decorators are not valid here.";
const modifier_order = "'{s}' modifier must precede '{s}' modifier.";
const namespace_nesting =
    "A namespace declaration is only allowed at the top level of a namespace or module.";
const quoted_module_name = "Only ambient modules can use quoted names.";
const statements_in_ambient = "Statements are not allowed in ambient contexts.";
const global_nesting = "Augmentations for the global scope can only be directly nested in" ++
    " external modules or ambient module declarations.";
const global_declare = "Augmentations for the global scope should have 'declare' modifier" ++
    " unless they appear in already ambient context.";
const exported_ambient_module = "'export' modifier cannot be applied to ambient modules" ++
    " and module augmentations since they are always visible.";
const dts_top_level_declaration = "Top-level declarations in .d.ts files must start with" ++
    " either a 'declare' or 'export' modifier.";
const export_assignment_placement =
    "An export assignment must be at the top level of a file or module declaration.";
const export_in_namespace = "Export declarations are not permitted in a namespace.";
const export_assignment_in_namespace = "An export assignment cannot be used in a namespace.";
const export_default_in_namespace =
    "A default export can only be used in an ECMAScript-style module.";
const exports_in_augmentation =
    "Exports and export assignments are not permitted in module augmentations.";
const ambient_export_assignment =
    "The expression of an export assignment must be an identifier or qualified name" ++
    " in an ambient context.";
const module_keyword_name = "A 'namespace' declaration should not be declared using the" ++
    " 'module' keyword. Please use the 'namespace' keyword instead.";
/// TS1316 也来自 parser（`with` 的 body 里照报），但模块 block 里的那条交给
/// block 的 export 检查，好让同一 block 的诊断保持源码顺序。
pub const global_export_outside_module =
    "Global module exports may only appear at top level.";
pub const ambient_const_initializer = "A 'const' initializer in an ambient context must be a" ++
    " string or numeric literal or literal enum reference.";
pub const ambient_initializer = "Initializers are not allowed in ambient contexts.";
const redundant_declare = "A 'declare' modifier cannot be used in an already ambient context.";
const non_ts_declare = "The 'declare' modifier can only be used in TypeScript files.";
const non_ts_abstract = "The 'abstract' modifier can only be used in TypeScript files.";
const non_ts_type_annotation = "Type annotations can only be used in TypeScript files.";
const non_ts_signature = "Signature declarations can only be used in TypeScript files.";
const non_ts_parameter_modifier = "Parameter modifiers can only be used in TypeScript files.";
const non_ts_interface = "'interface' declarations can only be used in TypeScript files.";
const non_ts_type_alias = "Type aliases can only be used in TypeScript files.";
const non_ts_enum = "'enum' declarations can only be used in TypeScript files.";
const non_ts_namespace = "'namespace' declarations can only be used in TypeScript files.";
const non_ts_module = "'module' declarations can only be used in TypeScript files.";
const non_ts_import_equals = "'import ... =' can only be used in TypeScript files.";
const declare_with_import = "A 'declare' modifier cannot be used with an import declaration.";
const expression_expected = "Expression expected.";
const trailing_comma = "Trailing comma not allowed.";
const heritage_index_missing = "An element access expression should take an argument.";
const export_assignment_modifiers = "An export assignment cannot have modifiers.";

/// 这批规则的 tsc 码放一处：报告点引用名字，改码时只改这里。
/// 导出是因为错位的 default export（`syntax/statements.zig`）与可选链写位
/// （`grammar.zig`、`syntax/expressions.zig`）报的是同一批规则，码值只在这里出现一次。
pub const codes = struct {
    pub const default_export_placement: u16 = 1258;
    pub const export_declaration_placement: u16 = 1233;
    /// `.js` 的 import / export 位置规则走 tsc 的 jsDiagnostic。
    pub const js_import_declaration_placement: u16 = 1473;
    pub const js_export_declaration_placement: u16 = 1474;
    pub const decorators_here: u16 = 1206;
    pub const optional_chain_write: u16 = 2779;

    const statements_in_ambient: u16 = 1036;
    const dts_top_level_declaration: u16 = 1046;
    const exported_ambient_module: u16 = 2668;
    const global_declare: u16 = 2670;
    const enum_member_private_name: u16 = 18024;

    const export_in_namespace: u16 = 1194;
    const export_assignment_in_namespace: u16 = 1063;
    const export_default_in_namespace: u16 = 1319;
    const exports_in_augmentation: u16 = 2666;
    const ambient_export_assignment: u16 = 2714;
    const module_keyword_name: u16 = 1540;
    const export_assignment_placement: u16 = 1231;
    const missing_implementation: u16 = 2391;
    const ambient_module_nesting: u16 = 2435;
    const global_nesting: u16 = 2669;
    const heritage_expression: u16 = 2499;
    const heritage_implements: u16 = 2500;
    const trailing_comma: u16 = 1009;
    const heritage_list_empty: u16 = 1097;
    const ambient_const_initializer: u16 = 1254;
    const ambient_initializer: u16 = 1039;
    const redundant_declare: u16 = 1038;
    const type_annotation: u16 = 8010;
    const non_ts_declare: u16 = 8009;
    const signature: u16 = 8017;
    const parameter_modifier: u16 = 8012;
    const non_ts_interface: u16 = 8006;
    const non_ts_type_alias: u16 = 8008;
    const modifier_order: u16 = 1029;
    const non_ts_import_equals: u16 = 8002;
    const declare_with_import: u16 = 1079;
    const quoted_module_name: u16 = 1035;
    const expression_expected: u16 = 1109;
    const heritage_index_missing: u16 = 1011;
    const export_assignment_modifiers: u16 = 1120;
};

/// tsc stops at the first top-level declaration that needs the modifier, so a file
/// reports TS1046 once even when several declarations lack it.
fn reportedAlready(parser: *const Parser, message: []const u8) bool {
    for (parser.diagnostics.items) |diagnostic| {
        if (diagnostic.message.ptr == message.ptr) return true;
    }
    return false;
}

/// tsc 的 `parseErrorAtPosition` 在同一起点只留第一条错误，缺 `{` 这类级联期望因此
/// 让位给下标的恢复；这里比对的是下标停下时记下的那个位置。
pub fn chargedHere(end: HeritageIndexEnd, token: ast.Span) bool {
    const charged = end.charged orelse return false;
    return charged.start == token.start;
}

/// TS1029 的唯一发射点：`export` / `declare` 错位共用同一条出口。语言不是 TS、
/// `with` 的 body（binder 不进去）或更早的语境错误（调用方判出的 `suppressed`）时沉默。
pub fn reportModifierOrder(
    parser: *Parser,
    violation: ModifierOrder.Violation,
    suppressed: bool,
) Error!void {
    if (!fileIsTs(parser) or skipsEarlyErrors(parser) or suppressed) return;
    try parser.report(
        violation.span,
        try parser.fmt(modifier_order, .{ violation.modifier, violation.preceding }),
        .{ .code = codes.modifier_order, .checker_grammar = true },
    );
}

/// tsc 的修饰符诊断有优先级：语境自己报错时，同一条语句上的修饰符诊断让位。
/// TS1079 在这里判：嵌套声明位置的 TS1232/TS1234/TS1235/TS1184 与已 ambient 的
/// 模块 block 里 `declare` 的 TS1038 都让位于语境错误。TS1029 的同一优先级由
/// `ModifierOrder` 的扫描顺序决定（TS1038 先发生时扫描停下，TS1184 由调用方传入）。
fn contextErrorSuppressesModifiers(
    parent_ambient: bool,
    placement: Placement,
    first_modifier: ?TokenTag,
) bool {
    if (placement == .nested) return first_modifier != .abstract;
    return placement == .module_block and parent_ambient;
}

/// TS1038: a `declare` modifier repeats what an ambient declaration already says.
/// tsc reports it only on a statement inside an ambient module block: the top level
/// of a `.d.ts` file is not a declaration context, and a block, function body, or
/// class body keeps the ambient flag without being one, so the placement decides.
fn reportRedundantDeclare(parser: *Parser, placement: Placement, span: ast.Span) Error!void {
    if (skipsEarlyErrors(parser)) return;
    if (placement != .module_block) return;
    if (!parser.ts_context.ambient) return;
    try parser.report(
        span,
        redundant_declare,
        .{ .code = codes.redundant_declare, .checker_grammar = true },
    );
}

/// TS8009. The caller only routes the shapes a JS file reports this way; an
/// `enum`, `namespace`, `module`, `global`, `interface`, `type`, or `import =`
/// declaration reports a code of its own (TS8006, TS8008, TS8002).
fn reportNonTsModifiers(
    parser: *Parser,
    modifiers: Modifiers,
    declare_span: ast.Span,
    abstract_span: ast.Span,
) Error!void {
    if (modifiers.declare) try parser.report(
        declare_span,
        non_ts_declare,
        .{ .code = codes.non_ts_declare },
    );
    if (modifiers.abstract) try parser.report(
        abstract_span,
        non_ts_abstract,
        .{ .code = codes.non_ts_declare },
    );
}

/// The statement rules tsc checks in place, once the statement is parsed: a
/// top-level declaration in a `.d.ts` file needs `declare` or `export` (TS1046),
/// a module or global augmentation in a statement position is TS1234, a namespace
/// one is TS1235, modifiers only belong on module elements (TS1184), a statement
/// in an ambient context is TS1036, and an ambient variable cannot have an
/// initializer (TS1039). Of these only TS1036 applies to a statement that declares
/// nothing.
///
/// 每一条规则自己判断 `with` 的 body：tsc 的 binder 不进入那里，但 parser 自己的
/// 位置规则（TS1316、TS1344）照报，所以抑制不能一刀切在这个入口上。
pub inline fn afterStatement(
    parser: *Parser,
    statement: ?ast.NodeIndex,
    body: Parser.BodyKind,
    head_span: ast.Span,
    from: usize,
) Error!?ast.NodeIndex {
    const node = statement orelse return null;
    const data = parser.tree.data(node);
    // every other rule here belongs to a declaration, and an expression statement
    // is the common case: keep it from paying for their checks
    if (!declaresSomething(data)) {
        // 装饰器贴在非声明语句上：TS1206 / TS1146 由装饰器入口那一个分类报（那里才拿得
        // 到装饰器自己的 span），这里不再重判
        if (body != .single) try reportAmbientStatement(parser, data, head_span);
        return node;
    }
    return afterDeclarationStatement(parser, node, data, body, head_span, from);
}

fn afterDeclarationStatement(
    parser: *Parser,
    node: ast.NodeIndex,
    data: ast.NodeData,
    body: Parser.BodyKind,
    head_span: ast.Span,
    from: usize,
) Error!?ast.NodeIndex {
    const placement = placementOf(body);
    const nested = placement == .nested;

    // 这条 .d.ts 规则是 tsc 的 checker grammar：整份文件有解析错误（包括缺分号那条）
    // 时由文件收尾的闸门让位，这里不另判
    if (placement == .file and parser.tree.lang == .dts and needsDeclareInDts(data) and
        !reportedAlready(parser, dts_top_level_declaration))
    {
        try parser.report(head_span, dts_top_level_declaration, .{
            .help = "Write 'declare' before the declaration, or export it",
            .code = codes.dts_top_level_declaration,
            .checker_grammar = true,
        });
    }

    // 装饰器贴在非 class 声明上时 tsc 只报 TS1206，同一条语句上的位置规则让位：那条
    // TS1206 已经由装饰器入口按同一个分类报过，这里只留下让位本身
    if (!(fileIsTs(parser) and decoratedNonClass(parser, node, head_span)) and nested) {
        try reportNestedPlacement(parser, node, head_span, from);
    }
    // a `switch` case and a single statement body hold their statements without
    // being a block, so tsc has no container to charge the report to
    if (body != .single) try reportAmbientStatement(parser, data, head_span);

    switch (data) {
        .ts_global_declaration => try reportGlobalPlacement(parser, node, placement),
        .export_named_declaration => |named| {
            try reportExportedAmbientModule(parser, named.declaration, head_span);
            try reportGlobalPlacement(parser, named.declaration, placement);
            // `export declare const x = foo()` 的包装不改声明本身，初值规则照跑
            if (named.declaration != .null and
                parser.tree.data(named.declaration) == .variable_declaration)
            {
                try reportAmbientInitializers(
                    parser,
                    parser.tree.data(named.declaration).variable_declaration,
                );
            }
        },
        .export_default_declaration => |default| {
            try reportGlobalPlacement(parser, default.declaration, placement);
            if (!parser.tree.data(default.declaration).isExpression()) return node;
            // 顶层 `export default <expression>` 与 `export =` 同一条规则；tsc 的
            // TS2714 排在表达式自己的诊断之前，而后者在解析表达式时就已进表。
            // 装饰器贴在表达式上的 TS1206 由装饰器入口按同一条分类报过，这里不重报。
            if (placement == .file and parser.ts_context.ambient) {
                try reportAmbientExportAssignment(parser, default.declaration, .{
                    .before = parser.insertionBefore(from, parser.tree.span(default.declaration)),
                });
            }
        },
        .ts_export_assignment => |assignment| if (placement == .file and
            parser.ts_context.ambient)
        {
            try reportAmbientExportAssignment(parser, assignment.expression, .{
                .before = parser.insertionBefore(from, parser.tree.span(assignment.expression)),
            });
        },
        .variable_declaration => |declaration| {
            try reportAmbientInitializers(parser, declaration);
            if (declaration.declarators.len == 0) try recoverStrayClausesAfterSplit(parser, node, body, head_span);
        },
        else => {},
    }

    // 缺 body 的接口与 class 停在挡路的 `}` 上：那个位置已经解释过（`[}` 的 TS1109，
    // 或者这里报过的缺 body），tsc 的 parseErrorAtPosition 让语句层的通用错误让位。
    // 文件顶层没有容器会收下这个标记（block 与 namespace 的足 `}` 由容器自己吃），替它吃掉。
    if (placement == .file and parser.at(.right_brace) and
        (declarationBodyMissing(parser, node) or defaultExpressionMissing(parser, node)))
    {
        _ = try parser.advance();
    }

    return node;
}

/// 默认导出的表达式缺失（`export default }`）：语句停在那个 `}` 上，`}` 已经解释过
/// （表达式那条错误），文件顶层没有容器会收下它。占位的名字节点零宽——源码里的名字
/// 不可能零宽，零宽因此就是「表达式缺失」这个事实本身。
fn defaultExpressionMissing(parser: *const Parser, node: ast.NodeIndex) bool {
    const declaration = switch (parser.tree.data(node)) {
        .export_default_declaration => |default| default.declaration,
        else => return false,
    };
    if (parser.tree.data(declaration) != .identifier_reference) return false;
    const span = parser.tree.span(declaration);
    return span.start == span.end;
}

/// 声明（去掉 export 包装）的 body 零宽：接口体与 class 体只在没读到 `{` 时合成零宽节点。
fn declarationBodyMissing(parser: *const Parser, node: ast.NodeIndex) bool {
    const declaration = switch (parser.tree.data(node)) {
        .export_named_declaration => |named| named.declaration,
        .export_default_declaration => |default| default.declaration,
        else => node,
    };
    if (declaration == .null) return false;
    const body = switch (parser.tree.data(declaration)) {
        .ts_interface_declaration => |declaration_interface| declaration_interface.body,
        .class => |declaration_class| declaration_class.body,
        else => return false,
    };
    const span = parser.tree.span(body);
    return span.start == span.end;
}

/// ambient 语境里的初值：`var` / `let` 一律不许有初值（TS1039），`const` 带类型注解
/// 时也不许（TS1039）；没有注解的 `const` 只接受字面量（TS1254）。JS 里的 `declare`
/// 只对声明本身算 ambient，初值规则不跟过去。
fn reportAmbientInitializers(parser: *Parser, declaration: ast.VariableDeclaration) Error!void {
    if (skipsEarlyErrors(parser)) return;
    const ambient = parser.ts_context.ambient or
        (declaration.declare and fileIsTs(parser));
    if (!ambient) return;
    for (parser.tree.extra(declaration.declarators)) |declarator| {
        const declared = parser.tree.data(declarator).variable_declarator;
        if (declared.init == .null) continue;
        if (declaration.kind != .@"const") {
            try parser.report(
                parser.tree.span(declared.init),
                ambient_initializer,
                .{ .code = codes.ambient_initializer, .checker_grammar = true },
            );
            continue;
        }
        if (!fileIsTs(parser)) continue;
        if (patternTypeAnnotation(parser.tree.data(declared.id)) != .null) {
            // 带注解的 const 在 ambient 语境里连字面量初值都不许
            try parser.report(
                parser.tree.span(declared.init),
                ambient_initializer,
                .{ .code = codes.ambient_initializer, .checker_grammar = true },
            );
        } else if (!isAmbientConstInitializer(&parser.tree, declared.init)) {
            try parser.report(
                parser.tree.span(declared.init),
                ambient_const_initializer,
                .{ .code = codes.ambient_const_initializer, .checker_grammar = true },
            );
        }
    }
}

/// TS1036. tsc charges the report to the container, so only the first statement
/// of a block, a module block, or a declaration file reports it, and only when the
/// statement declares nothing: a declaration reports its own placement instead.
fn reportAmbientStatement(
    parser: *Parser,
    data: ast.NodeData,
    head_span: ast.Span,
) Error!void {
    // tsc 的 checker 不进入 `with` 的 body，那条容器规则在 body 里没有发射点；
    // `with` 语句自己仍按外层容器报，它进来时 body 的标志已经复原
    if (skipsEarlyErrors(parser)) return;
    if (!parser.ts_context.ambient) return;
    if (declaresSomething(data)) return;
    if (parser.ts_context.statement_reported) return;
    parser.ts_context.statement_reported = true;
    try parser.report(head_span, statements_in_ambient, .{
        .code = codes.statements_in_ambient,
        .checker_grammar = true,
    });
}

/// tsc counts a statement that declares a name as a declaration, its import and
/// export statements and export assignment included.
pub fn declaresSomething(data: ast.NodeData) bool {
    return data.isDeclaration() or
        data == .ts_export_assignment or
        data == .ts_namespace_export_declaration;
}

/// 容器里的重载集合由 ts_rules 负责，
/// 不构成列表的单语句位置（`if`、`for`、`while`、`do`、`with` 的 body 与 label 后）
/// 由这里补上。`export function f(): void;` 的 `export` 是修饰符，声明仍是那个函数。
pub fn reportMissingImplementation(parser: *Parser, statement: ast.NodeIndex) Error!void {
    if (skipsEarlyErrors(parser)) return;
    if (!fileIsTs(parser)) return;
    if (parser.ts_context.ambient) return;
    const declaration = switch (parser.tree.data(statement)) {
        .export_named_declaration => |named| named.declaration,
        .export_default_declaration => |default| default.declaration,
        else => statement,
    };
    // `export {}` 与 `export *` 没有声明可查
    if (declaration == .null) return;
    const function = switch (parser.tree.data(declaration)) {
        .function => |function| function,
        else => return,
    };
    // 没有 body 的声明在树里是 ts_declare_function，`declare function` 也是它
    if (function.type != .ts_declare_function) return;
    if (function.declare or function.body != .null) return;
    // 匿名声明只有 default 导出这一种，tsc 锚它的 `export` 关键字。
    // 单语句位置不是容器，容器里的同一条由 ts_rules 判。
    if (function.id == .null) {
        const span = parser.tree.span(statement);
        try parser.report(
            .{ .start = span.start, .end = span.start + @as(u32, "export".len) },
            "Function implementation is missing or not immediately following the declaration.",
            .{ .code = codes.missing_implementation },
        );
        return;
    }
    try parser.report(
        parser.tree.span(function.id),
        "Function implementation is missing or not immediately following the declaration.",
        .{ .code = codes.missing_implementation },
    );
}

/// 默认导出的是表达式（export assignment），不是声明：tsc 的 TS1258 只对这条报，
/// `export default class C {}` 的位置错误由修饰符那条规则管。
pub fn isDefaultExportAssignment(parser: *const Parser, data: ast.NodeData) bool {
    return switch (data) {
        .export_default_declaration => |default| parser.tree.data(default.declaration).isExpression(),
        else => false,
    };
}

/// The declaration an `export` modifier wraps, or `.null` when the statement
/// carries no declaration of its own: `export {}`, `export *`, and a default
/// export of an expression.
pub fn exportedDeclaration(parser: *const Parser, data: ast.NodeData) ast.NodeIndex {
    return switch (data) {
        .export_named_declaration => |named| named.declaration,
        .export_default_declaration => |default| if (parser.tree.data(default.declaration).isExpression())
            .null
        else
            default.declaration,
        else => .null,
    };
}

/// TS2668: an ambient module declaration or augmentation is visible without
/// `export`, so the modifier is an error on the `export` token. tsc's binder
/// reports it wherever the declaration sits, not only in a module block.
fn reportExportedAmbientModule(
    parser: *Parser,
    declaration: ast.NodeIndex,
    span: ast.Span,
) Error!void {
    if (declaration == .null) return;
    const ambient_module = switch (parser.tree.data(declaration)) {
        .ts_module_declaration => |module| module.kind == .module and
            module.id != .null and parser.tree.data(module.id) == .string_literal,
        .ts_global_declaration => true,
        else => false,
    };
    if (!ambient_module) return;
    try parser.report(span, exported_ambient_module, .{
        .code = codes.exported_ambient_module,
    });
}

/// 命名空间不是模块；ambient 模块只收名字形态的 export assignment。
const ModuleBlockExports = enum {
    namespace,
    ambient_module,
    /// 带引号名字的模块不在 ambient 语境里：tsc 停在 TS1035 上，block 里那些
    /// binder 规则一条都不跑，只剩 parser 自己的 TS1316 照报。
    bare,
};

/// 模块 block 里的 export 规则。按源码顺序逐条报告，块内其它检查已经被解析阶段
/// 报过，这里只补齐 tsc 在 binder 阶段按块判定的那批码。
/// 块级诊断按语句在块里的位置插回去，同一条语句上的几条按报出来的顺序占位。
/// 收集到 `pending` 里再一次并回去：逐条插进表里会让每条语句都搬一遍它后面的诊断，
/// 块里有 n 条语句时总共搬 n²/2 条。
const BlockReports = struct {
    parser: *Parser,
    /// `at` 是把这条诊断插到第几条已有诊断之前；同一条语句的几条共用一个 `at`，
    /// 按报出来的顺序排。
    pending: std.ArrayList(Pending) = .empty,

    const Pending = struct { at: usize, diagnostic: ast.Diagnostic };

    fn report(
        self: *BlockReports,
        at: usize,
        span: ast.Span,
        message: []const u8,
        opts: Parser.ReportOptions,
    ) Error!void {
        try self.pending.append(self.parser.allocator(), .{
            .at = at,
            .diagnostic = try self.parser.buildDiagnostic(span, message, opts),
        });
    }

    fn deinit(self: *BlockReports) void {
        self.pending.deinit(self.parser.allocator());
    }

    /// 按位置并回诊断表：已有诊断按原顺序走一遍，每个位置上先放收集到的那些。
    /// 只原地挪动第一条锚点之后的尾巴，块外的诊断不动：整表重建会让每个兄弟块都
    /// 复制一遍文件里已有的诊断（n 个块合计 n² 条），而这些数组在 arena 上不会回收，
    /// 峰值常驻内存同样按 n² 增长。这里的代价只有本块自己的诊断加它后面那一段。
    fn flush(self: *BlockReports) Error!void {
        if (self.pending.items.len == 0) return;
        const parser = self.parser;
        // 锚点随语句位置单调不减，所以第一条 pending 之前的诊断原位不动
        const pending = self.pending.items;
        const start = pending[0].at;
        const old_len = parser.diagnostics.items.len;
        try parser.diagnostics.resize(parser.allocator(), old_len + pending.len);
        const items = parser.diagnostics.items;
        // 尾巴从后往前与前缀归并：先复制到腾出的空位再回填，读写位不会重叠
        var write = items.len;
        var old = old_len;
        var next = pending.len;
        while (old > start) {
            old -= 1;
            // 锚点在这条元素之后的 pending 在输出里排在它后面：从表尾起先放它们
            while (next > 0 and pending[next - 1].at > old) {
                next -= 1;
                write -= 1;
                items[write] = pending[next].diagnostic;
            }
            write -= 1;
            items[write] = items[old];
        }
        while (next > 0) {
            next -= 1;
            write -= 1;
            items[write] = pending[next].diagnostic;
        }
        std.debug.assert(write == start);
    }
};

fn checkModuleBlockExports(
    parser: *Parser,
    block: ast.NodeIndex,
    kind: ModuleBlockExports,
    from: usize,
) Error!void {
    if (skipsEarlyErrors(parser)) return;
    // 块里的语句按源码顺序过，诊断也按源码顺序进表：游标从块体解析的起点只往前推，
    // 每条语句因此只看得到自己那几条诊断（TS1319 让位的判据），与块的大小和嵌套深度无关。
    // 块级的判定在块解析完之后才跑，诊断按语句的位置插回去：追加会把 TS1319 排到
    // 后续语句早已进表的 TS1029 后面。
    var reports: BlockReports = .{ .parser = parser };
    defer reports.deinit();
    var cursor = from;
    for (parser.tree.extra(parser.tree.data(block).ts_module_block.body)) |statement| {
        const span = parser.tree.span(statement);
        while (cursor < parser.diagnostics.items.len and
            parser.diagnostics.items[cursor].span.start < span.start) : (cursor += 1)
        {}
        // 这条语句的插入点：同一条语句上的几条按报出来的顺序排，不会因为插回而反过来
        const slot = cursor;
        // TS1316 是 parser 的规则，与 block 是哪种语境无关，所以先于语境判定报。
        // TS1316 是 TS 专属的规则：`.js` 里同一个 `export as namespace` 一条都不报
        if (parser.tree.data(statement) == .ts_namespace_export_declaration) {
            if (fileIsTs(parser)) try reports.report(slot, span, global_export_outside_module, .{
                .code = 1316,
            });
            continue;
        }
        if (kind == .bare) continue;
        switch (parser.tree.data(statement)) {
            .ts_export_assignment => |assignment| {
                switch (kind) {
                    .namespace => try reports.report(
                        slot,
                        span,
                        export_assignment_in_namespace,
                        .{ .code = codes.export_assignment_in_namespace },
                    ),
                    .ambient_module, .bare => {},
                }
                // 命名空间的 TS1063 已经说明问题，tsc 不再补 TS2714
                if (kind != .namespace) try reportAmbientExportAssignment(
                    parser,
                    assignment.expression,
                    .{ .block = .{ .reports = &reports, .at = slot } },
                );
            },
            .export_named_declaration => |named| {
                // `export const x = 1` 是声明，不是 export 声明
                if (named.declaration != .null) continue;
                switch (kind) {
                    // ambient 命名空间里的 `export {}` 合法，带来源的仍然不许；
                    // 带来源时 tsc 像 `export *` 一样锚在模块说明符上
                    .namespace => if (!parser.ts_context.ambient or named.source != .null)
                        try reports.report(
                            slot,
                            if (named.source == .null) span else parser.tree.span(named.source),
                            export_in_namespace,
                            .{ .code = codes.export_in_namespace },
                        ),
                    .ambient_module, .bare => {},
                }
            },
            .export_all_declaration => |all| switch (kind) {
                // tsc 把 `export * from` 锚在模块说明符上
                .namespace => try reports.report(
                    slot,
                    parser.tree.span(all.source),
                    export_in_namespace,
                    .{ .code = codes.export_in_namespace },
                ),
                .ambient_module, .bare => {},
            },
            .export_default_declaration => |default| {
                const declaration = default.declaration;
                const declaration_span = parser.tree.span(declaration);
                const is_expression = parser.tree.data(declaration).isExpression();
                // `default` 关键字那一段：声明形态的 TS1319 锚在这里，语句头的诊断也都在
                // 它前面（修饰符在 `export` 与 `default` 之间，装饰器在 `export` 之前）
                const keyword = defaultKeywordSpan(parser, span, declaration_span.start);
                switch (kind) {
                    // TS1319 是 TS 专属的规则：`.js` 里同一个默认导出只报 TS8006
                    .namespace => if (fileIsTs(parser) and !headRuleReported(
                        parser,
                        span,
                        keyword.end,
                        cursor,
                    )) try reports.report(
                        slot,
                        if (is_expression) span else keyword,
                        export_default_in_namespace,
                        .{ .code = codes.export_default_in_namespace, .checker_grammar = !is_expression },
                    ),
                    .ambient_module => if (is_expression) {
                        try reportAmbientExportAssignment(parser, declaration, .{
                            .block = .{ .reports = &reports, .at = slot },
                        });
                    },
                    .bare => {},
                }
            },
            else => {},
        }
    }
    try reports.flush();
}

/// tsc 对一条语句只报它头部检查的第一条错误：语句头里已经有一条让位型语法规则
///（`export` 的先后、重复的 `declare`、只能贴在 class 上的装饰器）报过时，TS1319
/// 不再补一条。判据是「本语句在 `default` 之前有没有这类规则报过」——那个区间只有
/// 修饰符与装饰器，声明自己的规则（heritage 的 TS1174、成员、声明体）全在它后面。
/// 位置与让位标记都是发射点打上的事实，不看码。
/// `from` 是块里第一条属于本语句的诊断：调用方按源码顺序走，游标只往前推，所以这里
/// 扫的是本语句自己的那几条，与诊断表长度无关。
fn headRuleReported(
    parser: *const Parser,
    statement: ast.Span,
    head_end: u32,
    from: usize,
) bool {
    var index = from;
    while (index < parser.diagnostics.items.len) : (index += 1) {
        const diagnostic = parser.diagnostics.items[index];
        if (diagnostic.span.start >= statement.end) break;
        if (diagnostic.span.start >= head_end) continue;
        if (diagnostic.checker_grammar) return true;
    }
    return false;
}

/// TS2714 放到哪里：文件顶层按位置插进已有诊断之前，模块 block 里交给块级收集器。
const AmbientTarget = union(enum) {
    before: usize,
    block: struct { reports: *BlockReports, at: usize },
};

/// TS2714：ambient 语境里 `export =` 与 `export default` 的表达式只能是名字。文件
/// 顶层与模块 block 是同一条规则，入口不同：block 由 `checkModuleBlockExports` 逐条
/// 判，文件顶层由 `afterDeclarationStatement` 判，两边不会对同一语句都报。
fn reportAmbientExportAssignment(
    parser: *Parser,
    expression: ast.NodeIndex,
    target: AmbientTarget,
) Error!void {
    // `.js` 里 tsc 把 `export =` 报成 TS8003，不跑这条 ambient 规则
    if (!fileIsTs(parser)) return;
    if (isExportAssignmentName(parser, expression)) return;
    const span = parser.tree.span(expression);
    const opts: Parser.ReportOptions = .{ .code = codes.ambient_export_assignment, .checker_grammar = true };
    switch (target) {
        // 文件顶层：tsc 把它排在表达式自己的诊断之前
        .before => |index| try parser.reportBefore(index, span, ambient_export_assignment, opts),
        .block => |block| try block.reports.report(block.at, span, ambient_export_assignment, opts),
    }
}

/// 语句以装饰器开头：语句的第一个标记就是 `@`。
fn decoratedAtHead(parser: *const Parser, head_span: ast.Span) bool {
    return head_span.start < parser.source.len and parser.source[head_span.start] == '@';
}

/// 装饰器贴在 class 声明以外的东西上：tsc 只报 TS1206，同一条语句上的位置规则让位。
/// 那条 TS1206 由 `parseDecoratedStatement` 按装饰器后面那个标记分类报，这里只回答
/// 「位置规则要不要让位」。默认导出的表达式例外——它报自己的位置错误（TS1258 / TS1319）。
fn decoratedNonClass(parser: *const Parser, node: ast.NodeIndex, head_span: ast.Span) bool {
    if (!decoratedAtHead(parser, head_span)) return false;
    const declaration = switch (parser.tree.data(node)) {
        .export_default_declaration => |default| if (parser.tree.data(default.declaration).isExpression())
            return false
        else
            default.declaration,
        .export_named_declaration => |named| named.declaration,
        else => node,
    };
    if (declaration == .null) return false;
    return parser.tree.data(declaration) != .class;
}

/// 语句以装饰器开头（`@a class C {}`，第一个装饰器就落在语句起点上）。
fn decoratedFromHead(
    parser: *const Parser,
    head_span: ast.Span,
    declaration: ast.NodeIndex,
) bool {
    const declaration_class = switch (parser.tree.data(declaration)) {
        .class => |declaration_class| declaration_class,
        else => return false,
    };
    const decorators = parser.tree.extra(declaration_class.decorators);
    if (decorators.len == 0) return false;
    return parser.tree.span(decorators[0]).start == head_span.start;
}

/// 位置错误锚语句的第一个修饰符 token，装饰器不是修饰符：语句以装饰器开头时 tsc
/// 锚 `export` 关键字。export 关键字正是 export 节点的起点（`@a export @b` 的
/// 后置装饰器也留在 class 的装饰器列表里，不能从列表末尾推断），所以从节点起点取。
fn placementAnchor(
    parser: *const Parser,
    node: ast.NodeIndex,
    head_span: ast.Span,
    declaration: ast.NodeIndex,
    exported: ast.NodeIndex,
) ast.Span {
    if (exported == .null) return head_span;
    if (!decoratedFromHead(parser, head_span, declaration)) return head_span;
    return exportKeywordSpan(parser.tree.span(node));
}

/// export 声明与 export assignment 的节点从 `export` 起，tsc 的 TS2666 只锚这个关键字。
fn exportKeywordSpan(statement: ast.Span) ast.Span {
    return .{ .start = statement.start, .end = statement.start + @as(u32, "export".len) };
}

/// 标识符、点分名与可选链都算名字；括号、私有名与任意表达式不算。
/// 点分链的段数由输入决定（可以到几十万段），所以这里走循环而不是递归。
fn isExportAssignmentName(parser: *const Parser, expression: ast.NodeIndex) bool {
    var current = expression;
    while (true) {
        switch (parser.tree.data(current)) {
            .identifier_reference => return true,
            .member_expression => |member| {
                if (member.computed) return false;
                if (parser.tree.data(member.property) == .private_identifier) return false;
                current = member.object;
            },
            .chain_expression => |chain| current = chain.expression,
            else => return false,
        }
    }
}

/// `export default <declaration>` 的 TS1319 锚在 `default` 关键字上，节点本身从
/// `export` 起；关键字是 `export` 之后的下一个记号，注释里的同名文字不算。
fn defaultKeywordSpan(parser: *const Parser, statement: ast.Span, declaration_start: u32) ast.Span {
    const keyword = "default";
    const keyword_start = skipTrivia(
        parser.source,
        statement.start + @as(u32, "export".len),
        declaration_start,
    );
    if (keyword_start + keyword.len > declaration_start) return statement;
    if (!std.mem.eql(u8, parser.source[keyword_start..][0..keyword.len], keyword)) return statement;
    return .{ .start = keyword_start, .end = keyword_start + @as(u32, keyword.len) };
}

/// 跳过空白与注释，停在下一个记号的首字节上。只读源码文本，因为解析记号的
/// 位置已经过去，而这两个关键字之间除了注释不会有别的记号。
fn skipTrivia(source: []const u8, from: u32, to: u32) u32 {
    var i = from;
    while (i < to) {
        if (std.ascii.isWhitespace(source[i])) {
            i += 1;
            continue;
        }
        if (source[i] != '/' or i + 1 >= to) {
            // tsc 的 `isWhiteSpaceLike` 还认非 ASCII 空白（NBSP、U+2000–200A 等），
            // 它们是空格不是换行，`//` 注释在那里不结束
            if (source[i] < 0x80) return i;
            const code_point = util.Utf.codePointAt(source, i) catch return i;
            // U+2028/U+2029 是行终止符，和空白一样跳过
            if (!isMultiByteSpace(code_point.value) and
                code_point.value != '\u{2028}' and code_point.value != '\u{2029}') return i;
            i += code_point.len;
            continue;
        }
        switch (source[i + 1]) {
            '/' => {
                i += 2;
                // U+2028/U+2029 也是行终止符，`//` 注释在那里结束
                while (i < to) {
                    if (source[i] == '\n' or source[i] == '\r') break;
                    if (source[i] == 0xE2 and
                        spec.line_terminators.unicodeSeparatorLen(source, i) > 0) break;
                    i += 1;
                }
            },
            '*' => {
                i += 2;
                while (i + 1 < to and !(source[i] == '*' and source[i + 1] == '/')) i += 1;
                i = @min(i + 2, to);
            },
            else => return i,
        }
    }
    return to;
}

/// tsc 的 `isWhiteSpaceLike` 表：这些码点是空白但不是行终止符。
fn isMultiByteSpace(code_point: u21) bool {
    return switch (code_point) {
        '\u{FEFF}',
        '\u{00A0}',
        // not WhiteSpace in the spec, but tsc scans NEL as a space and not a line break
        '\u{0085}',
        '\u{2000}'...'\u{200A}',
        '\u{202F}',
        '\u{205F}',
        '\u{3000}',
        '\u{1680}',
        => true,
        else => false,
    };
}

/// tsc 只给命名空间形式的 `module` 报 TS1540，名字的每一段各一条。
fn reportModuleKeywordName(parser: *Parser, id: ast.NodeIndex) Error!void {
    if (skipsEarlyErrors(parser)) return;
    // 名字是左深的点分链，段数由输入决定：递归会随段数爆栈，这里用 scratch 栈展开
    const stack = parser.list();
    defer stack.deinit();
    var current = id;
    while (parser.tree.data(current) == .ts_qualified_name) {
        const name = parser.tree.data(current).ts_qualified_name;
        try stack.append(name.right);
        current = name.left;
    }
    try reportModuleKeywordSegment(parser, current);
    // 栈里最上面是最后一段，倒着走才是源码顺序
    var index = stack.items().len;
    while (index > 0) : (index -= 1) {
        try reportModuleKeywordSegment(parser, stack.items()[index - 1]);
    }
}

fn reportModuleKeywordSegment(parser: *Parser, segment: ast.NodeIndex) Error!void {
    switch (parser.tree.data(segment)) {
        .binding_identifier, .identifier_name => try parser.report(
            parser.tree.span(segment),
            module_keyword_name,
            .{ .code = codes.module_keyword_name },
        ),
        else => {},
    }
}

/// TS2669 and TS2670 anchor on the name. A module block decides both for its own
/// statements: only the declaration around it knows whether it is an ambient
/// module. An `export` modifier wraps the declaration without moving it.
fn reportGlobalPlacement(
    parser: *Parser,
    declaration: ast.NodeIndex,
    placement: Placement,
) Error!void {
    // `with` 的 body 里 binder 不跑，TS2670 在那里不报（tsc 7.1.0-beta 实测：body 里
    // 只剩 1101，顶层与 block 里的同一条 `global` 照报）
    if (skipsEarlyErrors(parser)) return;
    if (declaration == .null) return;
    const data = parser.tree.data(declaration);
    if (data != .ts_global_declaration) return;
    const global = data.ts_global_declaration;
    const name = parser.tree.span(global.id);
    if (placement != .module_block and !global.declare and !parser.ts_context.ambient) {
        try parser.report(name, global_declare, .{
            .help = "Add 'declare' before the declaration",
            .code = codes.global_declare,
        });
    }
}

/// TS1184，锚在语句的第一个修饰符 token 上（装饰器不是修饰符）。语句以装饰器开头时
/// 那个 span 只有装饰器入口还看得到，所以在那里报，后置那条按锚点让位。
pub fn reportModifiersHere(parser: *Parser, span: ast.Span) Error!void {
    try parser.report(span, modifiers_here, .{
        .code = 1184,
        .checker_grammar = true,
        .help = "Remove the modifier",
    });
}

/// `.js` 里这条声明本身只有 TypeScript 才有：tsc 在解析期为它报了 TS8002 / TS8006 /
/// TS8009 / TS8017，同一条语句上的位置规则不再叠加。判据是声明的形态与修饰符。
/// 只看声明自己，不看声明体里嵌套的声明：外层语句的位置规则与外层形态有关，
/// 内层的 8xxx 不能替外层让位。
fn reportsNonTsSyntax(parser: *const Parser, declaration: ast.NodeIndex) bool {
    if (declaration == .null) return false;
    return switch (parser.tree.data(declaration)) {
        .ts_import_equals_declaration, .ts_interface_declaration, .ts_enum_declaration => true,
        // 字符串名字的 ambient module 在 JS 里不报 TS8006
        .ts_module_declaration => |module| module.id != .null and
            parser.tree.data(module.id) != .string_literal,
        // TS8009：`declare` / `abstract` 只在非 TS 专属的声明形态上报
        .variable_declaration => |variable| variable.declare,
        .function => |function| function.declare,
        .class => |declaration_class| declaration_class.declare or declaration_class.abstract,
        else => false,
    };
}

/// The placement rules of a declaration in a statement position, all anchored on
/// the first token of the statement: TS1234 for an ambient module declaration,
/// TS1235 for a namespace, and TS1232 for an import alias. tsc places the
/// declaration first and stops there, so one it already placed does not report its
/// modifier as well; every other declaration reports TS1184, and an `export` is a
/// modifier of the declaration it wraps.
fn reportNestedPlacement(
    parser: *Parser,
    node: ast.NodeIndex,
    head_span: ast.Span,
    from: usize,
) Error!void {
    // tsc 的 binder 不进入 `with` 的 body，这里每条都是 binder 规则
    if (skipsEarlyErrors(parser)) return;
    const data = parser.tree.data(node);
    const exported = exportedDeclaration(parser, data);
    const declaration = if (exported == .null) node else exported;
    // `.js` 里这条声明本身报了「只有 TypeScript 才有」那条码时，修饰符与位置规则让位
    if (!fileIsTs(parser) and reportsNonTsSyntax(parser, declaration)) return;
    const declared = parser.tree.data(declaration);
    // 语句带装饰器时从 `@` 起，而 tsc 的每条位置错误都锚第一个修饰符 token
    const head = placementAnchor(parser, node, head_span, declaration, exported);
    switch (declared) {
        // tsc 把这些位置码报在声明体之前（`declare export @dec class C { m() {} }` 的
        // TS1184 排在 TS1183 前面），所以插回本语句诊断的起点
        .ts_global_declaration => return parser.reportBefore(
            from,
            head,
            ambient_module_placement,
            .{ .code = 1234, .checker_grammar = true },
        ),
        .ts_module_declaration => |module| return parser.reportBefore(
            from,
            head,
            if (module.kind == .module and parser.tree.data(module.id) == .string_literal)
                ambient_module_placement
            else
                namespace_nesting,
            .{ .code = if (module.kind == .module and
                parser.tree.data(module.id) == .string_literal) 1234 else 1235, .checker_grammar = true },
        ),
        .ts_import_equals_declaration => return parser.reportBefore(
            from,
            head,
            import_nesting,
            .{ .code = 1232, .checker_grammar = true },
        ),
        .ts_export_assignment => {
            // TS1231 是本批新加的码，tsc 的 binder 不进入 with 的 body，那里不报；
            // body 里的 export/namespace 位置规则是旧行为，照报
            if (!skipsEarlyErrors(parser)) try parser.reportBefore(
                from,
                head,
                export_assignment_placement,
                .{ .code = codes.export_assignment_placement, .checker_grammar = true },
            );
            return;
        },
        else => {},
    }
    // a modifier in a JS file is TypeScript-only and already reported as TS8009
    const misplaced = exported != .null or (fileIsTs(parser) and hasDeclareModifier(declared));
    if (!misplaced) return;
    // tsc 让首修饰符是 `abstract` 的 class 通过：`abstract class` 不分位置报，连
    // 后面跟着的 `declare` 也不补 TS1184（`declare abstract class` 才报）
    if (declared == .class and declared.class.abstract) {
        // AST 只记修饰符是否存在；重读语句首 token 区分 `abstract declare` 与 `declare abstract`。
        var lexer = parser.lexer;
        lexer.collect_comments = false;
        lexer.setMode(.normal);
        lexer.cursor = head_span.start;
        if ((lexer.nextToken() catch unreachable).tag == .abstract) return;
    }
    // 语句以装饰器开头、又没有 `export` 包着时，锚点（装饰器后面的第一个修饰符）
    // 只有装饰器入口还看得到，那条路径已经在声明体之前报过，这里不补。
    if (exported == .null and decoratedFromHead(parser, head_span, declaration)) return;
    try parser.reportBefore(from, head, modifiers_here, .{
        .code = 1184,
        .checker_grammar = true,
        .help = "Remove the modifier",
    });
}

/// `global` augmentations may only be nested directly in a file or in an ambient
/// module declaration. A module block decides that for its own statements, since
/// only the declaration around it knows whether it is an ambient module (TS2669),
/// and reports the missing `declare` with it (TS2670).
fn checkModuleBlockGlobals(
    parser: *Parser,
    block: ast.NodeIndex,
    ambient_external_module: bool,
) Error!void {
    // block 落在 `with` 的 body 里时 binder 不跑，TS2669 与 TS2670 都不报：tsc
    // 7.1.0-beta 对 `with (o) { namespace N { global {} } }` 只剩 1101
    if (skipsEarlyErrors(parser)) return;
    const ambient = parser.ts_context.ambient;
    for (parser.tree.extra(parser.tree.data(block).ts_module_block.body)) |statement| {
        const data = parser.tree.data(statement);
        const declaration = switch (exportedDeclaration(parser, data)) {
            .null => statement,
            else => |exported| exported,
        };
        if (declaration == .null) continue;
        const declared = parser.tree.data(declaration);
        if (declared != .ts_global_declaration) continue;
        const global = declared.ts_global_declaration;
        const name = parser.tree.span(global.id);
        if (!ambient_external_module) try parser.report(name, global_nesting, .{
            .code = codes.global_nesting,
        });
        if (!global.declare and !ambient) try parser.report(name, global_declare, .{
            .help = "Add 'declare' before the declaration",
            .code = codes.global_declare,
        });
    }
}

/// 顶层 `declare module "x" { }` 在带 import / export 的文件里是模块增强，不是 ambient
/// module 声明。tsc 因此对直接嵌在里面的 `global { }` 报 TS2669，对直接嵌在里面的
/// `module "y" { }` 报 TS2435；文件是不是模块只有整份文件读完后才知道，事实由
/// checker 提供（sourceType 只是解析目标，maat 对它一律传 module）。
///
/// 判定仍在这里：checker 只把事实交过来。
pub fn checkFilePlacement(
    tree: *ast.Tree,
    module_syntax: bool,
    late: *std.ArrayList(ast.Diagnostic),
) std.mem.Allocator.Error!void {
    const has_parse_error = for (tree.diagnostics.items) |diagnostic| {
        if (diagnostic.parse_error) break true;
    } else false;
    const program = tree.data(tree.root).program;
    for (tree.extra(program.body)) |statement| {
        const declaration = switch (tree.data(statement)) {
            .export_named_declaration => |named| named.declaration,
            .export_default_declaration => |default| default.declaration,
            else => statement,
        };
        if (declaration == .null) continue;
        switch (tree.data(declaration)) {
            // 顶层 `global` 块：脚本里没有外部模块可以增强（TS2669）；模块文件里它
            // 就是 augmentation，直接嵌在里面的带引号模块报 TS2435。
            .ts_global_declaration => |global| {
                if (!module_syntax) {
                    try addDiagnostic(tree, tree.span(global.id), global_nesting, codes.global_nesting);
                    continue;
                }
                if (global.body == .null) continue;
                if (!has_parse_error) try checkGlobalAugmentationExports(tree, global.body, late);
                for (tree.extra(tree.data(global.body).ts_module_block.body)) |child| {
                    const nested = switch (tree.data(child)) {
                        .export_named_declaration => |named| named.declaration,
                        else => child,
                    };
                    if (nested == .null or tree.data(nested) != .ts_module_declaration) continue;
                    const module = tree.data(nested).ts_module_declaration;
                    if (module.kind != .module or module.id == .null or
                        tree.data(module.id) != .string_literal) continue;
                    try addDiagnostic(
                        tree,
                        tree.span(module.id),
                        ambient_module_nesting,
                        codes.ambient_module_nesting,
                    );
                }
            },
            else => {},
        }
        const module = switch (tree.data(declaration)) {
            .ts_module_declaration => |module| module,
            else => continue,
        };
        if (module.kind != .module or module.id == .null or
            tree.data(module.id) != .string_literal or module.body == .null) continue;
        if (!module_syntax and (has_parse_error or (!module.declare and tree.lang != .dts))) continue;
        for (tree.extra(tree.data(module.body).ts_module_block.body)) |child| {
            // `export declare module "inner" { }` 仍在 block 里，`export` 只是修饰符
            const nested_declaration = switch (tree.data(child)) {
                .export_named_declaration => |named| named.declaration,
                else => child,
            };
            if (nested_declaration == .null) continue;
            if (!module_syntax) {
                const nested = tree.data(nested_declaration);
                if (nested == .ts_global_declaration and nested.ts_global_declaration.body != .null) {
                    try checkGlobalAugmentationExports(tree, nested.ts_global_declaration.body, late);
                }
                continue;
            }
            switch (tree.data(nested_declaration)) {
                .ts_global_declaration => |global| try addDiagnostic(
                    tree,
                    tree.span(global.id),
                    global_nesting,
                    codes.global_nesting,
                ),
                .ts_module_declaration => |nested| {
                    if (nested.kind != .module or nested.id == .null or
                        tree.data(nested.id) != .string_literal) continue;
                    try addDiagnostic(
                        tree,
                        tree.span(nested.id),
                        ambient_module_nesting,
                        codes.ambient_module_nesting,
                    );
                },
                else => {},
            }
        }
    }
}

/// 只有位置合法的 global 增强才检查块体；带引号的模块增强还需要程序层的合并事实。
fn checkGlobalAugmentationExports(
    tree: *ast.Tree,
    block: ast.NodeIndex,
    late: *std.ArrayList(ast.Diagnostic),
) std.mem.Allocator.Error!void {
    for (tree.extra(tree.data(block).ts_module_block.body)) |statement| {
        const forbidden = switch (tree.data(statement)) {
            .ts_export_assignment, .export_all_declaration => true,
            .export_named_declaration => |named| named.declaration == .null,
            .export_default_declaration => |default| tree.data(default.declaration).isExpression(),
            else => false,
        };
        if (!forbidden) continue;
        try late.append(tree.allocator(), .{
            .span = exportKeywordSpan(tree.span(statement)),
            .message = exports_in_augmentation,
            .code = codes.exports_in_augmentation,
            .checker_grammar = true,
        });
    }
}

fn addDiagnostic(
    tree: *ast.Tree,
    span: ast.Span,
    message: []const u8,
    code: u16,
) std.mem.Allocator.Error!void {
    try tree.addDiagnostic(.{
        .message = message,
        .span = span,
        .layer = .semantic,
        .code = code,
    });
}

/// A `declare` modifier, which tsc only accepts on a module element and reports as
/// TS1184 anywhere else. `abstract` is not one: tsc parses a nested `abstract class`
/// without a diagnostic, so it must not turn a declaration into a misplaced modifier.
pub fn hasDeclareModifier(data: ast.NodeData) bool {
    return switch (data) {
        .variable_declaration => |declaration| declaration.declare,
        .function => |function| function.declare,
        .class => |declaration| declaration.declare,
        .ts_type_alias_declaration => |declaration| declaration.declare,
        .ts_interface_declaration => |declaration| declaration.declare,
        .ts_enum_declaration => |declaration| declaration.declare,
        else => false,
    };
}

/// tsc exempts every declaration that already says `declare` or `export`, plus the
/// interfaces, type aliases, and imports that are ambient by themselves.
fn needsDeclareInDts(data: ast.NodeData) bool {
    return switch (data) {
        .variable_declaration => |declaration| !declaration.declare,
        .function => |function| !function.declare,
        .class => |declaration| !declaration.declare,
        .ts_enum_declaration => |declaration| !declaration.declare,
        .ts_module_declaration => |declaration| !declaration.declare,
        .ts_global_declaration => |declaration| !declaration.declare,
        else => false,
    };
}

/// TS1254：只有语法足以否定初值时才报。枚举成员的类型要由类型检查器判定。
pub fn isAmbientConstInitializer(tree: *const ast.Tree, expression: ast.NodeIndex) bool {
    return classifyAmbientConstInitializer(tree, expression) != .invalid;
}

const AmbientInitializer = enum { literal, invalid, not_modeled };

fn classifyAmbientConstInitializer(tree: *const ast.Tree, expression: ast.NodeIndex) AmbientInitializer {
    switch (tree.data(expression)) {
        .bigint_literal, .boolean_literal => return .literal,
        .identifier_reference => return .not_modeled,
        .unary_expression => |unary| {
            if (unary.operator == .negate and tree.data(unary.argument) == .bigint_literal) return .literal;
        },
        .member_expression => |member| {
            // tsc 对下标多查两个语法事实：键是字符串或数字字面量，接收者是实体名。
            if (member.computed and !isStringOrNumericInitializer(tree, member.property)) return .invalid;
            if (tree.data(member.property) == .private_identifier) return .invalid;
            var receiver = member.object;
            // 限定名可有任意多段，迭代检查，不递归。
            while (true) switch (tree.data(receiver)) {
                .identifier_reference => return .not_modeled,
                .member_expression => |segment| {
                    if (segment.computed or tree.data(segment.property) == .private_identifier) return .invalid;
                    receiver = segment.object;
                },
                else => return .invalid,
            };
        },
        else => {},
    }
    return if (isStringOrNumericInitializer(tree, expression)) .literal else .invalid;
}

fn isStringOrNumericInitializer(tree: *const ast.Tree, node: ast.NodeIndex) bool {
    return switch (tree.data(node)) {
        .numeric_literal, .string_literal => true,
        .template_literal => |literal| literal.expressions.len == 0,
        .unary_expression => |unary| unary.operator == .negate and tree.data(unary.argument) == .numeric_literal,
        else => false,
    };
}

/// 参数、变量或属性的类型注解从模式节点上取，`parsePatternTypeAnnotation` 把它挂在
/// 模式里面而不是包一层。
pub fn patternTypeAnnotation(data: ast.NodeData) ast.NodeIndex {
    return switch (data) {
        .binding_identifier => |id| id.type_annotation,
        .object_pattern => |pattern| pattern.type_annotation,
        .array_pattern => |pattern| pattern.type_annotation,
        .assignment_pattern => |pattern| pattern.type_annotation,
        else => .null,
    };
}

/// TS8010：tsc 在 JS 文件里也解析类型注解，再把「只有 TypeScript 才有」报在注解的
/// 类型部分上（不含冒号）。
pub fn reportNonTsTypeAnnotation(parser: *Parser, annotation: ast.NodeIndex) Error!void {
    if (annotation == .null or fileIsTs(parser)) return;
    const inner = switch (parser.tree.data(annotation)) {
        .ts_type_annotation => |value| value.type_annotation,
        else => annotation,
    };
    try parser.report(
        parser.tree.span(inner),
        non_ts_type_annotation,
        .{ .code = codes.type_annotation },
    );
}

/// TS8017：只有 TypeScript 才允许没有 body 的签名声明。`span` 覆盖整条签名（方法到
/// 分号，函数声明从 `declare` 起）。
pub fn reportNonTsSignature(parser: *Parser, span: ast.Span) Error!void {
    if (fileIsTs(parser)) return;
    try parser.report(span, non_ts_signature, .{ .code = codes.signature });
}

/// TS8012：JS 里参数位置上的修饰符只有这一个码，整段修饰符报一条。
pub fn reportNonTsParameterModifier(parser: *Parser, span: ast.Span) Error!void {
    if (fileIsTs(parser)) return;
    try parser.report(span, non_ts_parameter_modifier, .{ .code = codes.parameter_modifier });
}

/// TS8006 / TS8008：声明形态只有 TypeScript 才有，码随种类；限定名每一段各一条。
fn reportNonTsDeclaration(
    parser: *Parser,
    id: ast.NodeIndex,
    message: []const u8,
    code: u16,
) Error!void {
    if (fileIsTs(parser)) return;
    const stack = parser.list();
    defer stack.deinit();
    var current = id;
    while (parser.tree.data(current) == .ts_qualified_name) {
        const name = parser.tree.data(current).ts_qualified_name;
        try stack.append(name.right);
        current = name.left;
    }
    try parser.report(parser.tree.span(current), message, .{ .code = code });
    var index = stack.items().len;
    while (index > 0) : (index -= 1) {
        try parser.report(parser.tree.span(stack.items()[index - 1]), message, .{ .code = code });
    }
}

// caller already consumed `import`
//
// `statement_start` 是整条语句的起点：`export import type x = y` 里别名节点从 `import`
// 起，tsc 的 TS1392 却锚整条语句（`export` 也算）。
pub fn parseImportEqualsBody(
    parser: *Parser,
    start: u32,
    statement_start: u32,
    import_kind: ast.ImportOrExportKind,
    statement_diagnostics: ?usize,
) Error!?ast.NodeIndex {
    const id = try literals.parseBindingIdentifier(parser) orelse return null;
    if (!try parser.expect(
        .assign,
        "Expected '=' in the import alias declaration",
        "Write an import alias as 'import x = N.y' or 'import x = require(\"m\")'",
    )) return null;

    const module_reference = try parseModuleReference(parser) orelse return null;
    const end = try parser.eatSemicolon(parser.tree.span(module_reference).end) orelse return null;
    // `import type x = require("m")` is legal, an alias of a local entity has nothing type-only.
    // `.js` 里 tsc 只报 TS8002，不叠加这条 TS 专属规则。tsc 的 span 一直追到分号，
    // 缺分号时它连这条都不报（实测 7.1.0-beta），所以判定放在吃分号之后。
    if (fileIsTs(parser) and import_kind == .type and
        !skipsEarlyErrors(parser) and
        parser.tree.data(module_reference) != .ts_external_module_reference)
    {
        const reported = parser.diagnostics.items.len;
        try parser.report(
            .{ .start = statement_start, .end = end },
            "An import alias cannot use 'import type'",
            .{ .code = 1392, .checker_grammar = true, .help = "Remove 'type', or use 'import type x from \"m\"'" },
        );
        if (statement_diagnostics) |from| {
            try placeImportTypeAlias(parser, from, reported, .{ .start = statement_start, .end = end });
        }
    }
    return try parser.tree.addNode(.{ .ts_import_equals_declaration = .{
        .id = id,
        .module_reference = module_reference,
        .import_kind = import_kind,
    } }, .{ .start = start, .end = end });
}

/// tsc 的输出按位置排（`sortAndDeduplicateDiagnostics`）：TS1392 的 span 从语句起点
/// 起，起点更靠后的修饰符诊断（TS1029 / TS1038 / TS1079）因此排在它后面，
/// `declare import type x = y` 里起点相同、span 更短的 TS1079 却排在它前面。别名读完
/// 才报 1392，所以这里把它插回本语句那几条里位置正确的地方。
fn placeImportTypeAlias(
    parser: *Parser,
    from: usize,
    index: usize,
    span: ast.Span,
) Error!void {
    const tail = parser.diagnostics.items.len;
    if (tail <= from or index + 1 != tail) return;
    var at = from;
    while (at < index) : (at += 1) {
        const head = parser.diagnostics.items[at];
        if (head.span.start != span.start) {
            if (head.span.start > span.start) break;
            continue;
        }
        if (head.span.end > span.end) break;
    }
    if (at == index) return;
    const alias = parser.diagnostics.items[index];
    _ = parser.diagnostics.orderedRemove(index);
    try parser.diagnostics.insert(parser.allocator(), at, alias);
}

fn parseModuleReference(parser: *Parser) Error!?ast.NodeIndex {
    if (!parser.at(.require) or parser.peekAhead().tag != .left_paren) {
        const head = try literals.parseIdentifier(parser) orelse return null;
        return types.extendQualifiedName(parser, head);
    }

    const start = try parser.take(.require) orelse return null;
    _ = try parser.take(.left_paren) orelse return null;
    const expression = try literals.parseStringLiteral(parser) orelse return null;
    if (!try parser.expect(.right_paren, "Expected ')' to close the 'require' call", null)) {
        return null;
    }
    return try parser.finish(start, .{
        .ts_external_module_reference = .{ .expression = expression },
    });
}

/// 数字不是类型别名声明头；`type` 作为表达式读完，由语句收尾报告坏名字。
pub fn reportInvalidNumericTypeAliasName(parser: *Parser) Error!void {
    const token = parser.current_token;
    if (class.reportedHere(parser, token.span)) return;
    // 前导零的数值在 TS 里已经是一条词法禁则（TS1121 / TS1489），tsc 不再补别名这条
    if (token.isLegacyNumeric()) return;
    const name = try numericNameForDiagnostic(parser, token);
    try parser.report(token.span, try parser.fmt("Type alias name cannot be '{s}'.", .{name}), .{
        .code = 2457,
        .parse_error = true,
    });
}

fn numericNameForDiagnostic(parser: *Parser, token: Token) Error![]const u8 {
    if (token.tag == .bigint_literal) {
        const raw = token.text(parser.source);
        if (std.mem.indexOfScalar(u8, raw, '_') == null) return raw;
        const cleaned = try parser.allocator().alloc(u8, raw.len);
        var len: usize = 0;
        for (raw) |byte| {
            if (byte == '_') continue;
            cleaned[len] = byte;
            len += 1;
        }
        return cleaned[0..len];
    }
    const literal: ast.NumericLiteral = .{
        .kind = .fromToken(token.tag),
        .raw = parser.tree.sourceSlice(token.span.start, token.span.end),
    };
    const value = literal.value(&parser.tree);
    if (std.math.isInf(value)) return "Infinity";
    if (value == 0 or (value >= 1e-6 and value < 1e21)) return parser.fmt("{d}", .{value});
    const scientific = try parser.fmt("{e}", .{value});
    const exponent = std.mem.indexOfScalar(u8, scientific, 'e').? + 1;
    if (scientific[exponent] == '-' or scientific[exponent] == '+') return scientific;
    return parser.fmt("{s}+{s}", .{ scientific[0..exponent], scientific[exponent..] });
}

fn parseTypeAliasDeclaration(
    parser: *Parser,
    modifiers: Modifiers,
    start: u32,
) Error!?ast.NodeIndex {
    _ = try parser.take(.type) orelse return null;
    const id = try literals.parseBindingIdentifier(parser) orelse return null;
    try reportNonTsDeclaration(parser, id, non_ts_type_alias, codes.non_ts_type_alias);
    const type_parameters = try types.parseTypeParameters(parser);
    if (!try parser.expect(
        .assign,
        "Expected '=' in the type alias declaration",
        "Write a type alias as 'type Name = Type'",
    )) return null;

    const type_annotation = try types.parseTypeAliasBody(parser) orelse return null;
    const end = try parser.eatSemicolon(parser.tree.span(type_annotation).end) orelse return null;
    return try parser.tree.addNode(.{ .ts_type_alias_declaration = .{
        .id = id,
        .type_parameters = type_parameters,
        .type_annotation = type_annotation,
        .declare = modifiers.declare,
    } }, .{ .start = start, .end = end });
}

pub fn parseInterfaceDeclaration(
    parser: *Parser,
    modifiers: Modifiers,
    start: u32,
) Error!?ast.NodeIndex {
    _ = try parser.take(.interface) orelse return null;
    const id = try literals.parseBindingIdentifier(parser) orelse return null;
    try reportNonTsDeclaration(parser, id, non_ts_interface, codes.non_ts_interface);
    const type_parameters = try types.parseTypeParameters(parser);
    var heritage_end: HeritageIndexEnd = .{};
    var clause_rules: HeritageClauseRules = .{};
    const extends = try parseHeritageClauseEnding(
        parser,
        .extends,
        .ts_interface_heritage,
        &heritage_end,
        &clause_rules,
    ) orelse return null;
    try clause_rules.flush(parser, .extends);

    // tsc 的 `parseObjectTypeMembers` 不让声明消失：缺 body 时声明照样进树，只在挡路
    // 的标记上报一条期望。那个位置已经解释过（`[}` 的下标恢复停在这里）时不再叠一条，
    // 空 body 因此零宽。
    var body_start = parser.prev_token_end;
    var members = ast.IndexRange.empty;
    if (parser.at(.left_brace)) {
        body_start = parser.current_token.span.start;
        members = try types.parseObjectTypeMembers(parser) orelse return null;
    } else if (!chargedHere(heritage_end, parser.current_token.span)) try parser.reportExpected(
        "Expected '{' to start the interface body",
        .{ .help = "Write an interface body as '{ name: Type; }'" },
    );
    const body = try parser.finish(body_start, .{ .ts_interface_body = .{ .body = members } });

    return try parser.finish(start, .{ .ts_interface_declaration = .{
        .id = id,
        .type_parameters = type_parameters,
        .extends = extends,
        .body = body,
        .declare = modifiers.declare,
    } });
}

/// `end` 收下最后一段下标停下的位置；类与接口缺 body 的期望据此让位。
pub fn parseHeritageClause(
    parser: *Parser,
    comptime keyword: TokenTag,
    comptime tag: std.meta.Tag(ast.NodeData),
    end: ?*HeritageIndexEnd,
    rules: *HeritageClauseRules,
) Error!?ast.IndexRange {
    return parseHeritageClauseEnding(parser, keyword, tag, end, rules);
}

/// 子句自己的两条 checker 规则收集在这里，不在读列表时直接发：类的 heritage 是连续
/// 几条子句、由 tsc 的一条 `checkGrammarClassDeclarationHeritageClauses` 一并判，那条
/// 在子句级的 117x 上报出首条就返回，所以后面的 1009 / 1097 不再成立 —— 谁先成立谁报
/// 这件事只有调用方按源码顺序知道。接口只有一条子句，当场发（`flush`）。
pub const HeritageClauseRules = struct {
    /// 列表以逗号收尾时那个逗号（TS1009）
    trailing_comma: ?ast.Span = null,
    /// 列表为空时关键字结束处的位置，宽度为零（TS1097）
    list_empty: ?ast.Span = null,

    /// 子句独占一份判定时直接把收集到的规则发出去。
    pub fn flush(
        self: HeritageClauseRules,
        parser: *Parser,
        comptime keyword: TokenTag,
    ) Error!void {
        if (self.list_empty) |at| try reportHeritageListEmpty(parser, at, keyword);
        if (self.trailing_comma) |comma| try reportHeritageTrailingComma(parser, comma);
    }
};

/// 下标没能自己收尾时停在哪：`]` 的期望报在那个标记上（`}` / EOF 处是 TS1109），
/// 缺 body 的期望据此让位。空表示下标正常收在 `]` 上。
pub const HeritageIndexEnd = struct {
    charged: ?ast.Span = null,
};

/// `end` 收下最后一段下标停下的位置；类那边只读子句本身。
fn parseHeritageClauseEnding(
    parser: *Parser,
    comptime keyword: TokenTag,
    comptime tag: std.meta.Tag(ast.NodeData),
    end: ?*HeritageIndexEnd,
    rules: *HeritageClauseRules,
) Error!?ast.IndexRange {
    if (!(try parser.eat(keyword) orelse return null)) return .empty;

    var ending: HeritageIndexEnd = .{};
    // 空子句（`implements extends Base`、`implements {}`）：列表是空的，tsc 的 checker
    // 报 TS1097，后面的标记留给外层读下一条子句（`extends` 那里的 TS1173 由此成立）
    if (!isStartOfHeritageItem(parser)) {
        rules.list_empty = .{ .start = parser.prev_token_end, .end = parser.prev_token_end };
        if (end) |out| out.* = ending;
        return .empty;
    }
    const list = parser.list();
    defer list.deinit();
    while (true) {
        const element = try parseHeritage(parser, tag, &ending) orelse return null;
        try list.append(element);
        const comma = parser.current_token.span;
        if (!(try parser.eat(.comma) orelse return null)) break;
        // 逗号后面没有子句项：tsc 记成尾逗号，checker 报锚在逗号上的 TS1009
        if (!isStartOfHeritageItem(parser)) {
            rules.trailing_comma = comma;
            break;
        }
    }
    if (end) |out| out.* = ending;
    return try list.finish();
}

/// 子句项能不能从这里起：tsc 的 `isListElement` 要 `isStartOfLeftHandSideExpression`
/// 且不是 `extends` / `implements`；`{` 按 `isValidHeritageClauseObjectLiteral` 前看，
/// `{}` 后面还是句法边界时不算一项（`implements I, {}` 的逗号因此是尾逗号）。
/// 类的 `extends` / `implements` 与接口扩展共用这一条：元素位都是表达式位，`/` 与 `/=`
/// 从这里直接起正则，`<` 起类型断言或 JSX（由共享表达式入口报出/恢复）。
pub fn isStartOfHeritageItem(parser: *Parser) bool {
    return switch (parser.current_token.tag) {
        .left_brace => blk: {
            var peek = parser.beginPeek();
            defer peek.end();
            if (peek.next().tag != .right_brace) break :blk true;
            break :blk switch (peek.next().tag) {
                .comma, .left_brace, .extends, .implements => true,
                else => false,
            };
        },
        .extends, .implements, .right_brace, .eof, .semicolon, .comma => false,
        .left_paren,
        .left_bracket,
        .this,
        .super,
        .new,
        .class,
        .function,
        .import,
        .null_literal,
        .true,
        .false,
        .at,
        .string_literal,
        .no_substitution_template,
        .template_head,
        .regex_literal,
        .slash,
        .slash_assign,
        .less_than,
        => true,
        else => parser.current_token.tag.isNumericLiteral() or
            (parser.current_token.tag.isIdentifierLike() and
                !parser.current_token.tag.isUnconditionallyReserved()),
    };
}

/// TS1097：子句列表是空的。tsc 把这条锚在关键字后面那个位置上，宽度为零。
fn reportHeritageListEmpty(parser: *Parser, at: ast.Span, comptime keyword: TokenTag) Error!void {
    if (skipsEarlyErrors(parser)) return;
    try parser.report(at, try parser.fmt(
        "'{s}' list cannot be empty.",
        .{@tagName(keyword)},
    ), .{ .code = codes.heritage_list_empty, .checker_grammar = true, .layer = .semantic });
}

/// TS1009：列表以逗号收尾。tsc 锚在那个逗号上。
fn reportHeritageTrailingComma(parser: *Parser, comma: ast.Span) Error!void {
    if (skipsEarlyErrors(parser)) return;
    try parser.report(comma, trailing_comma, .{
        .code = codes.trailing_comma,
        .checker_grammar = true,
        .layer = .semantic,
    });
}

fn parseHeritage(
    parser: *Parser,
    comptime tag: std.meta.Tag(ast.NodeData),
    end: *HeritageIndexEnd,
) Error!?ast.NodeIndex {
    var misplaced = false;
    var expression = try parseHeritageExpression(parser, &misplaced) orelse return null;
    const expression_start = parser.tree.span(expression).start;
    // tsc 把整条 postfix 链读进 heritage 表达式，再由 checker 报 TS2499 / TS2500：
    // `ns.A[0].X`、`?.[0]`、`[0, 1]`、调用都算。停在半截会拿解析错误顶掉整段判定，
    // 所以这里读完链，最后按整段表达式报一次。
    while (true) {
        switch (parser.current_token.tag) {
            .dot => {
                try parser.advance() orelse return null;
                if (!parser.current_token.tag.isIdentifierLike()) return parser.failExpected(
                    "Expected an identifier",
                    .{ .help = "Identifiers start with a letter, '_', or '$'" },
                );
                _ = try literals.parseIdentifierName(parser) orelse return null;
                misplaced = true;
            },
            .optional_chaining => {
                try parser.advance() orelse return null;
                if (parser.at(.left_bracket)) {
                    end.* = try parseHeritageIndex(parser);
                    misplaced = true;
                } else if (parser.at(.left_paren)) {
                    try skipParenthesized(parser);
                    misplaced = true;
                } else {
                    const property = try literals.parseIdentifierName(parser) orelse return null;
                    expression = try parser.tree.addNode(
                        .{ .member_expression = .{
                            .object = expression,
                            .property = property,
                            .computed = false,
                            .optional = true,
                        } },
                        .{ .start = expression_start, .end = parser.tree.span(property).end },
                    );
                    misplaced = true;
                }
            },
            .left_bracket => {
                end.* = try parseHeritageIndex(parser);
                misplaced = true;
            },
            .left_paren => {
                try skipParenthesized(parser);
                misplaced = true;
            },
            .logical_not => {
                // 非空断言让表达式不再是名字链（`A!` / `A!.B`）
                if (!parser.tree.isTs() or parser.current_token.hasLineTerminatorBefore()) break;
                try parser.advance() orelse return null;
                misplaced = true;
            },
            .less_than, .left_shift => {
                // 类型实参后接调用或标签模板时表达式是调用/标签模板；
                // 其余情况 `<` 留给 `parseTypeArguments` 读 heritage 的类型实参
                if (!parser.tree.isTs()) break;
                const cp = parser.checkpoint();
                const type_arguments = try ts_expressions.tryParseTypeArgumentsInExpression(parser, false);
                if (type_arguments == .null) break;
                switch (parser.current_token.tag) {
                    .left_paren => expression = try expressions.parseCallExpression(
                        parser,
                        expression,
                        false,
                        type_arguments,
                    ) orelse return null,
                    .template_head, .no_substitution_template => expression =
                        try expressions.parseTaggedTemplateExpression(
                            parser,
                            expression,
                            type_arguments,
                        ) orelse return null,
                    else => {
                        parser.rewind(cp);
                        break;
                    },
                }
                misplaced = true;
            },
            .template_head, .no_substitution_template => {
                // 标签模板表达式不是名字链
                expression = try expressions.parseTaggedTemplateExpression(
                    parser,
                    expression,
                    .null,
                ) orelse return null;
                misplaced = true;
            },
            else => break,
        }
    }
    // tsc 的 binder 不进入 `with` 的 body，接口与实现子句的判定在那里一条都不报；
    // `.js` 里也一样：那边整个 heritage 类型不判（实测只有 TS8005 / TS8006）
    if (misplaced and fileIsTs(parser) and !skipsEarlyErrors(parser)) try parser.report(
        .{ .start = expression_start, .end = parser.prev_token_end },
        if (tag == .ts_interface_heritage)
            "An interface can only extend an identifier/qualified-name with optional type arguments."
        else
            "A class can only implement an identifier/qualified-name with optional type arguments.",
        .{
            .code = if (tag == .ts_interface_heritage)
                codes.heritage_expression
            else
                codes.heritage_implements,
            .help = "Use a plain name, optionally qualified and with type arguments",
        },
    );
    const type_arguments = try types.parseTypeArguments(parser);
    return try parser.finishAt(
        expression_start,
        if (type_arguments != .null) type_arguments else expression,
        @unionInit(ast.NodeData, @tagName(tag), .{
            .expression = expression,
            .type_arguments = type_arguments,
        }),
    );
}

/// `ns.A[0]` / `ns.A[0, 1]`：下标是完整表达式，逗号也是表达式的一部分。
///
/// 缺参数时 tsc 报自己的码并把 `]` 收进整段 heritage 表达式，好让 2499 / 2500 的
/// span 盖住它：空下标（`ns.A[]`）是零宽的 TS1011，逗号两侧缺参数是 TS1109。解析器
/// 自己那条通用错误在这里让位——同一个位置只能有一种说法。
///
/// `[}` 与 `[` 后面直接 EOF 是另一回事：`}` 属于外层容器、EOF 后面没有标记可吃，tsc
/// 在这两处都停在报错的标记上，`]` 的期望让位给它，后面的声明因此照常解析。只有能
/// 当噪声丢掉的标记才吃掉继续找参数。
fn parseHeritageIndex(parser: *Parser) Error!HeritageIndexEnd {
    std.debug.assert(parser.at(.left_bracket));
    try parser.advance() orelse return .{};
    var count: u32 = 0;
    var after_comma = false;
    // 下标已经在下标内部收尾（`]` 自己出错、`}` 或 EOF 处停下）：外层不再期望 `]`
    var closed = false;
    while (true) {
        if (parser.at(.right_bracket)) {
            if (after_comma) {
                try parser.report(parser.current_token.span, expression_expected, .{
                    .code = codes.expression_expected,
                    .parse_error = true,
                });
            } else if (count == 0) {
                const start = parser.current_token.span.start;
                try parser.report(.{ .start = start, .end = start }, heritage_index_missing, .{
                    .code = codes.heritage_index_missing,
                    .parse_error = true,
                    .help = "Write an index expression between the brackets",
                });
            }
            break;
        }
        after_comma = false;
        const before = parser.diagnostics.items.len;
        if (parser.at(.comma) or try expressions.parseAssignment(parser) == null) {
            parser.diagnostics.shrinkRetainingCapacity(before);
            // 没解析出参数：锚在挡路的那个标记上，吃掉它继续
            const token = parser.current_token;
            try parser.report(token.span, expression_expected, .{ .code = codes.expression_expected, .parse_error = true });
            // `}` 与 EOF 都留给外层：再往下读只会把下一条声明当下标吃掉
            if (token.tag == .right_brace or token.tag == .eof) {
                return .{ .charged = token.span };
            }
            try parser.advance() orelse return .{};
            count += 1;
            // `]` 自己当了出错的那个标记，下标就到此为止
            if (token.tag == .right_bracket) {
                closed = true;
                break;
            }
            // 逗号本身就是分隔符：后面还缺一个参数
            after_comma = token.tag == .comma;
            continue;
        }
        count += 1;
        if (try parser.eat(.comma) orelse return .{}) {
            after_comma = true;
            continue;
        }
        break;
    }
    if (closed) return .{};
    if (!parser.at(.right_bracket)) {
        const span = parser.current_token.span;
        try parser.reportExpected(
            "Expected ']' to close the index access",
            .{ .help = "Check that every '[' in the heritage name has a matching ']'" },
        );
        return .{ .charged = span };
    }
    _ = try parser.take(.right_bracket) orelse return .{};
    return .{};
}

/// Consumes a parenthesized run (recovery for `extends color()`): the clause only
/// needs to keep the heritage entry and move past the call.
fn skipParenthesized(parser: *Parser) Error!void {
    std.debug.assert(parser.at(.left_paren));
    var depth: usize = 0;
    while (true) {
        switch (parser.current_token.tag) {
            .eof => return,
            .left_paren => depth += 1,
            .right_paren => depth -= 1,
            else => {},
        }
        try parser.advance() orelse return;
        if (depth == 0) return;
    }
}

/// heritage 子句条目位的表达式：`extends` 与 `implements` / 接口扩展读同一份。
///
/// `super` 在这里是唯一「关键字本身是表达式头、但整条表达式要求后缀」的标记：共享的表达式
/// 入口读到 `super` 后没看见 `(` / `.` / `[` 就报那条规则并返回 null，而 tsc 的树上留在
/// 那里的是 `super` 节点本身。节点丢了，整条子句跟着读不成，类会从树上消失——
/// `class C implements super {}` 连第二个 `C` 的重名诊断都报不出来。判定仍在共享入口，
/// 这里只把它本来就会建的那个节点补回来。
pub fn parseHeritageEntryExpression(parser: *Parser) Error!?ast.NodeIndex {
    const tag = parser.current_token.tag;
    const span = parser.current_token.span;
    // 缺后缀这个事实要在共享入口消费 `super` 之前取：后缀存在但读不成时整条表达式
    // 失败，不能补节点——补出来的 `super` 会让类停在空 body 上，后面的声明被提到
    // 顶层（`class C implements super({}\nlet C;` 的伪重名）。
    const missing_suffix = tag == .super and !expressions.hasSuperSuffix(parser.peekAhead().tag);
    return try expressions.parseLeftHandSideExpression(parser, .extends_clause) orelse {
        if (!missing_suffix) return null;
        return try parser.tree.addNode(.{ .super = .{} }, span);
    };
}

/// heritage 子句的条目位是**表达式位**：tsc 的 `parseExpressionWithTypeArguments` 从
/// `parseLeftHandSideExpressionOrHigher` 起读，`null` / `this` / `new A()` 这些标记在这里
/// 首先是表达式，不是「被误用作名字的保留字」——把它们交给标识符解析会报出一条 tsc 没有
/// 的解析错误，整份文件的 checker grammar 规则（TS1174 / TS2499 / TS2500）跟着一起让位。
/// 读出来的东西是不是名字由调用方按节点形状判。
fn parseHeritageExpression(parser: *Parser, misplaced: *bool) Error!?ast.NodeIndex {
    const tag = parser.current_token.tag;
    if (tag == .left_paren) {
        // `extends (typeof A)`: parse the parenthesized expression; the caller
        // reports the placement (TS2499).
        misplaced.* = true;
        return try expressions.parseAssignment(parser);
    }
    // 只有能当名字读的标记走标识符解析（`yield` / `await` 这类 contextual keyword 也算，
    // 它们的保留字判定另有规则）；其余表达式形态整段按表达式读
    if (!tag.isIdentifierLike() or tag.isUnconditionallyReserved()) {
        // tsc 的 heritage 元素起点不含 `<`：`.tsx` 里读到的 JSX 是 extends 的恢复形状，
        // 不按名字之外的表达式判 2499 / 2500
        misplaced.* = tag != .less_than;
        return parseHeritageEntryExpression(parser);
    }
    var expression = try literals.parseIdentifier(parser) orelse return null;

    while (try parser.eat(.dot) orelse return null) {
        if (!parser.current_token.tag.isIdentifierLike()) return parser.failExpected(
            "Expected an identifier",
            .{ .help = "Identifiers start with a letter, '_', or '$'" },
        );
        const property = try literals.parseIdentifierName(parser) orelse return null;
        expression = try parser.finishAt(parser.tree.span(expression).start, property, .{
            .member_expression = .{
                .object = expression,
                .property = property,
                .computed = false,
                .optional = false,
            },
        });
    }
    return expression;
}

fn parseEnumDeclaration(parser: *Parser, modifiers: Modifiers, start: u32) Error!?ast.NodeIndex {
    _ = try parser.take(.@"enum") orelse return null;
    const missing_name = fileIsTs(parser) and !parser.current_token.tag.isIdentifierLike();
    const id = if (missing_name) blk: {
        try parser.report(parser.current_token.span, "Identifier expected.", .{ .code = 1003, .parse_error = true });
        // enum 的名字是必需子节点；tsc 也保留零宽的空标识符。
        const end = parser.prev_token_end;
        break :blk try parser.tree.addNode(.{ .binding_identifier = .{} }, .{ .start = end, .end = end });
    } else try literals.parseBindingIdentifier(parser) orelse return null;
    try reportNonTsDeclaration(parser, id, non_ts_enum, codes.non_ts_interface);

    var body_start = parser.prev_token_end;
    var member_nodes: ast.IndexRange = .empty;
    if (parser.at(.left_brace)) {
        body_start = try parser.take(.left_brace) orelse return null;
        const members = parser.list();
        defer members.deinit();
        try members.parseSeparated(.right_brace, parseEnumMember, .{}) orelse return null;
        if (!try parser.expect(
            .right_brace,
            "Expected '}' to close the enum body",
            "Check that every '{' in the enum has a matching '}'",
        )) return null;
        member_nodes = try members.finish();
    } else if (!missing_name) {
        if (!fileIsTs(parser) or !parser.current_token.tag.isNumericLiteral()) {
            return parser.failExpected("Expected '{' to start the enum body", .{
                .help = "Write an enum body as '{ A, B = 1 }'",
            });
        }
        try parser.report(parser.current_token.span, "'{' expected.", .{ .code = 1005, .parse_error = true });
    }
    // 缺名时已在挡路的标记上报过错；无左括号就保留空枚举，把标记留给下一条语句。
    const body = try parser.finish(body_start, .{ .ts_enum_body = .{ .members = member_nodes } });

    return try parser.finish(start, .{ .ts_enum_declaration = .{
        .id = id,
        .body = body,
        .is_const = modifiers.is_const,
        .declare = modifiers.declare,
    } });
}

fn parseEnumMember(parser: *Parser) Error!?ast.NodeIndex {
    const start = parser.current_token.span.start;
    const id, const computed = try parseEnumMemberName(parser) orelse return null;

    var end = parser.prev_token_end;
    var initializer: ast.NodeIndex = .null;
    if (try parser.eat(.assign) orelse return null) {
        initializer = try expressions.parseAssignment(parser) orelse return null;
        end = parser.tree.span(initializer).end;
    }
    return try parser.tree.addNode(
        .{ .ts_enum_member = .{ .id = id, .initializer = initializer, .computed = computed } },
        .{ .start = start, .end = end },
    );
}

fn parseEnumMemberName(parser: *Parser) Error!?struct { ast.NodeIndex, bool } {
    const token = parser.current_token;
    switch (token.tag) {
        .left_bracket => {
            try parser.advance() orelse return null;
            const parenthesized = parser.at(.left_paren);
            const inner = try expressions.parseAssignment(parser) orelse return null;
            if (!try parser.expect(
                .right_bracket,
                "Expected ']' to close the enum member name",
                "Check that every '[' in the member name has a matching ']'",
            )) return null;

            const span: ast.Span = .{ .start = token.span.start, .end = parser.prev_token_end };
            switch (enumMemberNameKind(&parser.tree, inner, parenthesized)) {
                .name => {},
                .numeric => try reportEnumMemberNumericName(parser, span),
                .computed => try parser.report(
                    span,
                    "Computed property names are not allowed in enums.",
                    .{ .help = "Name the member with an identifier or a string literal" },
                ),
            }
            return .{ inner, true };
        },
        .string_literal => {
            const id = try literals.parseStringLiteral(parser) orelse return null;
            const name = parser.tree.string(parser.tree.data(id).string_literal.value);
            if (spec.number.isCanonicalString(name)) {
                try reportEnumMemberNumericName(parser, token.span);
            }
            return .{ id, false };
        },
        .no_substitution_template => {
            const id = try literals.parseNoSubstitutionTemplate(parser, false) orelse return null;
            try parser.report(
                token.span,
                "An enum member cannot be named with a template literal",
                .{ .help = "Use a string literal instead", .parse_error = true },
            );
            return .{ id, false };
        },
        else => {
            if (token.tag.isIdentifierLike()) {
                return .{ try literals.parseIdentifierName(parser) orelse return null, false };
            }
            if (token.tag == .private_identifier) {
                // tsc keeps the private name and reports TS18024, so the enum body and
                // every later statement still parse (issue #9). `with` 的 body 里
                // binder 不跑，TS18024 在那里不报（tsc 7.1.0-beta 实测：script、
                // module、嵌套 with、函数体、block 都只剩 1101）。`.js` / `.jsx` 里
                // enum 本身就报 TS8006，tsc 的 CLI 在那里从不发 18024（`declare enum`
                // 与 `// @ts-check` 都一样），所以这条 TS 专属规则也按语言让位
                const id = try literals.parsePrivateIdentifier(parser) orelse return null;
                if (fileIsTs(parser) and !skipsEarlyErrors(parser)) try parser.report(
                    parser.tree.span(id),
                    "An enum member cannot be named with a private identifier.",
                    .{
                        .help = "Name the member with an identifier or a string literal",
                        .code = codes.enum_member_private_name,
                    },
                );
                return .{ id, false };
            }
            if (token.tag.isNumericLiteral()) {
                try reportEnumMemberNumericName(parser, token.span);
            } else {
                try parser.reportExpected("Expected an enum member", .{
                    .help = "Name the member with an identifier or a string literal",
                });
            }
            return null;
        },
    }
}

fn enumMemberNameKind(
    tree: *const ast.Tree,
    expression: ast.NodeIndex,
    parenthesized: bool,
) enum { name, numeric, computed } {
    if (parenthesized) return .computed;
    if (spec.static_semantics.stringLiteralLike(tree, expression)) |name| {
        return if (spec.number.isCanonicalString(tree.string(name))) .numeric else .name;
    }
    return switch (tree.data(expression)) {
        .numeric_literal => |literal| if (std.math.isFinite(literal.value(tree)))
            .numeric
        else
            .name,
        else => .computed,
    };
}

fn reportEnumMemberNumericName(parser: *Parser, span: ast.Span) Error!void {
    try parser.report(span, "An enum member cannot have a numeric name.", .{
        .help = "Name the member with an identifier or a non-numeric string",
    });
}

fn parseModuleDeclaration(
    parser: *Parser,
    modifiers: Modifiers,
    start: u32,
    placement: Placement,
) Error!?ast.NodeIndex {
    const kind: ast.TSModuleDeclarationKind = if (parser.at(.module)) .module else .namespace;
    try parser.advance() orelse return null;

    const id = if (kind == .module and parser.at(.string_literal))
        try literals.parseStringLiteral(parser) orelse return null
    else name: {
        const head = try literals.parseBindingIdentifier(parser) orelse return null;
        break :name try types.extendQualifiedName(parser, head) orelse return null;
    };
    if (parser.tree.data(id) != .string_literal) {
        try reportNonTsDeclaration(
            parser,
            id,
            if (kind == .module) non_ts_module else non_ts_namespace,
            codes.non_ts_interface,
        );
    }
    // tsc 停在这条声明的位置错误上，错位的 `module` 不再报 TS1540；JS 文件里 tsc 只报
    // TS8006，没有这条建议
    if (kind == .module and parser.tree.data(id) != .string_literal and
        placement != .nested and fileIsTs(parser))
    {
        try reportModuleKeywordName(parser, id);
    }
    // TS1035: a quoted name says the declaration is an ambient module, so only an
    // ambient one may use it. tsc stops at a placement error, which the rule below
    // reports as TS1234 for a nested statement. tsc 的 checker 不进入 `with` 的 body，
    // 那里没有这条发射点（同位置的 TS2435 也让它闭嘴）。
    if (kind == .module and parser.tree.data(id) == .string_literal and
        !parser.ts_context.ambient and placement != .nested and fileIsTs(parser) and
        !skipsEarlyErrors(parser))
    {
        try parser.report(parser.tree.span(id), quoted_module_name, .{
            .code = codes.quoted_module_name,
            .checker_grammar = true,
            .help = "Add 'declare' before the declaration, or name it with an identifier",
        });
    }
    // TS2435: an ambient module declaration belongs at the top level of a file, and
    // a string-named module inside a module block breaks that whether or not the
    // block is ambient. The module name is the anchor, since `module` also names
    // the namespaces that may nest.
    //
    // tsc reads a module declaration directly inside the top level ambient module
    // declaration of a script file as a module augmentation, and an augmentation
    // may nest.
    if (placement == .module_block and !parser.ts_context.augmentation_block and
        !skipsEarlyErrors(parser) and
        kind == .module and parser.tree.data(id) == .string_literal)
    {
        try parser.report(parser.tree.span(id), ambient_module_nesting, .{
            .code = codes.ambient_module_nesting,
        });
    }
    // 顶层的 `declare module "x"` 是 ambient module 声明还是模块增强，只有整份文件读完后
    // 才知道（见 checkFilePlacement）：这里先按 ambient module 声明解析它的 block。
    const quoted = parser.tree.data(id) == .string_literal;
    const augmentation_block = placement == .file and kind == .module and quoted;
    // 块体的诊断从这里开始进表：checkModuleBlockExports 的游标也从这里起
    const body_diagnostics = parser.diagnostics.items.len;
    const body: ast.NodeIndex = if (parser.at(.left_brace))
        try parseModuleBlock(parser, augmentation_block, !quoted) orelse return null
    else
        .null;

    const data: ast.NodeData = .{ .ts_module_declaration = .{
        .id = id,
        .body = body,
        .kind = kind,
        .declare = modifiers.declare,
    } };
    if (body != .null) {
        // 带引号的模块名只有在真的 ambient 上下文里才是 ambient module 声明：没有
        // `declare` 的 `module "m"` 已经报了 TS1035，tsc 不再按模块 block 判它的
        // export，block 里只剩 parser 自己的 TS1316 照报。
        const ambient_module = quoted and (modifiers.declare or parser.ts_context.ambient);
        try checkModuleBlockExports(
            parser,
            body,
            if (!quoted) .namespace else if (ambient_module) .ambient_module else .bare,
            body_diagnostics,
        );
        // 只有「文件顶层、且确实是 ambient module 声明」的 block 才是 global augmentation
        // 的合法容器；嵌套位置与模块增强都要报 TS2669（增强那半在 checkFilePlacement）。
        try checkModuleBlockGlobals(
            parser,
            body,
            placement == .file and kind == .module and
                parser.tree.data(id) == .string_literal,
        );
        return try parser.finish(start, data);
    }

    // only an ambient `declare module "m"` may omit its body
    if (parser.tree.data(id) != .string_literal) try parser.report(
        .{ .start = start, .end = parser.tree.span(id).end },
        switch (kind) {
            .namespace => "A namespace declaration requires a body",
            .module => "A module declaration requires a body",
        },
        .{ .help = "Add a body after the name, such as '{}'", .parse_error = true },
    );
    return parser.finishStatement(start, data);
}

fn parseGlobalDeclaration(
    parser: *Parser,
    modifiers: Modifiers,
    start: u32,
    placement: Placement,
) Error!?ast.NodeIndex {
    const id = try literals.parseIdentifierName(parser) orelse return null;
    // a global augmentation is an ambient module declaration too, so its block
    // exempts a nested module declaration the same way at the top level of a script
    // 顶层 global 块在解析阶段按 ambient module 的形状读：文件是不是模块只有整份文件
    // 读完才知道，嵌套的带引号模块那条由 checkFilePlacement 补。
    const body_diagnostics = parser.diagnostics.items.len;
    const body = try parseModuleBlock(parser, placement == .file, false) orelse return null;
    try checkModuleBlockExports(parser, body, .ambient_module, body_diagnostics);
    // 直接嵌套的 global 块不合法（TS2669），与其父块是不是相同的形状无关
    try checkModuleBlockGlobals(parser, body, false);
    return try parser.finish(start, .{
        .ts_global_declaration = .{ .id = id, .body = body, .declare = modifiers.declare },
    });
}

fn parseModuleBlock(
    parser: *Parser,
    augmentation_block: bool,
    namespace_block: bool,
) Error!?ast.NodeIndex {
    const start = try parser.take(.left_brace) orelse return null;
    const saved_augmentation = parser.ts_context.augmentation_block;
    defer parser.ts_context.augmentation_block = saved_augmentation;
    parser.ts_context.augmentation_block = augmentation_block;
    const saved_namespace = parser.ts_context.namespace_block;
    defer parser.ts_context.namespace_block = saved_namespace;
    parser.ts_context.namespace_block = namespace_block;
    const body = try parser.parseBody(.right_brace, .module_block);
    if (!try parser.expect(
        .right_brace,
        "Expected '}' to close the module body",
        "Check that every '{' in the module has a matching '}'",
    )) return null;
    return try parser.finish(start, .{ .ts_module_block = .{ .body = body } });
}
