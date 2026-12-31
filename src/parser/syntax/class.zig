const std = @import("std");
const ast = @import("../ast.zig");
const Parser = @import("../parser.zig").Parser;
const Error = @import("../parser.zig").Error;
const Token = @import("../token.zig").Token;
const TokenTag = @import("../token.zig").TokenTag;
const lexer = @import("../lexer.zig");
const PrefixEvent = @import("../parser.zig").PrefixEvent;
const PrefixEvents = std.ArrayList(PrefixEvent);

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
};

pub fn parseDecorators(parser: *Parser, leading: ast.IndexRange) Error!?ast.IndexRange {
    const decorators = parser.list();
    defer decorators.deinit();
    if (!try parseDecoratorsInto(parser, decorators, leading)) return null;
    return try decorators.finish();
}

/// Appends parsed decorators to an existing prefix list instead of materializing
/// a temporary extra range. The caller owns the list and its lifetime.
pub fn parseDecoratorsInto(
    parser: *Parser,
    decorators: Parser.List,
    leading: ast.IndexRange,
) Error!bool {
    for (parser.tree.extra(leading)) |decorator| try decorators.append(decorator);

    while (parser.at(.at)) {
        const start = try parser.take(.at) orelse return false;
        const expression = try expressions.parseLeftHandSideExpression(parser, .decorator) orelse
            return false;
        const decorator = try parser.finishAt(start, expression, .{
            .decorator = .{ .expression = expression },
        });
        try decorators.append(decorator);
    }
    return true;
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
    const is_ts = parser.tree.isTs();

    var is_abstract = options.is_abstract;
    var is_declare = options.is_declare;
    if (is_ts and !options.is_expression and isClassModifiersNext(parser)) {
        while (!parser.at(.class)) {
            std.debug.assert(parser.at(.abstract) or parser.at(.declare));
            if (parser.at(.abstract)) is_abstract = true else is_declare = true;
            try parser.advance() orelse return null;
        }
    }

    const saved_ambient = parser.ts_context.ambient;
    defer parser.ts_context.ambient = saved_ambient;
    if (is_declare) parser.ts_context.ambient = true;

    if (!try parser.expect(.class, "Expected 'class'", null)) return null;

    const class_type: ast.ClassType = if (options.is_expression and !options.is_default_export)
        .class_expression
    else
        .class_declaration;

    const name_slot_empty = !canStartClassName(parser);
    const id: ast.NodeIndex = if (name_slot_empty)
        .null
    else
        try literals.parseBindingIdentifier(parser) orelse .null;

    if (id == .null and !options.is_expression and !options.is_default_export) {
        // 普通类声明缺名：名字位为空且后随仍是类名后合法的类头（TS 类型参数、
        // extends、implements 子句）或类体时，报缺名错误并保住类声明、类体与
        // 子句；id 保持已有的空值、不创建名字绑定。名字解析失败、非法名字、
        // 括号名字与 JS 泛型头等其余形态维持原失败路径，不为单个形态造恢复树。
        // 表达式与默认导出的合法匿名类不经此路径；`class implements {}` 的
        // implements 后随非标识符，是类名，走名字路径
        try parser.report(
            parser.current_token.span,
            "A class declaration without the 'default' modifier must have a name",
            .{ .help = "Add a name after 'class'" },
        );
        const class_head_next = parser.at(.left_brace) or parser.at(.extends) or
            (is_ts and (parser.at(.implements) or ts.isAngleOpen(parser.current_token.tag)));
        if (!name_slot_empty or !class_head_next) return null;
    }

    const type_parameters: ast.NodeIndex = if (is_ts) try ts.parseTypeParameters(parser) else .null;

    // `extends Base<T> {` rewinds the instantiation expression and leaves `<T>` here
    var super_class: ast.NodeIndex = .null;
    var super_type_arguments: ast.NodeIndex = .null;

    if (try parser.eat(.extends) orelse return null) {
        super_class = try expressions.parseLeftHandSideExpression(parser, .extends_clause) orelse
            return null;

        if (is_ts) switch (parser.tree.data(super_class)) {
            .ts_instantiation_expression => |inst| {
                super_class = inst.expression;
                super_type_arguments = inst.type_arguments;
            },
            else => if (ts.isAngleOpen(parser.current_token.tag)) {
                super_type_arguments = try ts.parseTypeArguments(parser);
            },
        };
    }

    const implements: ast.IndexRange = if (is_ts)
        try ts_decl.parseHeritageClause(parser, .implements, .ts_class_implements) orelse
            return null
    else
        .empty;

    const body = try parseClassBody(parser) orelse return null;

    return try parser.finish(start, .{ .class = .{
        .type = class_type,
        .decorator_or_modifiers = options.decorators,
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

/// Cold both-sided-export helper: collect the TS abstract/declare words that
/// the normal parseClass will consume, as Modifier nodes in the cold prefix
/// list, without advancing or re-parsing them.
pub fn precollectClassHeaderModifiers(parser: *Parser, list: Parser.List) Error!void {
    std.debug.assert(parser.tree.isTs());
    var peek = parser.beginPeek();
    defer peek.end();
    var token = parser.current_token;
    while (token.tag != .class) {
        std.debug.assert(token.tag == .abstract or token.tag == .declare);
        try appendConsumedModifier(parser, list, token);
        token = peek.next();
    }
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

inline fn canStartClassName(parser: *Parser) bool {
    const tag = parser.current_token.tag;
    if (!tag.isIdentifierLike() or tag == .extends) return false;
    if (parser.tree.isTs() and tag == .implements) {
        return !parser.peekAhead().tag.isIdentifierLike();
    }
    return true;
}

fn parseClassBody(parser: *Parser) Error!?ast.NodeIndex {
    const start = parser.current_token.span.start;
    if (!try parser.expect(.left_brace, "Expected '{' to start the class body", null)) return null;

    const elements = parser.list();
    defer elements.deinit();
    while (!parser.at(.right_brace) and !parser.at(.eof)) {
        if (try parser.eat(.semicolon) orelse return null) continue;
        try elements.append(try parseClassElement(parser) orelse return null);
    }

    if (!try parser.expect(
        .right_brace,
        "Expected '}' to close the class body",
        "Check that every '{' in the class has a matching '}'",
    )) return null;
    return try parser.finish(start, .{ .class_body = .{ .body = try elements.finish() } });
}

noinline fn parseClassElement(parser: *Parser) Error!?ast.NodeIndex {
    const start = parser.current_token.span.start;
    // Keep decorators in their temporary list through the static-block check:
    // a decorated static block is rejected before any extra range is finished,
    // so the rejected path leaves no new unused range. After the range is built,
    // release the scratch list before parsing the key; only the Tree range lives on.
    var decorator_list: ?Parser.List = null;
    var decorators: ast.IndexRange = .empty;
    var decorators_end = start;
    if (parser.at(.at)) {
        const list = parser.list();
        const parsed = parseDecoratorsInto(parser, list, .empty) catch |err| {
            list.deinit();
            return err;
        };
        if (!parsed) {
            list.deinit();
            return null;
        }
        decorators_end = parser.prev_token_end;
        decorator_list = list;
    }
    const decorator_items: []const ast.NodeIndex = if (decorator_list) |list|
        list.items()
    else
        &.{};
    const static_block = tryStaticBlock(parser, decorator_items) catch |err| {
        if (decorator_list) |list| list.deinit();
        return err;
    };
    if (static_block) |block| {
        if (decorator_list) |list| list.deinit();
        return block;
    }
    if (decorator_list) |list| {
        decorators = list.finish() catch |err| {
            list.deinit();
            return err;
        };
        list.deinit();
        decorator_list = null;
    }

    const prefix: ast.IndexRange = decorators;
    var modifiers: Modifiers = .{};
    if (parseModifiers(parser, &modifiers)) |parsed_key| {
        return @call(.always_inline, parseClassElementAfterModifiers, .{
            false,
            parser,
            start,
            decorators_end,
            prefix,
            modifiers,
            parsed_key,
            {},
        });
    } else |err| switch (err) {
        error.MisorderedPrefix => return parseRecoveredClassElementAfterMisorder(
            parser,
            start,
            decorators_end,
            prefix,
            &modifiers,
        ),
        error.OutOfMemory => return error.OutOfMemory,
        error.NestedTooDeeply => return error.NestedTooDeeply,
    }
}

fn parseClassElementAfterModifiers(
    comptime recovered: bool,
    parser: *Parser,
    start: u32,
    decorators_end: u32,
    prefix: ast.IndexRange,
    modifiers_arg: Modifiers,
    key_arg: ast.NodeIndex,
    events: if (recovered) *PrefixEvents else void,
) Error!?ast.NodeIndex {
    var modifiers = modifiers_arg;
    var key = key_arg;
    const is_ts = parser.tree.isTs();
    // The real boundary before the key/star, captured before parsing a
    // computed, private or escaped key (its node span may start inside `[`).
    const prefix_end: u32 = if (key != .null)
        parser.tree.span(key).start
    else
        parser.current_token.span.start;

    if (key == .null) modifiers.generator = try parser.eat(.star) orelse return null;

    if (key == .null and is_ts and parser.at(.left_bracket) and ts.isIndexSignatureStart(parser)) {
        const index_prefix = if (recovered)
            try materializePrefix(parser, events)
        else
            prefix;
        return parseIndexSignatureElement(
            parser,
            start,
            decorators_end,
            index_prefix,
            recovered,
            prefix_end,
            modifiers,
        );
    }

    var computed = false;
    if (key == .null) {
        const key_result = try object.parsePropertyKey(parser, .class) orelse return null;
        key = key_result.node;
        computed = key_result.computed;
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

    if (recovered and parser.at(.left_brace)) return null;

    if (!computed) try detectConstructor(parser, key, &modifiers);

    if (parser.at(.left_paren) or (is_ts and parser.at(.less_than))) {
        if (modifiers.accessor) return parser.fail(
            parser.current_token.span,
            "'accessor' modifier can only appear on a property declaration",
            .{ .help = "Remove 'accessor', or remove the parameter list" },
        );
        if (modifiers.definite) try parser.report(
            parser.tree.span(key),
            "A method cannot have a definite assignment assertion",
            .{ .help = "Remove the '!'" },
        );
        const owner_prefix = if (recovered)
            try materializePrefix(parser, events)
        else
            prefix;
        return try parseMethodDefinition(parser, start, owner_prefix, key, computed, modifiers);
    }

    if (modifiers.generator) {
        return parser.failExpected("Expected '(' to start the method parameters", .{});
    }
    if (modifiers.async) {
        if (parser.at(.left_brace)) {
            // The key is already parsed. Parent failed this field at the token
            // now in hand; keep that single failure without reading the key again.
            if (!recovered) {
                try parser.reportExpected("Expected '(' to start the method parameters", .{});
            }
            return null;
        }
        if (!recovered) {
            try parser.reportExpected("Expected '(' to start the method parameters", .{});
            return parseLateAsyncRecoveredClassElement(
                parser,
                start,
                decorators_end,
                prefix_end,
                prefix,
                modifiers,
                key,
                computed,
            );
        }
    }
    return parseClassElementPropertyTail(
        recovered,
        parser,
        start,
        prefix,
        key,
        computed,
        modifiers,
        events,
    );
}

inline fn parseClassElementPropertyTail(
    comptime recovered: bool,
    parser: *Parser,
    start: u32,
    prefix: ast.IndexRange,
    key: ast.NodeIndex,
    computed: bool,
    modifiers: Modifiers,
    events: if (recovered) *PrefixEvents else void,
) Error!?ast.NodeIndex {
    if (modifiers.kind == .constructor) return parser.fail(
        parser.tree.span(key),
        "Classes may not have a field named 'constructor'",
        .{ .help = "Rename the field" },
    );
    if (modifiers.kind != .method) {
        return parser.failExpected("Expected '(' to start the accessor parameters", .{});
    }
    const owner_prefix = if (recovered)
        try materializePrefix(parser, events)
    else
        prefix;
    return try parsePropertyDefinition(parser, start, owner_prefix, key, computed, modifiers);
}

fn parseRecoveredClassElementAfterMisorder(
    parser: *Parser,
    start: u32,
    decorators_end: u32,
    prefix: ast.IndexRange,
    modifiers: *Modifiers,
) Error!?ast.NodeIndex {
    const recovered_member = try recoverMisorderedMemberPrefix(
        parser,
        decorators_end,
        prefix,
        modifiers,
    ) orelse return null;
    var events = recovered_member.events;
    defer events.deinit(parser.allocator());
    return parseClassElementAfterModifiers(
        true,
        parser,
        start,
        decorators_end,
        prefix,
        modifiers.*,
        recovered_member.key,
        &events,
    );
}

fn parseLateAsyncRecoveredClassElement(
    parser: *Parser,
    start: u32,
    decorators_end: u32,
    prefix_end: u32,
    prefix: ast.IndexRange,
    modifiers: Modifiers,
    key: ast.NodeIndex,
    computed: bool,
) Error!?ast.NodeIndex {
    var events = try seedLatePrefixEvents(parser, decorators_end, prefix_end, prefix) orelse {
        try reportPrefixRecoveryUnavailable(parser);
        return null;
    };
    defer events.deinit(parser.allocator());
    return parseClassElementPropertyTail(
        true,
        parser,
        start,
        prefix,
        key,
        computed,
        modifiers,
        &events,
    );
}

fn parseIndexSignatureElement(
    parser: *Parser,
    start: u32,
    decorators_end: u32,
    prefix: ast.IndexRange,
    prefix_recovered: bool,
    prefix_end: u32,
    modifiers: Modifiers,
) Error!?ast.NodeIndex {
    var final_prefix = prefix;
    const first_decorator = firstDecoratorInPrefix(parser, final_prefix);
    const has_decorator = first_decorator != .null;
    const invalid_modifiers = modifiers.async or modifiers.generator or modifiers.accessor or
        modifiers.kind != .method or modifiers.declare or modifiers.abstract or modifiers.override;
    const needs_recovery = has_decorator or invalid_modifiers or prefix_recovered;

    if (needs_recovery and !prefix_recovered) {
        const rebuilt = try rebuildLatePrefix(parser, decorators_end, prefix_end, final_prefix);
        if (rebuilt) |value| {
            final_prefix = value;
        } else {
            if (has_decorator) try parser.report(
                parser.tree.span(first_decorator),
                "Decorators cannot be applied to index signatures",
                .{ .help = "Remove the decorator" },
            );
            if (invalid_modifiers) {
                try parser.report(
                    .{ .start = start, .end = parser.current_token.span.end },
                    "Index signatures only accept 'readonly', 'static', and accessibility modifiers",
                    .{},
                );
            }
            try reportPrefixRecoveryUnavailable(parser);
            return null;
        }
    }

    if (has_decorator) try parser.report(
        parser.tree.span(first_decorator),
        "Decorators cannot be applied to index signatures",
        .{ .help = "Remove the decorator" },
    );

    if (invalid_modifiers) {
        try parser.report(
            .{ .start = start, .end = parser.current_token.span.end },
            "Index signatures only accept 'readonly', 'static', and accessibility modifiers",
            .{},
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
    if (needs_recovery and final_prefix.len != 0) {
        var data = parser.tree.data(node);
        data.ts_index_signature.decorator_or_modifiers = final_prefix;
        parser.tree.setData(node, data);
    }
    return node;
}

const Modifiers = struct {
    static: bool = false,
    async: bool = false,
    generator: bool = false,
    accessor: bool = false,
    kind: ast.MethodDefinitionKind = .method,
    declare: bool = false,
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
};

fn modifierName(tag: TokenTag) ast.ModifierName {
    return switch (tag) {
        .static => .static,
        .async => .async,
        .get => .get,
        .set => .set,
        .accessor => .accessor,
        .declare => .declare,
        .public => .public,
        .private => .private,
        .protected => .protected,
        .override => .override,
        .readonly => .readonly,
        .abstract => .abstract,
        else => unreachable,
    };
}

fn appendModifier(parser: *Parser, list: Parser.List, tag: TokenTag) Error!bool {
    const start = parser.current_token.span.start;
    try parser.advance() orelse return false;
    const node = try parser.finish(start, .{ .modifier = .{ .name = modifierName(tag) } });
    try list.append(node);
    return true;
}

/// Record a modifier word whose token has already been consumed by a caller.
pub fn appendConsumedModifier(parser: *Parser, list: Parser.List, token: Token) Error!void {
    const node = try parser.tree.addNode(.{
        .modifier = .{ .name = modifierName(token.tag) },
    }, token.span);
    try list.append(node);
}

/// The old parser would have stopped recognizing a modifier at this token and
/// used it as the key. Keep its first diagnostic when the ordered prefix now
/// recognizes the token as a modifier.
fn reportPrefixStop(
    parser: *Parser,
    token: Token,
    modifiers: Modifiers,
) Error!void {
    const found = try parser.describeToken(token);
    if (modifiers.async or modifiers.generator) {
        try parser.report(
            token.span,
            try parser.fmt(
                "Expected '(' to start the method parameters, but found {s}",
                .{found},
            ),
            .{},
        );
    } else if (modifiers.kind != .method) {
        try parser.report(
            token.span,
            try parser.fmt(
                "Expected '(' to start the accessor parameters, but found {s}",
                .{found},
            ),
            .{},
        );
    } else {
        try parser.report(
            token.span,
            try parser.fmt("Expected ';' after the class field, but found {s}", .{found}),
            .{},
        );
    }
}

const ModifierError = Error || error{MisorderedPrefix};

fn parseModifiers(parser: *Parser, modifiers: *Modifiers) ModifierError!ast.NodeIndex {
    while (isModifier(parser.current_token.tag, parser.tree.isTs())) {
        const token = parser.current_token;
        // Consume the word once. If it turns out to be the key, build the
        // identifier from this token instead of peeking and lexing it again.
        try parser.advanceWithoutEscapeCheck() orelse return .null;
        const next = parser.current_token;

        // an accessor can never be a generator, so `get *` keeps `get` as a field key
        const accessor_before_star = next.tag == .star and
            (token.tag == .get or token.tag == .set);
        const may_break_line = token.tag == .static or token.tag == .get or token.tag == .set;
        const next_is_decorator = next.tag == .at;
        const conflicts = modifiers.conflicts(token.tag);
        const line_ok = if (next_is_decorator)
            !next.hasLineTerminatorBefore()
        else
            may_break_line or !next.hasLineTerminatorBefore();
        const can_continue = canStartElementKey(next.tag) or next_is_decorator;

        // A conflicting word followed by trivia with a line break is the old
        // legal key + ASI member form (`static static\n...`), not a repeated
        // modifier. The old loop likewise stopped at every conflict.
        if (token.isEscaped() or !can_continue or accessor_before_star or !line_ok or
            (conflicts and next.hasLineTerminatorBefore()))
            return try literals.addIdentifierName(parser, token);

        // A duplicate/conflicting modifier or a decorator after a modifier was
        // not consumed by the old loop. Report the same first failure, then
        // hand the already consumed misordered prefix to the cold helper.
        if (next_is_decorator or conflicts) {
            try reportPrefixStop(parser, next, modifiers.*);
            modifiers.set(token.tag);
            return error.MisorderedPrefix;
        }

        modifiers.set(token.tag);
    }
    return .null;
}

const RecoveredMemberPrefix = struct {
    events: PrefixEvents,
    key: ast.NodeIndex,
};

/// Continue from the first misordered token. Only this cold path reads the
/// already consumed prefix bytes again and consumes the remaining wrong-order
/// prefix; the normal parseModifiers path above has no prefix bookkeeping.
fn recoverMisorderedMemberPrefix(
    parser: *Parser,
    decorators_end: u32,
    decorators: ast.IndexRange,
    modifiers: *Modifiers,
) Error!?RecoveredMemberPrefix {
    var prefix_events: PrefixEvents = .empty;
    errdefer prefix_events.deinit(parser.allocator());
    if (!try seedRecoveredPrefix(
        parser,
        decorators_end,
        parser.prev_token_end,
        parser.tree.extra(decorators),
        &prefix_events,
    )) {
        prefix_events.deinit(parser.allocator());
        prefix_events = .empty;
        try reportPrefixRecoveryUnavailable(parser);
        return null;
    }

    var later_decorators = parser.list();
    defer later_decorators.deinit();
    var key: ast.NodeIndex = .null;
    while (true) {
        key = try parseRecoveredModifiers(parser, modifiers, &prefix_events);
        if (key != .null or !parser.at(.at)) break;
        const before = later_decorators.items().len;
        if (!try parseDecoratorsInto(parser, later_decorators, .empty)) {
            prefix_events.deinit(parser.allocator());
            prefix_events = .empty;
            return null;
        }
        try appendDecoratorEvents(parser, &prefix_events, later_decorators, before);
    }
    if (parser.at(.left_brace)) {
        prefix_events.deinit(parser.allocator());
        prefix_events = .empty;
        return null;
    }
    return .{ .events = prefix_events, .key = key };
}

/// Cold continuation after the first misorder: same consume-once modifier
/// classification, but conflicts are no longer reported and every consumed
/// token is appended to the recovered prefix in source order.
fn parseRecoveredModifiers(
    parser: *Parser,
    modifiers: *Modifiers,
    prefix_events: *PrefixEvents,
) Error!ast.NodeIndex {
    while (isModifier(parser.current_token.tag, parser.tree.isTs())) {
        const token = parser.current_token;
        try parser.advanceWithoutEscapeCheck() orelse return .null;
        const next = parser.current_token;

        const accessor_before_star = next.tag == .star and
            (token.tag == .get or token.tag == .set);
        const may_break_line = token.tag == .static or token.tag == .get or token.tag == .set;
        const next_is_decorator = next.tag == .at;
        const conflicts = modifiers.conflicts(token.tag);
        const line_ok = if (next_is_decorator)
            !next.hasLineTerminatorBefore()
        else
            may_break_line or !next.hasLineTerminatorBefore();
        const can_continue = canStartElementKey(next.tag) or next_is_decorator;

        if (token.isEscaped() or !can_continue or accessor_before_star or !line_ok or
            (conflicts and next.hasLineTerminatorBefore()))
            return try literals.addIdentifierName(parser, token);

        modifiers.set(token.tag);
        try prefix_events.append(parser.allocator(), .{ .modifier = token });
    }
    return .null;
}

/// Late errors (async field and invalid index signature) rebuild the same
/// ordered prefix only inside their own failure branch. Seeding returns a
/// non-AST pending event handle so a later failed owner leaves no abandoned
/// Modifier/ExportMarker nodes or prefix extras.
fn seedLatePrefixEvents(
    parser: *Parser,
    decorators_end: u32,
    boundary: u32,
    decorators: ast.IndexRange,
) Error!?PrefixEvents {
    var prefix_events: PrefixEvents = .empty;
    errdefer prefix_events.deinit(parser.allocator());
    if (!try seedRecoveredPrefix(
        parser,
        decorators_end,
        boundary,
        parser.tree.extra(decorators),
        &prefix_events,
    )) {
        prefix_events.deinit(parser.allocator());
        prefix_events = .empty;
        return null;
    }
    return prefix_events;
}

fn rebuildLatePrefix(
    parser: *Parser,
    decorators_end: u32,
    boundary: u32,
    decorators: ast.IndexRange,
) Error!?ast.IndexRange {
    var prefix_events = try seedLatePrefixEvents(parser, decorators_end, boundary, decorators) orelse return null;
    defer prefix_events.deinit(parser.allocator());
    return try materializePrefix(parser, &prefix_events);
}

fn firstDecoratorInPrefix(parser: *Parser, prefix: ast.IndexRange) ast.NodeIndex {
    for (parser.tree.extra(prefix)) |node| {
        if (parser.tree.data(node) == .decorator) return node;
    }
    return .null;
}

fn reportPrefixRecoveryUnavailable(parser: *Parser) Error!void {
    try parser.report(
        parser.current_token.span,
        "Cannot recover this class member's decorators and modifiers",
        .{ .help = "Rewrite the member with a valid decorator and modifier order" },
    );
}

fn scanPrefixGap(
    parser: *Parser,
    gap_start: u32,
    gap_end: u32,
    out: *std.ArrayList(PrefixEvent),
) Error!bool {
    if (gap_start == gap_end) return true;
    var cold = lexer.Lexer.init(
        parser.source[gap_start..gap_end],
        parser.allocator(),
        parser.tree.source_type,
        false,
    );
    while (true) {
        var token = cold.nextToken() catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return false,
        };
        if (token.tag == .eof) break;
        if (token.isEscaped() or !isModifier(token.tag, parser.tree.isTs())) return false;
        token.span.start += gap_start;
        token.span.end += gap_start;
        try out.append(parser.allocator(), .{ .modifier = token });
    }
    return true;
}

/// On the first actual recovery of a class-member prefix, the decorators
/// already parsed at the member start are a contiguous leading group.
/// Append their NodeIndex order directly; only the source after the live
/// consumed end of that group can contain the consumed modifier gap. The
/// endpoint is recorded by the live parse, not derived from decorator spans.
fn seedRecoveredPrefix(
    parser: *Parser,
    decorators_end: u32,
    boundary: u32,
    decorators: []const ast.NodeIndex,
    prefix_events: *PrefixEvents,
) Error!bool {
    if (decorators_end > boundary) return false;
    var seeded: std.ArrayList(PrefixEvent) = .empty;
    defer seeded.deinit(parser.allocator());
    for (decorators) |node| try seeded.append(parser.allocator(), .{ .decorator = node });
    if (!try scanPrefixGap(parser, decorators_end, boundary, &seeded)) return false;
    for (seeded.items) |event| try prefix_events.append(parser.allocator(), event);
    return true;
}

fn appendDecoratorEvents(
    parser: *Parser,
    prefix_events: *PrefixEvents,
    decorators: Parser.List,
    from: usize,
) Error!void {
    for (decorators.items()[from..]) |node| try prefix_events.append(parser.allocator(), .{ .decorator = node });
}

/// Materialize the single ordered prefix list for an invalid owner only.
/// Existing Decorator nodes keep their identity/spans; Modifiers and
/// ExportMarker are newly built from their already-consumed token spans.
fn materializePrefix(parser: *Parser, prefix_events: *const PrefixEvents) Error!ast.IndexRange {
    if (prefix_events.items.len == 0) return .empty;
    const nodes = parser.list();
    defer nodes.deinit();
    for (prefix_events.items) |event| {
        const node: ast.NodeIndex = switch (event) {
            .decorator => |node| node,
            .modifier => |token| try parser.tree.addNode(.{
                .modifier = .{ .name = modifierName(token.tag) },
            }, token.span),
            .export_marker => |span| try parser.tree.addNode(.{ .export_marker = .{} }, span),
        };
        try nodes.append(node);
    }
    return try nodes.finish();
}

// runs before modifiers so a decorated static block still parses
fn tryStaticBlock(parser: *Parser, decorators: []const ast.NodeIndex) Error!?ast.NodeIndex {
    if (!parser.at(.static) or parser.peekAhead().tag != .left_brace) return null;

    if (decorators.len != 0) try parser.report(
        parser.tree.span(decorators[0]),
        "Decorators cannot be applied to static blocks",
        .{ .help = "Remove the decorator, or apply it to a method or field instead" },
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
    decorator_or_modifiers: ast.IndexRange,
    key: ast.NodeIndex,
    computed: bool,
    modifiers: Modifiers,
) Error!?ast.NodeIndex {
    const kind = modifiers.kind;
    if (modifiers.static and !computed) try validateElementName(parser, key, true, .method);
    try validateMethodModifiers(parser, key, modifiers);

    const outer = parser.enterFunction(modifiers.async, modifiers.generator);
    defer parser.leaveFunction(outer);

    const is_ts = parser.tree.isTs();
    const function_start = parser.current_token.span.start;

    const type_parameters: ast.NodeIndex = if (is_ts) try ts.parseTypeParameters(parser) else .null;
    if (kind == .constructor and type_parameters != .null) try parser.report(
        parser.tree.span(type_parameters),
        "Type parameters cannot appear on a constructor declaration",
        .{ .help = "Declare the type parameters on the class instead" },
    );

    const params = try functions.parseFormalParameters(
        parser,
        .unique_formal_parameters,
        kind == .constructor,
    ) orelse return null;
    _ = try functions.checkAccessorArity(parser, kind, params);

    var end = parser.tree.span(params).end;
    var return_type: ast.NodeIndex = .null;
    if (is_ts and parser.at(.colon)) {
        return_type = try ts.parseReturnTypeAnnotation(parser) orelse return null;
        end = parser.tree.span(return_type).end;
    }

    const body = try functions.parseFunctionBody(parser, .optional) orelse return null;
    if (body != .null) {
        end = parser.tree.span(body).end;
        // an abstract constructor is already reported as a misplaced modifier
        if (modifiers.abstract and kind != .constructor) try parser.report(
            parser.tree.span(body),
            if (kind == .method)
                try parser.fmt(
                    "Method '{s}' cannot have an implementation because it is marked abstract",
                    .{parser.spanText(parser.tree.span(key))},
                )
            else
                "An abstract accessor cannot have an implementation",
            .{ .help = "Remove the body, or remove the 'abstract' modifier" },
        );
    } else if (is_ts) {
        end = try parser.eatSemicolon(end) orelse return null;
    } else {
        return parser.failExpected("Expected '{' to start the method body", .{});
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
        .decorator_or_modifiers = decorator_or_modifiers,
        .key = key,
        .value = function,
        .kind = kind,
        .computed = computed,
        .static = modifiers.static,
        .override = modifiers.override,
        .optional = modifiers.optional,
        .abstract = modifiers.abstract,
        .accessibility = modifiers.accessibility,
    } }, .{ .start = start, .end = end });
}

fn parsePropertyDefinition(
    parser: *Parser,
    start: u32,
    decorator_or_modifiers: ast.IndexRange,
    key: ast.NodeIndex,
    computed: bool,
    modifiers: Modifiers,
) Error!?ast.NodeIndex {
    if (!computed) try validateElementName(parser, key, modifiers.static, .field);

    var end = parser.prev_token_end;

    var type_annotation: ast.NodeIndex = .null;
    if (parser.tree.isTs() and parser.at(.colon)) {
        type_annotation = try ts.parseTypeAnnotation(parser) orelse return null;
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

        if (modifiers.abstract) try parser.report(
            parser.tree.span(value),
            try parser.fmt(
                "Property '{s}' cannot have an initializer because it is marked abstract",
                .{parser.spanText(parser.tree.span(key))},
            ),
            .{ .help = "Remove the initializer, or remove the 'abstract' modifier" },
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
    } else if (!parser.canInsertSemicolon()) {
        return parser.failExpected("Expected ';' after the class field", .{});
    }

    return try parser.tree.addNode(.{ .property_definition = .{
        .decorator_or_modifiers = decorator_or_modifiers,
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
        .get, .set => try parser.report(
            prop.span,
            "Class constructor may not be an accessor",
            .{ .help = "Remove the 'get' or 'set' keyword" },
        ),
        .constructor => {},
    }
}

fn validateMethodModifiers(parser: *Parser, key: ast.NodeIndex, modifiers: Modifiers) Error!void {
    const is_constructor = modifiers.kind == .constructor;
    const is_generator = modifiers.generator;
    const checks = [_]struct { bool, []const u8, []const u8 }{
        .{
            modifiers.declare,
            "'declare' modifier can only appear on a property declaration",
            "Remove 'declare'",
        },
        .{
            modifiers.readonly,
            "'readonly' modifier can only appear on a property declaration or index signature",
            "Remove 'readonly'",
        },
        .{
            is_constructor and modifiers.abstract,
            "'abstract' modifier cannot appear on a constructor declaration",
            "Remove 'abstract'",
        },
        .{
            is_constructor and modifiers.async,
            "'async' modifier cannot appear on a constructor declaration",
            "Remove 'async'",
        },
        .{
            is_constructor and is_generator,
            "Class constructor may not be a generator",
            "Remove the '*'",
        },
        .{
            is_generator and modifiers.kind == .get,
            "A 'get' accessor cannot be a generator",
            "Remove the '*'",
        },
        .{
            is_generator and modifiers.kind == .set,
            "A 'set' accessor cannot be a generator",
            "Remove the '*'",
        },
    };
    for (checks) |check| {
        if (check[0]) try parser.report(parser.tree.span(key), check[1], .{ .help = check[2] });
    }
}

fn validateElementName(
    parser: *Parser,
    key: ast.NodeIndex,
    is_static: bool,
    comptime kind: enum { method, field },
) Error!void {
    const prop = static_semantics.propName(&parser.tree, key) orelse return;
    if (is_static and prop.eql("prototype")) {
        try parser.report(
            prop.span,
            "Classes may not have a static property named 'prototype'",
            .{ .help = "Rename the property, or remove 'static'" },
        );
    } else if (kind == .field and prop.eql("constructor")) {
        try parser.report(
            prop.span,
            if (is_static)
                "Classes may not have a static field named 'constructor'"
            else
                "Classes may not have a field named 'constructor'",
            .{ .help = "Rename the field" },
        );
    }
}
