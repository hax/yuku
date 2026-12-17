const std = @import("std");
const spec = @import("spec");
const traverser = @import("../traverser/root.zig");
const ast = @import("../ast.zig");
const lexical = @import("../lexical.zig");
const binder = @import("binder.zig");
const scope = @import("scope.zig");
const ts_rules = @import("ts_rules.zig");
const dialect = @import("../dialect.zig");
const ts_syntax = @import("../syntax/ts/statements.zig");
const literals = @import("../syntax/literals.zig");

const Allocator = std.mem.Allocator;
const static_semantics = spec.static_semantics;
const Symbol = binder.Symbol;
const Ctx = traverser.semantic.Ctx;
const NodeIndex = ast.NodeIndex;
const eql = std.mem.eql;

const Error = Allocator.Error;

/// Whether a source carries the checks TypeScript's own rules add, such as
/// duplicate names in an object literal.
pub const TsRules = enum { auto, on, off };

pub const Checker = struct {
    tree: *ast.Tree,
    allocator: Allocator,
    /// `.auto` follows the language: on for TypeScript, off for JavaScript.
    ts_rules: TsRules = .auto,

    exported_names: std.StringHashMapUnmanaged(NodeIndex) = .empty,
    export_specifiers: std.ArrayList(ExportSpecifierInfo) = .empty,
    plain_functions: std.AutoHashMapUnmanaged(NodeIndex, void) = .empty,
    /// 导出表里每个名字对 tsc 的形态，判定归 ts_rules
    ts_exports: ts_rules.Exports = .{},
    /// 同容器同名字的 class / enum / namespace / function，合并规则归 ts_rules
    ts_merged: ts_rules.Merged = .{},
    /// 整份文件有没有解析错误，让位判据只读这一份结果；`null` 表示还没算
    parse_error: ?bool = null,
    module_syntax: ?bool = null,
    ts_module_exports: std.AutoArrayHashMapUnmanaged(NodeIndex, ts_rules.Exports) = .empty,
    /// namespace 体的导出表，只喂 TS2395；tsc 的导出与本地符号只在同一个体里合并
    ts_namespace_exports: std.AutoHashMapUnmanaged(NodeIndex, ts_rules.Exports) = .empty,
    /// `import x = A.B` 的 head 要等整份文件读完才解析得到，判定归 ts_rules
    ts_import_aliases: std.ArrayList(NodeIndex) = .empty,
    /// 顶层 `type A = …` 的类型节点，供上面那条按成员表判 TS2702
    ts_type_aliases: std.StringHashMapUnmanaged(NodeIndex) = .empty,
    /// 重声明与 TS2481 都要等整份文件绑定完再看名字表：这里先收每个绑定名的声明事实
    hoist_decls: std.ArrayList(ts_rules.HoistDecl) = .empty,
    has_hoisting_var: bool = false,
    /// 冲突的每个声明位各发一条；整份文件读完后符号表才全，先记下冲突再结算
    redeclarations: std.ArrayList(Redeclaration) = .empty,

    const Redeclaration = struct {
        node: NodeIndex,
        existing: binder.SymbolId,
        /// 声明自己的 flags，函数声明参与合并组时据此切到 2300
        flags: Symbol.Flags,
        /// TS 里两边占的表不同：tsc 不按重声明报，表模型也不管
        table_mismatch: bool = false,
    };

    const DiagKey = struct { start: u32, end: u32, code: u16, message: []const u8 };
    const DiagKeyContext = struct {
        pub fn hash(_: DiagKeyContext, key: DiagKey) u64 {
            var hasher = std.hash.Wyhash.init(0);
            hasher.update(std.mem.asBytes(&key.start));
            hasher.update(std.mem.asBytes(&key.end));
            hasher.update(std.mem.asBytes(&key.code));
            hasher.update(key.message);
            return hasher.final();
        }
        pub fn eql(_: DiagKeyContext, a: DiagKey, b: DiagKey) bool {
            return a.start == b.start and a.end == b.end and a.code == b.code and
                std.mem.eql(u8, a.message, b.message);
        }
    };
    const SeenDiagnostics = std.HashMapUnmanaged(
        DiagKey,
        void,
        DiagKeyContext,
        std.hash_map.default_max_load_percentage,
    );

    const ExportForm = union(ts_rules.ExportKind) {
        alias,
        default_expression,
        declaration: ts_rules.Exports.ExportDecl,
    };

    const ExportSpecifierInfo = struct { local_name: []const u8, node: NodeIndex };

    const Self = @This();

    pub fn enter_binding_identifier(
        self: *Self,
        id: ast.BindingIdentifier,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        const name = ctx.tree.string(id.name);
        const flags = ctx.symbols.pending.flags;

        // type-position identifiers are labels unless they are type parameters
        if (ctx.inTypePosition() and !flags.type_parameter) return;

        // https://tc39.es/ecma262/#sec-identifiers-static-semantics-early-errors
        if (isStrict(ctx) and !flags.ambient) {
            try self.checkStrictReserved(name, node, ctx, "a binding identifier");
            if (lexical.isEvalOrArguments(name)) {
                const message = "'{s}' cannot be used as a binding identifier in strict mode";
                try self.report(node, try self.fmt(message, .{name}), .{});
            }
        } else if (flags.block_scoped_var and name.len == "let".len and eql(u8, name, "let")) {
            const message =
                "'let' is not allowed to be used as a name in 'let' or 'const' declarations.";
            try self.report(node, message, .{});
        }

        try self.checkRedeclaration(node, name, flags, ctx);
        // 重声明与 TS2481 都要看绑定完成后的名字表，这里只记声明事实；JS 的同一套表也要供 TS2481 用
        try self.hoist_decls.append(self.allocator, .{
            .name = name,
            .node = node,
            .pending = ctx.symbols.pending,
            .decl_scope = ctx.scope.current,
            .function_first = isFunctionFirstBinding(ctx.tree, &ctx.path, node),
            .start = ctx.tree.span(node).start,
        });
        if (flags.isHoistingVar()) self.has_hoisting_var = true;

        switch (ctx.symbols.export_state) {
            .named => try self.recordExportedName(name, node, ctx, exportForm(flags, ctx)),
            .none => if (ctx.tree.isTs() and self.tsRulesOn(ctx)) {
                if (ctx.symbols.pending.scope == scope.module_scope and ctx.tree.isModule()) {
                    try self.ts_exports.recordLocal(self.allocator, name, node, ctx.symbols.pending);
                } else {
                    try self.recordNamespaceLocal(name, node, ctx);
                }
            },
            .default => if (ctx.tree.isTs() and self.tsRulesOn(ctx)) {
                try self.recordDefaultDeclaration(name, node, ctx);
            },
        }
    }

    fn checkRedeclaration(
        self: *Self,
        node: NodeIndex,
        name: []const u8,
        flags: Symbol.Flags,
        ctx: *Ctx,
    ) Error!void {
        const symbols = &ctx.symbols;
        const pending = symbols.pending;
        const target = pending.scope;

        if (symbols.prior(name, ctx.scope.scopes.items)) |sym| {
            const existing = symbols.symbol(sym).flags;
            // annex B lets a sloppy block declare a plain function twice (B.3.2.4)
            if (pending.conflicts(existing) and !(self.plain_functions.contains(node) and
                self.plain_functions.contains(symbols.firstDeclOf(sym))))
            {
                // const enum 与同名 namespace 的重名由 ts_rules 的 TS2567 报
                if (self.tsRulesOn(ctx) and self.ts_merged.replacesRedeclaration(node)) return;
                return self.reportRedeclaration(name, node, sym, ctx);
            }

            // duplicate params are legal only in sloppy simple-parameter-list functions (15.1.1)
            // https://tc39.es/ecma262/#sec-parameter-lists-static-semantics-early-errors
            if (existing.parameter and flags.parameter) {
                if (enclosingParameters(ctx)) |params| {
                    const must_be_unique = isStrict(ctx) or
                        params.kind == .unique_formal_parameters or
                        params.kind == .arrow_formal_parameters or
                        static_semantics.findNonSimpleParameter(ctx.tree, params) != null;
                    if (must_be_unique) try self.reportRedeclaration(name, node, sym, ctx);
                }
            }
        }

        // a body's lexical names may not duplicate the signature one scope up (14.15.1, 15.2.1)
        if (!flags.function_scoped_var and !flags.function) {
            const target_scope = ctx.scope.get(target);
            const outer = target_scope.parent;
            const outer_holds_signature = outer != .none and switch (target_scope.kind) {
                .function_body => true,
                .block => switch (ctx.tree.data(ctx.scope.get(outer).node)) {
                    .catch_clause => |clause| clause.body == target_scope.node,
                    else => false,
                },
                else => false,
            };
            if (outer_holds_signature) {
                if (symbols.ownBinding(outer, name)) |sym| {
                    if (pending.conflicts(symbols.symbol(sym).flags)) {
                        try self.reportRedeclaration(name, node, sym, ctx);
                    }
                }
            }
        }

        // a hoisting name conflicts with lexical names in every scope it
        // passes through (14.2.1, 15.2.1)
        if (flags.isHoistingVar() or flags.function) {
            var iter = ctx.scope.ancestors(ctx.scope.current);
            while (iter.next()) |scope_id| {
                if (scope_id == target) break;
                const sym = symbols.ownBinding(scope_id, name) orelse continue;
                const existing = symbols.symbol(sym).flags;
                // a var may collide with a simple catch parameter, the annex B.3.4 carve-out
                if (existing.isBlockScopedLike() or (existing.catch_var and
                    !binder.isSimpleCatch(ctx.tree, ctx.scope.get(scope_id))))
                {
                    try self.reportRedeclaration(name, node, sym, ctx);
                    break;
                }
            }
        }
    }

    /// tsc 在 SourceFile / Block / ModuleBlock 的语句表里先绑函数声明。
    /// 找到最近的 `.function` 祖先，确认当前标识符是它的名字，且它的语句直接落在这类表里。
    fn isFunctionFirstBinding(
        tree: *const ast.Tree,
        path: *const traverser.NodePath,
        node: NodeIndex,
    ) bool {
        var up: usize = 1;
        while (path.ancestor(up)) |ancestor| : (up += 1) {
            switch (tree.data(ancestor)) {
                .function => |func| {
                    if (func.id != node) return false;
                    switch (func.type) {
                        .function_expression, .ts_empty_body_function_expression => return false,
                        else => {},
                    }
                    var above = up + 1;
                    while (path.ancestor(above)) |parent| : (above += 1) {
                        switch (tree.data(parent)) {
                            .export_single_declaration, .export_named_declaration, .export_default_declaration => continue,
                            .program, .block_statement, .static_block, .function_body, .ts_module_block => return true,
                            else => return false,
                        }
                    }
                    return false;
                },
                .arrow_function_expression => return false,
                else => {},
            }
        }
        return false;
    }

    /// https://tc39.es/ecma262/#sec-identifiers-static-semantics-early-errors
    pub inline fn enter_identifier_reference(
        self: *Self,
        id: ast.IdentifierReference,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        const name = ctx.tree.string(id.name);
        if (ctx.inTypePosition()) {
            if (self.tsRulesOn(ctx)) try self.checkTypeIdentifier(name, node, ctx);
        } else if (lexical.mayBeStrictReserved(name) or lexical.isArguments(name)) {
            try self.checkIdentifierReference(name, node, ctx);
        }
    }

    /// tsc 用同两条事实挑消息尾巴：所在类体（1213）、外部模块（1214），其余 1212。
    /// ambient 里的标识符 tsc 的 binder 不判，返回 null 表示不报。
    fn strictIdentifierContext(self: *Self, ctx: *const Ctx) ?literals.StrictIdentifierContext {
        const scope_context = strictTypeContext(ctx) orelse return null;
        if (scope_context == .class) return .class;
        return if (self.hasModuleSyntax()) .module else .strict;
    }

    fn checkTypeIdentifier(self: *Self, name: []const u8, node: NodeIndex, ctx: *const Ctx) Error!void {
        // TS7 的类型名走严格模式保留字规则，不走表达式位的 [Await] / [Yield]。
        const tag = literals.strictReservedTag(name) orelse return;
        if (self.hasParseError() or insideWithBody(ctx, node)) return;
        const context = self.strictIdentifierContext(ctx) orelse return;
        const diagnostic = try literals.strictIdentifierDiagnostic(self.allocator, tag, context);
        try self.tree.addDiagnostic(.{
            .span = self.tree.span(node),
            .message = diagnostic.message,
            .code = diagnostic.code,
            .layer = .semantic,
            .checker_grammar = true,
        });
    }

    fn checkIdentifierReference(
        self: *Self,
        name: []const u8,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        try self.checkStrictReserved(name, node, ctx, "an identifier");

        // https://tc39.es/ecma262/#sec-class-definitions-static-semantics-early-errors
        if (!lexical.isArguments(name)) return;
        const holder = enclosing(ctx, &.{ .function, .property_definition, .static_block });
        if (holder != null and holder.? != .function) {
            const message = "'arguments' cannot be referenced in property initializers or class" ++
                " static initialization blocks.";
            try self.report(node, message, .{});
        }
    }

    /// https://tc39.es/ecma262/#sec-identifiers-static-semantics-early-errors
    pub fn enter_label_identifier(
        self: *Self,
        id: ast.LabelIdentifier,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        try self.checkStrictReserved(ctx.tree.string(id.name), node, ctx, "a label");
    }

    /// https://tc39.es/ecma262/#sec-string-literals-early-errors
    pub inline fn enter_string_literal(
        self: *Self,
        literal: ast.StringLiteral,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (!isStrict(ctx)) return;
        const verbatim = literal.value.start == literal.raw.start + 1 and
            literal.value.end + 1 == literal.raw.end;
        if (!verbatim) try self.checkStringEscapes(node);
    }

    fn checkStringEscapes(self: *Self, node: NodeIndex) Error!void {
        const span = self.tree.span(node);
        if (spec.escapes.hasOctalEscape(self.tree.source[span.start..span.end])) {
            try self.report(node, "Octal escape sequences are not allowed in strict mode", .{
                .help = "Use a hexadecimal escape instead, such as '\\x07'",
                .suppressible = false,
            });
        }
    }

    /// https://tc39.es/ecma262/#sec-additional-syntax-numeric-literals
    pub inline fn enter_numeric_literal(
        self: *Self,
        _: ast.NumericLiteral,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (!isStrict(ctx)) return;

        const span = ctx.tree.span(node);
        const raw = ctx.tree.source[span.start..span.end];
        const legacy = raw.len >= 2 and raw[0] == '0' and raw[1] >= '0' and raw[1] <= '9';
        if (legacy) try self.reportLegacyNumericLiteral(node, raw);
    }

    fn reportLegacyNumericLiteral(self: *Self, node: NodeIndex, raw: []const u8) Error!void {
        @branchHint(.cold);
        if (std.mem.findAny(u8, raw, "89") == null) {
            const trimmed = std.mem.trimStart(u8, raw, "0");
            const digits = if (trimmed.len == 0) "0" else trimmed;
            try self.report(node, "Octal literals are not allowed in strict mode", .{
                .help = try self.fmt("Use the syntax '0o{s}'", .{digits}),
                .suppressible = false,
            });
        } else {
            try self.report(node, "Decimals with leading zeros are not allowed in strict mode", .{
                .help = "Remove the leading zeros, or use a '0o', '0x', or '0b' prefix",
                .suppressible = false,
            });
        }
    }

    /// https://tc39.es/ecma262/#sec-function-definitions-static-semantics-early-errors
    pub fn enter_directive(
        self: *Self,
        directive: ast.Directive,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (!eql(u8, ctx.tree.string(directive.value), "use strict")) return;

        const function = enclosing(ctx, &.{ .function, .arrow_function_expression });
        const params_index = switch (function orelse return) {
            inline .function, .arrow_function_expression => |f| f.params,
            else => unreachable,
        };
        if (params_index == .null) return;

        const params = ctx.tree.data(params_index).formal_parameters;
        if (static_semantics.findNonSimpleParameter(ctx.tree, params)) |param| {
            const message = "'use strict' directive cannot be used with non-simple parameter list.";
            try self.report(node, message, .{
                .labels = try self.labels(&.{self.label(param, "non-simple parameter")}),
            });
        }
    }

    // where a function declaration may stand, labelled (14.13.1, B.3.1) or as an if body (B.3.3)
    pub fn enter_function(
        self: *Self,
        func: ast.Function,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (self.tsRulesOn(ctx)) try self.ts_merged.declare(self.tree, self.allocator, ctx, node, .function);
        if (func.id != .null and !func.async and !func.generator) {
            if (!ctx.scope.get(ctx.symbols.pending.scope).flags.strict) {
                try self.plain_functions.put(self.allocator, func.id, {});
            }
        }
        if (func.type != .function_declaration or func.async or func.generator) return;

        const is_strict = isStrict(ctx);
        var through_labels = false;
        var iter = ctx.path.ancestors();
        _ = iter.next(); // skip self

        const parent = while (iter.next()) |idx| {
            const data = ctx.tree.data(idx);
            if (data != .labeled_statement) break data;
            through_labels = true;
        } else return;

        const is_valid = switch (parent) {
            .program,
            .function_body,
            .class_body,
            .static_block,
            .block_statement,
            .switch_case,
            .export_named_declaration,
            .export_single_declaration,
            .export_default_declaration,
            .ts_module_block,
            .dialect,
            => !is_strict or !through_labels,
            .if_statement => !is_strict and !through_labels,
            else => false,
        };
        if (!is_valid) {
            const message = if (is_strict)
                "In strict mode code, functions can only be declared at the top level or" ++
                    " inside a block"
            else
                "In non-strict mode code, functions can only be declared at the top level," ++
                    " inside a block, or as the body of an 'if' statement";
            try self.report(node, message, .{});
        }
    }

    pub fn enter_yield_expression(
        self: *Self,
        _: ast.YieldExpression,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (enclosingParameters(ctx) != null) {
            try self.report(node, "'yield' expressions cannot be used in a parameter list", .{});
        }
    }

    pub fn enter_await_expression(
        self: *Self,
        _: ast.AwaitExpression,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        const holder = enclosing(ctx, &.{
            .formal_parameters,
            .static_block,
            .function,
            .arrow_function_expression,
        });
        const message = switch (holder orelse return) {
            .formal_parameters => "'await' expressions cannot be used in a parameter list",
            // ClassStaticBlockBody uses [~Await]
            .static_block => "'await' expression cannot be used inside a class static block.",
            else => return,
        };
        try self.report(node, message, .{});
    }

    /// https://tc39.es/ecma262/#sec-update-expressions-static-semantics-early-errors
    pub fn enter_update_expression(
        self: *Self,
        expr: ast.UpdateExpression,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (isStrict(ctx)) try self.checkEvalArguments(expr.argument, node, ctx);
    }

    /// https://tc39.es/ecma262/#sec-assignment-operators-static-semantics-early-errors
    pub fn enter_assignment_expression(
        self: *Self,
        expr: ast.AssignmentExpression,
        _: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (isStrict(ctx)) try self.checkAssignTargetEvalArguments(expr.left, ctx);
    }

    /// https://tc39.es/ecma262/#sec-static-semantics-allprivateidentifiersvalid
    pub fn enter_binary_expression(
        self: *Self,
        expr: ast.BinaryExpression,
        _: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (expr.operator == .in and ctx.tree.data(expr.left) == .private_identifier) {
            try self.checkPrivateName(expr.left, ctx);
        }
    }

    pub fn enter_unary_expression(
        self: *Self,
        expr: ast.UnaryExpression,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (expr.operator != .delete) return;
        var target = static_semantics.unwrapParens(ctx.tree, expr.argument);
        if (ctx.tree.data(target) == .chain_expression) {
            const chain = ctx.tree.data(target).chain_expression;
            target = static_semantics.unwrapParens(ctx.tree, chain.expression);
        }

        switch (ctx.tree.data(target)) {
            // https://tc39.es/ecma262/#sec-delete-operator-static-semantics-early-errors
            .identifier_reference => if (isStrict(ctx)) {
                const message = "'delete' cannot be called on an identifier in strict mode.";
                try self.report(node, message, .{});
            },
            .member_expression => |m| {
                if (!m.computed and ctx.tree.data(m.property) == .private_identifier) {
                    const message =
                        "The operand of a 'delete' operator cannot be a private identifier.";
                    try self.report(node, message, .{});
                }
            },
            else => {},
        }
    }

    /// Whether the source carries the early errors TypeScript's own rules add.
    fn tsRulesOn(self: *const Self, ctx: *const Ctx) bool {
        return self.ts_rules == .on or (self.ts_rules == .auto and ctx.tree.isTs());
    }

    /// 整份文件有没有解析/词法错误，`parse_error` 就是这一事实。tsc 的
    /// `grammarError*` 第一件事就是 `hasParseDiagnostics(sourceFile)`，所以让位判据看
    /// 整份文件，而不是当前节点。解析结束时它已经定下来（`parse_error` 只由语法层打），
    /// 检查阶段不会再变，所以在这里算一次：每个对象字面量都自己扫一遍诊断表，等于把
    /// 诊断数乘进对象数。
    fn hasParseError(self: *Self) bool {
        if (self.parse_error == null) {
            self.parse_error = ast.hasParseError(self.tree.diagnostics.items);
        }
        return self.parse_error.?;
    }

    pub fn enter_object_expression(
        self: *Self,
        obj: ast.ObjectExpression,
        _: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        try self.checkProtoProperties(obj, ctx);
        // the duplicate name rules belong to tsc; `.auto` follows the language
        if (self.tsRulesOn(ctx)) {
            try ts_rules.checkDuplicateProperties(
                self.tree,
                self.allocator,
                obj,
                self.hasParseError(),
            );
        }
    }

    /// https://tc39.es/ecma262/#sec-__proto__-property-names-in-object-initializers
    fn checkProtoProperties(self: *Self, obj: ast.ObjectExpression, ctx: *Ctx) Error!void {
        var first_proto: ?NodeIndex = null;
        for (ctx.tree.extra(obj.properties)) |child| {
            if (ctx.tree.data(child) != .object_property) continue;
            const prop = ctx.tree.data(child).object_property;
            if (prop.computed or prop.method or prop.shorthand or prop.kind != .init) continue;
            const pn = static_semantics.propName(ctx.tree, prop.key) orelse continue;
            if (!pn.eql("__proto__")) continue;

            const first = first_proto orelse {
                first_proto = child;
                continue;
            };
            try self.report(child, "Duplicate '__proto__' property in an object literal", .{
                .help = "Set the prototype only once",
                .labels = try self.labels(&.{self.label(first, "first defined here")}),
            });
        }
    }

    /// https://tc39.es/ecma262/#sec-class-definitions-static-semantics-early-errors
    pub inline fn enter_call_expression(
        self: *Self,
        expr: ast.CallExpression,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (ctx.tree.data(expr.callee) == .super) try self.checkSuperCall(node, ctx);
    }

    fn checkSuperCall(self: *Self, node: NodeIndex, ctx: *Ctx) Error!void {
        var above = ctx.path.ancestors();
        const in_constructor = switch (superHome(ctx, &above)) {
            .function => |parent| parent != null and switch (ctx.tree.data(parent.?)) {
                .method_definition => |method| method.kind == .constructor,
                else => false,
            },
            else => false,
        };
        const class: ?ast.Class = if (in_constructor) while (above.next()) |i| {
            if (ctx.tree.data(i) == .class) break ctx.tree.data(i).class;
        } else null else null;

        if (class == null) {
            const message = "Super calls are not permitted outside constructors or in nested" ++
                " functions inside constructors.";
            try self.report(node, message, .{
                .help = "Use an arrow function to keep the constructor's 'super' binding",
            });
        } else if (class.?.super_class == .null) {
            try self.report(node, "'super' can only be referenced in a derived class.", .{
                .help = "Add an 'extends' clause, or remove the 'super()' call",
            });
        }
    }

    pub inline fn enter_member_expression(
        self: *Self,
        expr: ast.MemberExpression,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        const on_super = ctx.tree.data(expr.object) == .super;
        const private = !expr.computed and ctx.tree.data(expr.property) == .private_identifier;
        if (on_super or private) try self.checkMemberExpression(expr, node, on_super, private, ctx);
    }

    fn checkMemberExpression(
        self: *Self,
        expr: ast.MemberExpression,
        node: NodeIndex,
        on_super: bool,
        private: bool,
        ctx: *Ctx,
    ) Error!void {
        if (on_super and !isSuperPropertyValid(ctx)) {
            const message = "'super' can only be referenced in members of derived classes or" ++
                " object literal expressions.";
            try self.report(node, message, .{
                .help = "Use an arrow function to keep the method's 'super' binding",
            });
        }
        // 13.3.7 SuperProperty admits no PrivateIdentifier, and 15.7.7
        // AllPrivateIdentifiersValid requires a declaring class
        if (!private) return;
        if (on_super) {
            try self.report(node, "Private identifiers cannot be accessed on 'super'", .{});
        } else {
            try self.checkPrivateName(expr.property, ctx);
        }
    }

    /// https://tc39.es/ecma262/#sec-left-hand-side-expressions-static-semantics-early-errors
    pub fn enter_meta_property(
        self: *Self,
        prop: ast.MetaProperty,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        // tsc 的 checker 不进入 `with` 的 body：那里的语义诊断一条都不报，
        // `new.target` 与 `import.meta` 的定位规则同样让位
        if (insideWithBody(ctx, node)) return;
        const meta = ctx.tree.data(prop.meta);
        if (meta != .identifier_name) return;
        const name = ctx.tree.string(meta.identifier_name.name);

        // 无效的 `import.<x>` 不是 `import.meta`：tsc 只报 17012，定位规则让位
        if (binder.isImportMeta(ctx.tree, prop) and !ctx.tree.isModule()) {
            try self.report(node, "Cannot use 'import.meta' outside a module", .{});
        }

        // https://tc39.es/ecma262/#sec-scripts-static-semantics-early-errors
        // https://tc39.es/ecma262/#sec-module-semantics-static-semantics-early-errors
        // commonjs top level is a function body
        if (eql(u8, name, "new") and ctx.tree.source_type != .commonjs and
            enclosing(ctx, &.{ .function, .static_block, .property_definition }) == null)
        {
            const message = "'new.target' is only allowed in functions, class field" ++
                " initializers, and static blocks";
            try self.report(node, message, .{});
        }
    }

    pub fn enter_import_declaration(
        self: *Self,
        decl: ast.ImportDeclaration,
        _: NodeIndex,
        _: *Ctx,
    ) Error!void {
        try self.checkDuplicateWithAttributes(decl.attributes);
    }

    pub fn enter_export_named_declaration(
        self: *Self,
        decl: ast.ExportNamedDeclaration,
        _: NodeIndex,
        _: *Ctx,
    ) Error!void {
        try self.checkDuplicateWithAttributes(decl.attributes);
    }

    pub fn enter_export_default_declaration(
        self: *Self,
        decl: ast.ExportDefaultDeclaration,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        const form = defaultExportForm(ctx.tree, decl.declaration);
        try self.recordExportedName("default", node, ctx, form);
    }

    /// 顶层 `type A = …` 的类型节点：`import x = A.B` 要等文件读完后拿它与 `B` 比
    pub fn enter_ts_type_alias_declaration(
        self: *Self,
        declaration: ast.TSTypeAliasDeclaration,
        _: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (!self.tsRulesOn(ctx)) return;
        // 只有文件顶层的别名与 `import x = A.B` 的符号在同一个作用域里
        const parent = ctx.path.parent() orelse return;
        const owner = if (ctx.tree.data(parent) == .export_single_declaration)
            ctx.path.ancestor(1) orelse return
        else
            parent;
        if (owner != ctx.tree.root) return;
        const name = ctx.tree.string(ctx.tree.data(declaration.id).binding_identifier.name);
        try self.ts_type_aliases.put(self.allocator, name, declaration.type_annotation);
    }

    pub fn enter_ts_import_equals_declaration(
        self: *Self,
        _: ast.TSImportEqualsDeclaration,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (self.tsRulesOn(ctx)) try self.ts_import_aliases.append(self.allocator, node);
    }

    pub fn enter_ts_export_assignment(
        self: *Self,
        _: ast.TSExportAssignment,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (ctx.tree.isTs()) try self.recordExportedName("export=", node, ctx, .default_expression);
    }

    pub fn enter_export_all_declaration(
        self: *Self,
        decl: ast.ExportAllDeclaration,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (decl.exported != .null) {
            const name = moduleExportName(ctx.tree, decl.exported);
            try self.recordExportedName(name, node, ctx, .alias);
        }
        try self.checkDuplicateWithAttributes(decl.attributes);
    }

    /// https://tc39.es/ecma262/#sec-exports-static-semantics-early-errors
    pub fn enter_export_specifier(
        self: *Self,
        specifier: ast.ExportSpecifier,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        const declaration = ctx.tree.data(ctx.path.parent().?).export_named_declaration;
        const local = if (declaration.source == .null)
            moduleExportName(ctx.tree, specifier.local)
        else
            null;
        const exported_name = moduleExportName(ctx.tree, specifier.exported);
        try self.recordExportedName(exported_name, node, ctx, .alias);

        // only local value exports are resolved, as the checker tracks the value scope alone
        if (specifier.export_kind == .type or declaration.export_kind == .type) return;
        if (ctx.inTsNamespace()) return;
        if (local) |local_name| {
            const info: ExportSpecifierInfo = .{ .local_name = local_name, .node = node };
            try self.export_specifiers.append(self.allocator, info);
        }
    }

    /// TS2784：`get` / `set` 访问器不能声明 `this` 参数。class 与对象字面量共用一个判定，
    /// 访问器的参数个数归 parser 的 grammar 规则，两条互不影响。
    pub fn enter_method_definition(
        self: *Self,
        method: ast.MethodDefinition,
        _: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (method.kind != .get and method.kind != .set) return;
        const value = ctx.tree.data(method.value).function;
        // 名字总在 `this` 参数之前，先报 2378 才与 tsc 的源码顺序一致
        // tsc 的 checker 不进 `with` 的 body，那里的访问器规则一条都不报
        // 2378 只对带 body 的访问器成立：没有 body 的是签名，缺 body 的报错归 parser 的
        // grammar 规则；而缺失节点没有 span，拿它问 `with` 范围会越界
        if (self.tsRulesOn(ctx) and method.kind == .get and value.body != .null and
            !insideWithBody(ctx, value.body))
        {
            try ts_rules.checkAccessorReturns(self.tree, method.key, method.computed, method.value);
        }
        try self.checkAccessorThis(value.params, ctx);
    }

    pub fn enter_formal_parameter(
        self: *Self,
        parameter: ast.FormalParameter,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (!self.tsRulesOn(ctx) or insideWithBody(ctx, node)) return;
        try ts_rules.checkParameterInitializer(self.tree, node, parameter.pattern, ctx);
    }

    pub fn enter_ts_parameter_property(
        self: *Self,
        property: ast.TSParameterProperty,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (!self.tsRulesOn(ctx) or insideWithBody(ctx, node)) return;
        try ts_rules.checkParameterInitializer(self.tree, node, property.parameter, ctx);
    }

    /// 参数表自己的 rest 不是 `formal_parameter`，而是挂在参数表上的 `binding_rest_element`；
    /// 解构模式里的 rest 不是参数，靠父节点区分。
    pub fn enter_binding_rest_element(
        self: *Self,
        rest: ast.BindingRestElement,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        const parent = ctx.path.parent() orelse return;
        if (ctx.tree.data(parent) != .formal_parameters) return;
        if (!self.tsRulesOn(ctx) or insideWithBody(ctx, node)) return;
        try ts_rules.checkParameterInitializer(self.tree, node, rest.argument, ctx);
    }

    pub fn enter_object_property(
        self: *Self,
        property: ast.ObjectProperty,
        _: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (property.kind != .get and property.kind != .set) return;
        if (ctx.tree.data(property.value) != .function) return;
        if (self.tsRulesOn(ctx) and property.kind == .get and
            !insideWithBody(ctx, ctx.tree.data(property.value).function.body))
        {
            try ts_rules.checkAccessorReturns(self.tree, property.key, property.computed, property.value);
        }
        try self.checkAccessorThis(ctx.tree.data(property.value).function.params, ctx);
    }

    fn checkAccessorThis(self: *Self, params: NodeIndex, ctx: *Ctx) Error!void {
        if (!self.tsRulesOn(ctx)) return;
        const tree = self.tree;
        for (tree.extra(tree.data(params).formal_parameters.items)) |item| {
            const pattern = tree.data(item).formal_parameter.pattern;
            if (tree.data(pattern) != .ts_this_parameter) continue;
            // tsc 的 checker 不进 `with` 的 body
            if (insideWithBody(ctx, pattern)) return;
            const message = "'get' and 'set' accessors cannot declare 'this' parameters.";
            try self.report(pattern, message, .{ .code = 2784 });
            return;
        }
    }

    /// https://tc39.es/ecma262/#sec-with-statement-static-semantics-early-errors
    pub fn enter_with_statement(
        self: *Self,
        _: ast.WithStatement,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (isStrict(ctx)) {
            try self.report(node, "'with' statements are not allowed in strict mode.", .{});
        }
        // tsc 另有一条与严格模式无关的：`with` 的 body 里符号都是 any。body 里的 `with`
        // 不进这条 —— 那条语句在 body 范围内，tsc 的 checker 不进去（只有 1101 照报）。
        if (self.tsRulesOn(ctx) and !insideWithBody(ctx, node)) {
            const message = "The 'with' statement is not supported. All symbols in a" ++
                " 'with' block will have type 'any'.";
            try self.report(node, message, .{ .code = 2410 });
        }
    }

    /// https://tc39.es/ecma262/#sec-for-in-and-for-of-statements-static-semantics-early-errors
    pub fn enter_for_of_statement(
        self: *Self,
        stmt: ast.ForOfStatement,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (stmt.await and !ctx.tree.isTs()) {
            const tags = [_]ast.NodeTag{ .static_block, .function, .arrow_function_expression };
            const holder = enclosing(ctx, &tags);
            if (holder != null and holder.? == .static_block) {
                const message = "'for await' loops cannot be used inside a class static block.";
                try self.report(node, message, .{});
            }
        }
        try self.checkForInOfInitializer(ctx, node, stmt.left, false);
        if (isStrict(ctx)) try self.checkAssignTargetEvalArguments(stmt.left, ctx);
    }

    /// https://tc39.es/ecma262/#sec-for-in-and-for-of-statements-static-semantics-early-errors
    pub fn enter_for_in_statement(
        self: *Self,
        stmt: ast.ForInStatement,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        try self.checkForInOfInitializer(ctx, node, stmt.left, true);
        if (isStrict(ctx)) try self.checkAssignTargetEvalArguments(stmt.left, ctx);
    }

    pub fn enter_variable_declaration(
        self: *Self,
        decl: ast.VariableDeclaration,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if ((decl.kind == .using or decl.kind == .await_using) and
            ctx.tree.source_type == .script and isAtProgramLevel(ctx))
        {
            const message = "'{s}' declarations are not allowed at the top level of a script";
            try self.report(node, try self.fmt(message, .{decl.kind.toString()}), .{});
        }
    }

    pub fn enter_break_statement(
        self: *Self,
        stmt: ast.BreakStatement,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (stmt.label != .null) {
            _ = try self.jumpTarget(stmt.label, node, ctx, "break");
        } else if (!isInsideJumpTarget(ctx, true)) {
            const message = "A 'break' statement can only be used within an enclosing iteration" ++
                " or switch statement.";
            try self.report(node, message, .{});
        }
    }

    pub fn enter_continue_statement(
        self: *Self,
        stmt: ast.ContinueStatement,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (stmt.label != .null) {
            const body = try self.jumpTarget(stmt.label, node, ctx, "continue") orelse
                return;
            const target = ctx.tree.data(body);
            if (!target.isIteration() and target != .labeled_statement) {
                const name = labelName(ctx.tree, stmt.label);
                try self.report(node, continue_label_message, .{
                    .help = try self.fmt("Label '{s}' does not mark a loop", .{name}),
                });
            }
        } else if (!isInsideJumpTarget(ctx, false)) {
            const message = "A 'continue' statement can only be used within an enclosing" ++
                " iteration statement.";
            try self.report(node, message, .{});
        }
    }

    const continue_label_message = "A 'continue' statement can only jump to a label of an" ++
        " enclosing iteration statement.";

    /// https://tc39.es/ecma262/#sec-labelled-statements-static-semantics-early-errors
    pub fn enter_labeled_statement(
        self: *Self,
        stmt: ast.LabeledStatement,
        _: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        const name = labelName(ctx.tree, stmt.label);
        var iter = ctx.path.ancestors();
        _ = iter.next(); // skip self
        while (iter.next()) |i| {
            const data = ctx.tree.data(i);
            if (data == .labeled_statement) {
                if (eql(u8, labelName(ctx.tree, data.labeled_statement.label), name)) {
                    const message = try self.fmt("Duplicate label '{s}'.", .{name});
                    try self.report(stmt.label, message, .{});
                }
            }
            if (isFunctionBoundary(data)) break;
        }
    }

    /// Per section 14.12, the CaseBlock grammar permits at most one DefaultClause.
    pub fn enter_switch_statement(
        self: *Self,
        stmt: ast.SwitchStatement,
        _: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (self.tsRulesOn(ctx)) try ts_rules.checkSwitchOverloads(self.tree, self.allocator, ctx, stmt);

        var first_default: ?NodeIndex = null;
        for (ctx.tree.extra(stmt.cases)) |child| {
            if (ctx.tree.data(child).switch_case.@"test" != .null) continue;
            const first = first_default orelse {
                first_default = child;
                continue;
            };
            const message =
                "A 'default' clause cannot appear more than once in a 'switch' statement.";
            try self.report(child, message, .{
                .labels = try self.labels(&.{self.label(first, "first 'default' clause here")}),
            });
        }
    }

    /// 一个可能与同名 namespace 合并的 class 声明，成员表的判定归 ts_rules
    pub fn enter_class(self: *Self, _: ast.Class, node: NodeIndex, ctx: *Ctx) Error!void {
        if (self.tsRulesOn(ctx)) try self.ts_merged.declare(self.tree, self.allocator, ctx, node, .class);
    }

    /// 一个可能与同名 namespace 合并的 enum 声明，成员表的判定归 ts_rules
    pub fn enter_ts_enum_declaration(
        self: *Self,
        _: ast.TSEnumDeclaration,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (self.tsRulesOn(ctx)) try self.ts_merged.declare(self.tree, self.allocator, ctx, node, .enumeration);
    }

    /// 一个可能与同名 class / enum / function 合并的 namespace 声明
    pub fn enter_ts_module_declaration(
        self: *Self,
        _: ast.TSModuleDeclaration,
        node: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        if (self.tsRulesOn(ctx)) try self.ts_merged.declare(self.tree, self.allocator, ctx, node, .namespace);
    }

    /// https://tc39.es/ecma262/#sec-class-definitions-static-semantics-early-errors
    pub fn enter_class_body(
        self: *Self,
        body: ast.ClassBody,
        _: NodeIndex,
        ctx: *Ctx,
    ) Error!void {
        const children = ctx.tree.extra(body.body);
        var first_constructor: ?NodeIndex = null;

        for (children, 0..) |child, j| {
            const child_data = ctx.tree.data(child);

            // a body-less method is a ts overload, abstract, or ambient signature
            if (child_data == .method_definition) {
                const method = child_data.method_definition;
                const has_body = ctx.tree.data(method.value).function.body != .null;
                if (method.kind == .constructor and has_body) {
                    if (first_constructor) |first| {
                        const first_label = self.label(first, "first constructor here");
                        const message = "Multiple constructor implementations are not allowed.";
                        try self.report(method.key, message, .{
                            .labels = try self.labels(&.{first_label}),
                        });
                    } else {
                        first_constructor = method.key;
                    }
                }
            }

            const name_j = privateElementName(ctx.tree, child_data) orelse continue;
            const kind_j = privateElementKind(ctx.tree, child_data);

            for (children[0..j]) |prev| {
                const prev_data = ctx.tree.data(prev);
                const name_i = privateElementName(ctx.tree, prev_data) orelse continue;
                if (!eql(u8, name_i, name_j)) continue;

                const kind_i = privateElementKind(ctx.tree, prev_data);
                const same_static =
                    privateElementIsStatic(prev_data) == privateElementIsStatic(child_data);
                if (privateElementsPair(kind_i, kind_j) and same_static) continue;

                try self.report(child, try self.fmt("Duplicate private name '#{s}'", .{name_j}), .{
                    .labels = try self.labels(&.{self.label(prev, "first declared here")}),
                });
                break;
            }
        }

        if (self.tsRulesOn(ctx)) try ts_rules.checkOverloads(self.tree, self.allocator, ctx, children);
    }

    const PrivateElementKind = enum { field, method, signature, getter, setter };

    fn privateElementName(tree: *const ast.Tree, data: ast.NodeData) ?[]const u8 {
        const key = switch (data) {
            inline .property_definition, .method_definition => |element| element.key,
            else => return null,
        };
        return switch (tree.data(key)) {
            .private_identifier => |id| tree.string(id.name),
            else => null,
        };
    }

    fn privateElementKind(tree: *const ast.Tree, data: ast.NodeData) PrivateElementKind {
        return switch (data) {
            .method_definition => |method| switch (method.kind) {
                .get => .getter,
                .set => .setter,
                else => if (tree.data(method.value).function.body == .null)
                    .signature
                else
                    .method,
            },
            else => .field,
        };
    }

    fn privateElementsPair(a: PrivateElementKind, b: PrivateElementKind) bool {
        return switch (a) {
            .getter => b == .setter,
            .setter => b == .getter,
            .signature => b == .signature or b == .method,
            .method => b == .signature,
            .field => false,
        };
    }

    fn privateElementIsStatic(data: ast.NodeData) bool {
        return switch (data) {
            inline .property_definition, .method_definition => |element| element.static,
            else => false,
        };
    }

    // 15.7.7 AllPrivateIdentifiersValid
    fn checkPrivateName(self: *Self, node: NodeIndex, ctx: *Ctx) Error!void {
        const name = ctx.tree.string(ctx.tree.data(node).private_identifier.name);
        var iter = ctx.path.ancestors();
        while (iter.next()) |i| {
            if (ctx.tree.data(i) != .class_body) continue;
            for (ctx.tree.extra(ctx.tree.data(i).class_body.body)) |child| {
                const declared = privateElementName(ctx.tree, ctx.tree.data(child)) orelse continue;
                if (eql(u8, declared, name)) return;
            }
        }
        const message = "Private field '#{s}' must be declared in an enclosing class";
        try self.report(node, try self.fmt(message, .{name}), .{});
    }

    // The overload rules are TypeScript's own, so they live in their own layer; a
    // container hands it the children that share one scope.

    pub fn enter_program(self: *Self, program: ast.Program, _: NodeIndex, ctx: *Ctx) Error!void {
        if (self.tsRulesOn(ctx)) try ts_rules.checkOverloads(self.tree, self.allocator, ctx, ctx.tree.extra(program.body));
    }

    pub fn enter_function_body(self: *Self, body: ast.FunctionBody, _: NodeIndex, ctx: *Ctx) Error!void {
        if (self.tsRulesOn(ctx)) try ts_rules.checkOverloads(self.tree, self.allocator, ctx, ctx.tree.extra(body.body));
    }

    pub fn enter_block_statement(self: *Self, block: ast.BlockStatement, _: NodeIndex, ctx: *Ctx) Error!void {
        if (self.tsRulesOn(ctx)) try ts_rules.checkOverloads(self.tree, self.allocator, ctx, ctx.tree.extra(block.body));
    }

    pub fn enter_static_block(self: *Self, block: ast.StaticBlock, _: NodeIndex, ctx: *Ctx) Error!void {
        if (self.tsRulesOn(ctx)) try ts_rules.checkOverloads(self.tree, self.allocator, ctx, ctx.tree.extra(block.body));
    }

    pub fn enter_ts_interface_body(self: *Self, body: ast.TSInterfaceBody, _: NodeIndex, ctx: *Ctx) Error!void {
        if (self.tsRulesOn(ctx)) {
            try ts_rules.checkSignatureOverloads(self.tree, self.allocator, ctx, ctx.tree.extra(body.body));
        }
    }

    pub fn enter_ts_type_literal(self: *Self, literal: ast.TSTypeLiteral, _: NodeIndex, ctx: *Ctx) Error!void {
        if (self.tsRulesOn(ctx)) {
            try ts_rules.checkSignatureOverloads(self.tree, self.allocator, ctx, ctx.tree.extra(literal.members));
        }
    }

    pub fn enter_ts_module_block(self: *Self, block: ast.TSModuleBlock, _: NodeIndex, ctx: *Ctx) Error!void {
        if (self.tsRulesOn(ctx)) try ts_rules.checkOverloads(self.tree, self.allocator, ctx, ctx.tree.extra(block.body));
    }

    fn checkStrictReserved(
        self: *Self,
        name: []const u8,
        node: NodeIndex,
        ctx: *Ctx,
        comptime as_what: []const u8,
    ) Error!void {
        if (!isStrict(ctx)) return;
        const tag = literals.strictReservedTag(name) orelse return;
        // 同一个名字 tsc 只有一个 binder 判据（`checkContextualIdentifier`），绑定、引用、
        // 标签三处都报 1212/1213/1214，不区分所在位置；类体与外部模块各换一条尾巴。
        // 它同样只对“整份文件没有解析错误”生效，所以与类型位读同一份事实。
        if (self.tsRulesOn(ctx)) {
            if (self.hasParseError()) return;
            const context = self.strictIdentifierContext(ctx) orelse return;
            const diagnostic = try literals.strictIdentifierDiagnostic(self.allocator, tag, context);
            try self.report(node, diagnostic.message, .{
                .code = diagnostic.code,
                .checker_grammar = true,
            });
            return;
        }
        const message = "'{s}' is a reserved word in strict mode and cannot be used as " ++ as_what;
        try self.report(node, try self.fmt(message, .{name}), .{});
    }

    // 14.7.5.1 allows one ForBinding and, outside annex B 3.5, no initializer
    fn checkForInOfInitializer(
        self: *Self,
        ctx: *Ctx,
        statement: NodeIndex,
        left: NodeIndex,
        comptime is_for_in: bool,
    ) Error!void {
        try self.checkForHeadTypeAnnotation(ctx, statement, left, is_for_in);
        if (is_for_in) try self.checkForInDestructuringPattern(ctx, left);
        if (ctx.tree.data(left) != .variable_declaration) return;
        const decl = ctx.tree.data(left).variable_declaration;
        const declarators = ctx.tree.extra(decl.declarators);

        if (declarators.len > 1) {
            const message = "Only a single variable declaration is allowed in a 'for..." ++
                (if (is_for_in) "in" else "of") ++ "' statement.";
            return self.report(left, message, .{});
        }
        if (!isStrict(ctx)) return;
        for (declarators) |child| {
            const declarator = ctx.tree.data(child).variable_declarator;
            if (declarator.init == .null) continue;
            if (static_semantics.isAnnexBForInHead(ctx.tree, decl.kind, declarator.id, is_for_in)) {
                const message =
                    "The variable declaration of a 'for...in' statement cannot have an initializer.";
                return self.report(child, message, .{ .help = "Remove the initializer" });
            }
        }
    }

    /// TS2404 / TS2483：tsc 的 checker grammar 规则，`for...in` / `for...of` 的
    /// 声明位不能带类型注解。tsc 在 ambient 首条非声明语句（已报 TS1036）、for-in
    /// 的 using、多 declarator 与带初始化式之后才检查注解，那些形态都让位；锚在
    /// 声明 id 的起点，不是 `:` 或整个 declarator。和 TS2491 一样：文件有解析错时
    /// 让位，`with` 的 body 里不报，JS 只在开启 TS 规则时判。
    fn checkForHeadTypeAnnotation(
        self: *Self,
        ctx: *Ctx,
        statement: NodeIndex,
        left: NodeIndex,
        comptime is_for_in: bool,
    ) Error!void {
        if (!self.tsRulesOn(ctx) or self.hasParseError() or insideWithBody(ctx, left)) return;
        if (chargedAmbientStatement(ctx, statement)) return;
        const decl = switch (ctx.tree.data(left)) {
            .variable_declaration => |decl| decl,
            else => return,
        };
        if (is_for_in and (decl.kind == .using or decl.kind == .await_using)) return;
        const declarators = ctx.tree.extra(decl.declarators);
        if (declarators.len != 1) return;
        const declarator = ctx.tree.data(declarators[0]).variable_declarator;
        if (declarator.init != .null) return;
        const annotation = bindingTypeAnnotation(self.tree.data(declarator.id));
        if (annotation == .null) return;
        var span = self.tree.span(declarator.id);
        // id 节点带注解时 span 含 `: T`，tsc 锚在名字或图案本身
        span.end = self.tree.span(annotation).start;
        const message = if (is_for_in)
            "The left-hand side of a 'for...in' statement cannot use a type annotation."
        else
            "The left-hand side of a 'for...of' statement cannot use a type annotation.";
        try self.tree.addDiagnostic(.{
            .message = message,
            .span = span,
            .layer = .semantic,
            .code = if (is_for_in) 2404 else 2483,
            .checker_grammar = true,
        });
    }

    /// TS2491：tsc 的 checker grammar 规则，`for...in` 的左边不能是解构图案。
    /// 表达式位的图案已在 parser 里转成 `array_pattern` / `object_pattern`；
    /// 声明位只看第一个 declarator（多声明由 TS1091 报），锚在整个图案上。
    /// 和所有 checker grammar 规则一样：文件有解析错误时让位，`with` 的 body 里不报，
    /// JS 只在开启 TS 规则时判。tsc 实测 `for (const [x] in a)` 同样报这一条。
    fn checkForInDestructuringPattern(self: *Self, ctx: *Ctx, left: NodeIndex) Error!void {
        if (!self.tsRulesOn(ctx) or self.hasParseError() or insideWithBody(ctx, left)) return;
        const pattern: NodeIndex = switch (ctx.tree.data(left)) {
            .variable_declaration => |decl| blk: {
                const declarators = ctx.tree.extra(decl.declarators);
                if (declarators.len == 0) return;
                const id = ctx.tree.data(declarators[0]).variable_declarator.id;
                break :blk switch (ctx.tree.data(id)) {
                    .array_pattern, .object_pattern => id,
                    else => return,
                };
            },
            .array_pattern, .object_pattern => left,
            else => return,
        };
        const message =
            "The left-hand side of a 'for...in' statement cannot be a destructuring pattern.";
        // 图案节点带类型注解时 span 含 `: T`，tsc 的 TS2491 只覆盖图案本身
        var span = self.tree.span(pattern);
        const annotation = bindingTypeAnnotation(self.tree.data(pattern));
        if (annotation != .null) span.end = self.tree.span(annotation).start;
        try self.tree.addDiagnostic(.{
            .message = message,
            .span = span,
            .layer = .semantic,
            .code = 2491,
            .checker_grammar = true,
        });
    }

    fn checkAssignTargetEvalArguments(self: *Self, node: NodeIndex, ctx: *Ctx) Error!void {
        if (node == .null) return;
        switch (ctx.tree.data(node)) {
            .identifier_reference => try self.checkEvalArguments(node, node, ctx),
            inline .array_pattern, .object_pattern => |pattern, tag| {
                const nested = if (tag == .array_pattern) pattern.elements else pattern.properties;
                for (ctx.tree.extra(nested)) |child| {
                    try self.checkAssignTargetEvalArguments(child, ctx);
                }
                try self.checkAssignTargetEvalArguments(pattern.rest, ctx);
            },
            .binding_property => |p| try self.checkAssignTargetEvalArguments(p.value, ctx),
            .assignment_pattern => |ap| try self.checkAssignTargetEvalArguments(ap.left, ctx),
            .binding_rest_element => |r| try self.checkAssignTargetEvalArguments(r.argument, ctx),
            else => {},
        }
    }

    fn checkEvalArguments(self: *Self, target: NodeIndex, node: NodeIndex, ctx: *Ctx) Error!void {
        const name = switch (ctx.tree.data(target)) {
            .identifier_reference => |id| ctx.tree.string(id.name),
            else => return,
        };
        if (!lexical.isEvalOrArguments(name)) return;
        try self.report(node, try self.fmt("Cannot assign to '{s}' in strict mode", .{name}), .{});
    }

    const SuperHome = union(enum) {
        function: ?NodeIndex,
        class_element,
        none,
    };

    fn superHome(ctx: *Ctx, above: *traverser.NodePath.AncestorIterator) SuperHome {
        var child: NodeIndex = .null;
        while (above.next()) |i| : (child = i) {
            switch (ctx.tree.data(i)) {
                .function => return .{ .function = above.next() },
                .property_definition => |field| if (field.value == child) return .class_element,
                .static_block => return .class_element,
                else => {},
            }
        }
        return .none;
    }

    fn isSuperPropertyValid(ctx: *Ctx) bool {
        var above = ctx.path.ancestors();
        const parent = switch (superHome(ctx, &above)) {
            .function => |parent| parent orelse return false,
            .class_element => return true,
            .none => return false,
        };
        return switch (ctx.tree.data(parent)) {
            .method_definition => true,
            .object_property => |prop| prop.method or prop.kind != .init,
            else => false,
        };
    }

    fn isAtProgramLevel(ctx: *Ctx) bool {
        const parent = ctx.path.parent() orelse return true;
        return switch (ctx.tree.data(parent)) {
            .program, .ts_module_block => true,
            else => false,
        };
    }

    fn isFunctionBoundary(data: ast.NodeData) bool {
        return switch (data) {
            .function, .arrow_function_expression, .static_block => true,
            else => false,
        };
    }

    fn isInsideJumpTarget(ctx: *Ctx, comptime or_switch: bool) bool {
        var iter = ctx.path.ancestors();
        while (iter.next()) |i| {
            const data = ctx.tree.data(i);
            if (data.isIteration()) return true;
            if (or_switch and isSwitch(data)) return true;
            if (isFunctionBoundary(data)) return false;
        }
        return false;
    }

    // the body a labelled jump lands in, or `null` once a missing target is reported
    fn jumpTarget(
        self: *Self,
        label_node: NodeIndex,
        node: NodeIndex,
        ctx: *Ctx,
        comptime keyword: []const u8,
    ) Error!?NodeIndex {
        const name = labelName(ctx.tree, label_node);
        var crossed_boundary = false;
        var iter = ctx.path.ancestors();
        while (iter.next()) |i| {
            const data = ctx.tree.data(i);
            if (data == .labeled_statement) {
                const statement = data.labeled_statement;
                if (eql(u8, labelName(ctx.tree, statement.label), name)) {
                    if (!crossed_boundary) return statement.body;
                    const message = "A '" ++ keyword ++ "' statement cannot jump to label '{s}'" ++
                        " across a function boundary";
                    try self.report(node, try self.fmt(message, .{name}), .{});
                    return null;
                }
            }
            if (isFunctionBoundary(data)) crossed_boundary = true;
        }
        try self.report(node, try self.fmt("Cannot find label '{s}'", .{name}), .{
            .help = if (comptime eql(u8, keyword, "break"))
                "A 'break' statement can only jump to a label of an enclosing statement."
            else
                continue_label_message,
        });
        return null;
    }

    fn labelName(tree: *const ast.Tree, label_node: NodeIndex) []const u8 {
        return tree.string(tree.data(label_node).label_identifier.name);
    }

    fn enclosingParameters(ctx: *Ctx) ?ast.FormalParameters {
        const tags = [_]ast.NodeTag{ .formal_parameters, .function, .arrow_function_expression };
        return switch (enclosing(ctx, &tags) orelse return null) {
            .formal_parameters => |params| params,
            else => null,
        };
    }

    fn moduleExportName(tree: *const ast.Tree, node: NodeIndex) []const u8 {
        return switch (tree.data(node)) {
            inline .identifier_name, .identifier_reference => |id| tree.string(id.name),
            .string_literal => |lit| tree.string(lit.value),
            else => "",
        };
    }

    // `export import x = y.z` is an alias
    fn exportForm(flags: Symbol.Flags, ctx: *Ctx) ExportForm {
        if (flags.intersects(Symbol.any_import)) return .alias;
        const declaration = ctx.tree.data(ctx.path.parent().?);
        const signature = declaration == .function and declaration.function.body == .null;
        return .{ .declaration = .{
            .counted = !flags.interface and !signature,
            .reportable = !signature,
        } };
    }

    fn defaultExportForm(tree: *const ast.Tree, declaration: NodeIndex) ExportForm {
        return .{ .declaration = switch (tree.data(declaration)) {
            .ts_interface_declaration => .{ .counted = false },
            .function => |func| .{ .counted = func.body != .null, .reportable = func.body != .null },
            .class => .{},
            else => return .default_expression,
        } };
    }

    fn checkDuplicateWithAttributes(self: *Self, attributes: ast.IndexRange) Error!void {
        const tree = self.tree;
        const items = tree.extra(attributes);
        for (items, 0..) |attribute, i| {
            const key_node = tree.data(attribute).import_attribute.key;
            const key = static_semantics.propName(tree, key_node) orelse continue;
            for (items[0..i]) |prev_attribute| {
                const prev_node = tree.data(prev_attribute).import_attribute.key;
                const prev_key = static_semantics.propName(tree, prev_node) orelse continue;
                if (!key.eql(prev_key.name)) continue;
                const name = if (!prev_key.is_string_literal) prev_key.name else key.name;
                const message = try self.fmt("Duplicate import attribute '{s}'", .{name});
                try self.report(key_node, message, .{
                    .labels = try self.labels(&.{self.label(prev_node, "first used here")}),
                });
                break;
            }
        }
    }

    /// 当前声明直接所在的 `declare global` 体（没有就是 `null`）。嵌套 namespace 里的
    /// 声明不算：tsc 只对 module block 的直接成员套这条豁免。
    fn globalAugmentationOf(ctx: *const Ctx) ?NodeIndex {
        var iter = ctx.path.ancestors();
        _ = iter.next(); // 声明自己
        var seen_block = false;
        while (iter.next()) |ancestor| {
            const data = ctx.tree.data(ancestor);
            if (!seen_block) {
                if (data != .ts_module_block) continue;
                seen_block = true;
                continue;
            }
            return if (data == .ts_global_declaration) ancestor else null;
        }
        return null;
    }

    /// 一个 namespace 体的导出表：tsc 只在同一个体里把导出与本地声明并进同一个符号，
    /// 跨体是两张表，所以键就是这个体。
    fn namespaceExports(self: *Self, block: NodeIndex) Error!*ts_rules.Exports {
        const gop = try self.ts_namespace_exports.getOrPut(self.allocator, block);
        if (!gop.found_existing) gop.value_ptr.* = .{};
        return gop.value_ptr;
    }

    /// namespace 体里没写 export 的声明。ambient 体里没有 `export {}` 时它们其实也导出
    /// （tsc 的 `getEffectiveDeclarationFlags`），其余按本地记；两者都只喂 TS2395。
    fn recordNamespaceLocal(self: *Self, name: []const u8, node: NodeIndex, ctx: *Ctx) Error!void {
        const binding = ctx.symbols.pending;
        const owner = ctx.scope.get(binding.scope);
        if (owner.kind != .ts_module) return;
        const exports = try self.namespaceExports(owner.node);
        const index = @backingInt(binding.scope);
        // `declare global` 的直接成员 tsc 不按隐式导出算
        const export_context = globalAugmentationOf(ctx) == null and
            index < ctx.symbols.export_contexts.items.len and
            ctx.symbols.export_contexts.items[index];
        if (export_context) {
            try exports.recordExportedShape(self.allocator, name, node, self.tree.span(node), binding.flags);
        } else {
            try exports.recordLocal(self.allocator, name, node, binding);
        }
    }

    /// 具名 `export default` 声明按本地名并进同名符号，tsc 的本地符号同时也带默认面。
    fn recordDefaultDeclaration(self: *Self, name: []const u8, node: NodeIndex, ctx: *Ctx) Error!void {
        if (!ctx.tree.isModule()) return;
        try self.ts_exports.recordDefaultDeclaration(
            self.allocator,
            self.tree,
            name,
            node,
            ctx.symbols.pending.flags,
        );
    }

    fn recordExportedName(
        self: *Self,
        name: []const u8,
        node: NodeIndex,
        ctx: *Ctx,
        form: ExportForm,
    ) Error!void {
        // https://tc39.es/ecma262/#sec-module-semantics-static-semantics-early-errors
        if (!ctx.tree.isTs()) {
            if (!ctx.tree.isModule() or ctx.inTsNamespace()) return;
            const gop = try self.exported_names.getOrPut(self.allocator, name);
            if (gop.found_existing) {
                try self.reportDuplicateExport(name, gop.value_ptr.*, node);
            } else {
                gop.value_ptr.* = node;
            }
            return;
        }
        if (!self.tsRulesOn(ctx)) return;
        const kind: ts_rules.ExportKind = form;
        const decl: ts_rules.Exports.ExportDecl = if (form == .declaration) form.declaration else .{};
        const exports = if (ctx.inTsNamespace()) blk: {
            if (exportGlobalBlock(ctx, node)) |block| {
                const entry = try self.ts_module_exports.getOrPut(self.allocator, block);
                if (!entry.found_existing) entry.value_ptr.* = .{};
                break :blk entry.value_ptr;
            }
            // namespace 体只喂 TS2395/TS2652：`export =` 与 `export default` 在体里不合法
            if (kind != .declaration) return;
            const binding = ctx.symbols.pending;
            const owner = ctx.scope.get(binding.scope);
            if (owner.kind != .ts_module) return;
            break :blk try self.namespaceExports(owner.node);
        } else blk: {
            if (!ctx.tree.isModule()) return;
            break :blk &self.ts_exports;
        };
        try exports.record(self.allocator, ctx, name, node, kind, decl);
    }

    fn exportGlobalBlock(ctx: *const Ctx, node: NodeIndex) ?NodeIndex {
        const tree = ctx.tree;
        const depth: usize = switch (tree.data(node)) {
            .export_specifier => 2,
            .binding_identifier => if (tree.data(ctx.path.parent().?) == .ts_import_equals_declaration) 3 else return null,
            else => 1,
        };
        const block = ctx.path.ancestor(depth) orelse return null;
        if (tree.data(block) != .ts_module_block) return null;
        const owner = ctx.path.ancestor(depth + 1) orelse return null;
        return if (tree.data(owner) == .ts_global_declaration) owner else null;
    }

    fn hasModuleSyntax(self: *Self) bool {
        if (self.module_syntax == null) {
            const body = self.tree.extra(self.tree.data(self.tree.root).program.body);
            self.module_syntax = binder.hasModuleSyntax(self.tree, body);
        }
        return self.module_syntax.?;
    }

    pub fn checkExports(self: *Self, ctx: *const Ctx) Error!void {
        const symbols = &ctx.symbols;
        var late: std.ArrayList(ast.Diagnostic) = .empty;
        defer late.deinit(self.allocator);
        // 文件级事实：顶层有 import / export 才是外部模块，顶层 `declare module "x"`
        // 因此是模块增强而不是 ambient module 声明。这个事实只有整份文件读完后成立，
        // 解析目标（sourceType）不是它——maat 对所有 `.ts` 都传 `.module`。判定本身
        // 留在 syntax/ts，这里只把事实交过去。
        if (self.tree.isTs()) {
            try ts_syntax.checkFilePlacement(self.tree, self.hasModuleSyntax(), &late);
            for (self.ts_module_exports.values()) |*exports| try exports.checkCollisions(self.tree, self.allocator, &late);
            for (self.ts_import_aliases.items) |node| {
                try ts_rules.checkImportAlias(
                    self.tree,
                    self.allocator,
                    symbols,
                    &self.ts_type_aliases,
                    node,
                    &late,
                );
            }
            try self.insertLateDiagnostics(late.items, .by_span);
        }
        // 合并体在脚本里同样成立，先于模块判定
        if (self.tree.isTs()) try self.ts_merged.check(self.tree, self.allocator);
        try self.finishRedeclarations(ctx);
        if (!self.tree.isModule()) return;
        for (self.export_specifiers.items) |specifier| {
            const name = specifier.local_name;
            if (symbols.binding(scope.module_scope, name) != null) continue;
            if (symbols.binding(.root, name) != null) continue;
            const message = "Cannot export '{s}' because it is not declared in this module";
            try self.report(specifier.node, try self.fmt(message, .{name}), .{});
        }
        if (!self.tree.isTs()) return;
        // 导出表的重声明规则要等整份文件读完才判得完
        try self.ts_exports.checkRedeclaredExports(self.tree, self.allocator);
        try self.ts_exports.checkSpecifiers(self.tree, self.allocator, symbols);
        late.clearRetainingCapacity();
        try self.ts_exports.checkCollisions(self.tree, self.allocator, &late);
        try self.ts_exports.checkMixedExports(self.tree, self.allocator, &late);
        var namespaces = self.ts_namespace_exports.valueIterator();
        while (namespaces.next()) |exports| {
            try exports.checkMixedExports(self.tree, self.allocator, &late);
        }
        try self.ts_exports.checkImportConflicts(self.tree, self.allocator, symbols, ctx.scope.scopes.items, &late);
        try self.insertLateDiagnostics(late.items, .by_span);
    }

    fn diagnosticBefore(_: void, a: ast.Diagnostic, b: ast.Diagnostic) bool {
        if (a.span.start != b.span.start) return a.span.start < b.span.start;
        if (a.span.end != b.span.end) return a.span.end < b.span.end;
        return a.code < b.code;
    }

    pub fn checkDecorators(self: *Self, ctx: *const Ctx) Error!void {
        // JS 的 jsDiagnostic 在 auto 下仍有效；off 则显式关闭这条规则。
        if (!self.tsRulesOn(ctx) and !(self.ts_rules == .auto and !self.tree.isTs())) return;
        var reports: std.ArrayList(ast.Diagnostic) = .empty;
        defer reports.deinit(self.allocator);
        try ts_rules.checkDecorators(self.tree, &reports, self.hasParseError());
        try self.insertLateDiagnostics(reports.items, .before_same_start);
    }

    const MergeOrder = enum { by_span, before_same_start };

    /// 文件级规则插回源码位置，不重排已经发出的诊断。
    fn insertLateDiagnostics(self: *Self, late: []ast.Diagnostic, order: MergeOrder) Error!void {
        if (late.len == 0) return;
        std.mem.sort(ast.Diagnostic, late, {}, diagnosticBefore);
        const diagnostics = &self.tree.diagnostics;
        var earlier = diagnostics.items.len;
        try diagnostics.resize(self.allocator, earlier + late.len);
        var pending = late.len;
        while (pending > 0) {
            const at = earlier + pending - 1;
            if (earlier > 0 and switch (order) {
                .by_span => diagnosticBefore({}, late[pending - 1], diagnostics.items[earlier - 1]),
                .before_same_start => late[pending - 1].span.start <= diagnostics.items[earlier - 1].span.start,
            }) {
                earlier -= 1;
                diagnostics.items[at] = diagnostics.items[earlier];
            } else {
                pending -= 1;
                diagnostics.items[at] = late[pending];
            }
        }
    }

    fn reportDuplicateExport(
        self: *Self,
        name: []const u8,
        first: NodeIndex,
        again: NodeIndex,
    ) Error!void {
        std.debug.assert(self.tree.span(first).start < self.tree.span(again).start);
        try self.report(again, try self.fmt("Duplicate export '{s}'", .{name}), .{
            .labels = try self.labels(&.{
                self.label(first, "first exported here"),
                self.label(again, "exported again here"),
            }),
        });
    }

    fn reportRedeclaration(
        self: *Self,
        name: []const u8,
        node: NodeIndex,
        existing_id: binder.SymbolId,
        ctx: *Ctx,
    ) Error!void {
        const flags = ctx.symbols.pending.flags;
        const existing = ctx.symbols.symbol(existing_id).flags;
        // `var` 与普通块里的块级声明相撞时 tsc 只报 TS2481（另一条规则），不是重声明；
        // 先声明 `var` 后声明 `let` 的写法也走同一条，不能按访问顺序漏判
        const var_and_block = (flags.isHoistingVar() and existing.block_scoped_var) or
            (flags.block_scoped_var and existing.isHoistingVar());
        if (var_and_block) {
            const block_scope = if (flags.block_scoped_var)
                ctx.symbols.pending.scope
            else
                ctx.symbols.symbol(existing_id).scope;
            if (!sharesBlockScopedScope(ctx, block_scope)) return;
        }
        // TS 里不同表的声明不构成重声明：跨表的名字解析由 TS2481 判，其余跨表冲突 tsc 不报。
        // 非简单 catch 参数与体内 `var`/函数的冲突是 ECMAScript 早错误，不按表失配压掉。
        var table_mismatch = false;
        if (self.tsRulesOn(ctx)) {
            const existing_scope = ctx.scope.get(ctx.symbols.symbol(existing_id).scope);
            const catch_early = existing.catch_var and
                !binder.isSimpleCatch(ctx.tree, existing_scope);
            // JS 里块级 function/class 与穿透该块的 `var` 重名是 ECMAScript early error，
            // 不因打开 TS 规则被跨表压掉；TS 文件继续按 tsc 的表模型沉默
            const block_lexical_early = !ctx.tree.isTs() and
                ((flags.isHoistingVar() and (existing.function or existing.class) and
                    existing_scope.kind == .block) or
                    ((flags.function or flags.class) and existing.isHoistingVar() and
                        ctx.scope.get(ctx.symbols.pending.scope).kind == .block));
            if (!catch_early and !block_lexical_early) {
                const pending_table = ts_rules.declarationTableKey(ctx, ctx.symbols.pending.scope, name);
                const existing_table = ts_rules.symbolTableKey(ctx, existing_id);
                table_mismatch = pending_table != existing_table;
            }
        }
        try self.redeclarations.append(self.allocator, .{
            .node = node,
            .existing = existing_id,
            .flags = flags,
            .table_mismatch = table_mismatch,
        });
    }

    /// tsc 的 binder 在冲突的每个相关声明位各报一条；符号表要走完整份文件才齐，统一在这里结算。
    /// 名字表既供 TS 的表冲突，也供 TS/JS 的 TS2481；JS 的重声明仍走事件闭包，免得同一声明位报两遍。
    fn finishRedeclarations(self: *Self, ctx: *const Ctx) Error!void {
        const tree = self.tree;
        const allocator = self.allocator;
        const ts_rules_on = self.tsRulesOn(ctx);
        if (self.redeclarations.items.len == 0 and !self.has_hoisting_var) return;

        var seen: SeenDiagnostics = .empty;
        defer seen.deinit(allocator);
        for (tree.diagnostics.items) |diagnostic| {
            try seen.put(allocator, .{
                .start = diagnostic.span.start,
                .end = diagnostic.span.end,
                .code = diagnostic.code,
                .message = diagnostic.message,
            }, {});
        }
        var fresh: std.ArrayList(ast.Diagnostic) = .empty;
        defer fresh.deinit(allocator);

        var tables = try ts_rules.buildHoistTables(allocator, ctx, self.hoist_decls.items);
        defer tables.deinit();
        if (ts_rules_on) try self.emitTableConflicts(&tables, &seen, &fresh);
        try ts_rules.reportHoistingVars(
            tree,
            allocator,
            ctx,
            self.hoist_decls.items,
            tables.entries,
            &fresh,
        );
        try self.settleEventGroups(ctx, if (ts_rules_on) &tables.covered else null, &seen, &fresh);
        if (fresh.items.len == 0) return;
        try self.insertLateDiagnostics(fresh.items, .by_span);
    }

    fn recordFreshDiagnostic(
        self: *Self,
        seen: *SeenDiagnostics,
        fresh: *std.ArrayList(ast.Diagnostic),
        diagnostic: ast.Diagnostic,
    ) Error!void {
        const key: DiagKey = .{
            .start = diagnostic.span.start,
            .end = diagnostic.span.end,
            .code = diagnostic.code,
            .message = diagnostic.message,
        };
        const gop = try seen.getOrPut(self.allocator, key);
        if (gop.found_existing) return;
        try fresh.append(self.allocator, diagnostic);
    }

    fn emitTableConflicts(
        self: *Self,
        tables: *const ts_rules.Tables,
        seen: *SeenDiagnostics,
        fresh: *std.ArrayList(ast.Diagnostic),
    ) Error!void {
        const tree = self.tree;
        for (tables.groups) |group| {
            if (group.conflicts.len == 0) continue;
            const kind = group.first_flags.toString();
            const article: []const u8 = switch (kind[0]) {
                'a', 'e', 'i', 'o', 'u' => "an",
                else => "a",
            };
            const first = try self.fmt(
                "'{s}' was first declared as {s} {s} here",
                .{ group.name, article, kind },
            );
            const help = try self.fmt("Rename or remove this declaration of '{s}'", .{group.name});
            const first_span = ts_rules.nameSpan(tree, group.first_node);
            for (group.conflicts) |conflict| {
                const site_span = ts_rules.nameSpan(tree, conflict.node);
                const site_name = tree.source[site_span.start..site_span.end];
                const message: []const u8 = switch (conflict.code) {
                    2567 => "Enum declarations can only merge with namespace or other enum declarations.",
                    2451 => try self.fmt("Cannot redeclare block-scoped variable '{s}'.", .{site_name}),
                    else => try self.fmt("Duplicate identifier '{s}'.", .{site_name}),
                };
                const label_slice = try self.allocator.alloc(ast.Label, 2);
                label_slice[0] = .{ .span = first_span, .message = first };
                label_slice[1] = .{ .span = site_span, .message = "cannot be redeclared here" };
                try self.recordFreshDiagnostic(seen, fresh, .{
                    .message = message,
                    .span = site_span,
                    .help = help,
                    .labels = label_slice,
                    .layer = .semantic,
                    .code = conflict.code,
                });
            }
        }
    }

    /// 表模型没结算的重声明（重复参数、JS）：按冲突事件把跨作用域的符号并成一组，
    /// 在冲突两侧各发一条。TS 里已被表模型结算（含故意压掉）的节点跳过。
    fn settleEventGroups(
        self: *Self,
        ctx: *const Ctx,
        covered: ?*const std.AutoHashMapUnmanaged(NodeIndex, void),
        seen: *SeenDiagnostics,
        fresh: *std.ArrayList(ast.Diagnostic),
    ) Error!void {
        if (self.redeclarations.items.len == 0) return;
        const tree = self.tree;
        const allocator = self.allocator;
        const symbols = &ctx.symbols;

        var node_symbol: std.AutoHashMapUnmanaged(NodeIndex, binder.SymbolId) = .empty;
        defer node_symbol.deinit(allocator);
        const ts_rules_on = self.tsRulesOn(ctx);
        for (self.redeclarations.items) |event| {
            if (ts_rules_on and event.table_mismatch) continue;
            if (covered) |map| {
                if (map.contains(event.node)) continue;
            }
            try node_symbol.put(allocator, event.node, .none);
        }
        if (node_symbol.count() == 0) return;
        for (symbols.decl_pairs.items) |pair| {
            const slot = node_symbol.getPtr(pair.node) orelse continue;
            slot.* = pair.symbol;
        }

        var node_flags: std.AutoHashMapUnmanaged(NodeIndex, Symbol.Flags) = .empty;
        defer node_flags.deinit(allocator);
        var dsu: std.AutoHashMapUnmanaged(binder.SymbolId, binder.SymbolId) = .empty;
        defer dsu.deinit(allocator);
        // 冲突对只含事件节点与该符号的首个声明；同一符号里允许并存的其它声明（如函数参数
        // 与体内 `var`）不能跟着当冲突位报出去。
        var conflict_nodes: std.AutoHashMapUnmanaged(NodeIndex, void) = .empty;
        defer conflict_nodes.deinit(allocator);
        for (self.redeclarations.items) |event| {
            if (!node_symbol.contains(event.node)) continue;
            try node_flags.put(allocator, event.node, event.flags);
            try conflict_nodes.put(allocator, event.node, {});
            try conflict_nodes.put(allocator, symbols.firstDeclOf(event.existing), {});
            const node_sym = node_symbol.get(event.node) orelse .none;
            try symbolUnion(
                allocator,
                &dsu,
                event.existing,
                if (node_sym == .none) event.existing else node_sym,
            );
        }

        const Group = struct {
            decls: std.ArrayList(NodeIndex) = .empty,
            functions: bool = false,
            has_class: bool = false,
            /// 函数组里除了 class/函数之外还有变量/枚举冲突，才是 tsc 的 2300 组
            has_conflict_decl: bool = false,
            /// 组内最晚的冲突变量声明位；函数先绑时，只有排在它之前的 class 才被
            /// tsc 的冲突诊断看见
            last_variable_start: u32 = 0,
            rep_symbol: binder.SymbolId = .none,
            rep_start: u32 = std.math.maxInt(u32),
            first_node: NodeIndex = .null,
            first_start: u32 = std.math.maxInt(u32),
        };
        var root_group: std.AutoHashMapUnmanaged(binder.SymbolId, usize) = .empty;
        defer root_group.deinit(allocator);
        var groups: std.ArrayList(Group) = .empty;
        defer {
            for (groups.items) |*group| group.decls.deinit(allocator);
            groups.deinit(allocator);
        }
        for (self.redeclarations.items) |event| {
            if (!node_symbol.contains(event.node)) continue;
            const root = try symbolFind(&dsu, allocator, event.existing);
            const gop = try root_group.getOrPut(allocator, root);
            if (!gop.found_existing) {
                gop.value_ptr.* = groups.items.len;
                try groups.append(allocator, .{});
            }
            const group = &groups.items[gop.value_ptr.*];
            if (event.flags.function) group.functions = true;
            if (event.flags.class) group.has_class = true;
            if (event.flags.block_scoped_var or event.flags.function_scoped_var or
                event.flags.regular_enum or event.flags.const_enum)
            {
                group.has_conflict_decl = true;
            }
            if (event.flags.block_scoped_var or event.flags.function_scoped_var) {
                const start = ts_rules.nameSpan(tree, event.node).start;
                if (start > group.last_variable_start) group.last_variable_start = start;
            }
        }
        for (symbols.decl_pairs.items) |pair| {
            const root = try symbolFind(&dsu, allocator, pair.symbol);
            const group_index = root_group.get(root) orelse continue;
            const group = &groups.items[group_index];
            if (!conflict_nodes.contains(pair.node)) continue;
            try group.decls.append(allocator, pair.node);
            const symbol_flags = symbols.symbol(pair.symbol).flags;
            if (symbol_flags.function) group.functions = true;
            if (symbol_flags.class) group.has_class = true;
            if (symbol_flags.block_scoped_var or symbol_flags.function_scoped_var or
                symbol_flags.regular_enum or symbol_flags.const_enum)
            {
                group.has_conflict_decl = true;
            }
            const span = ts_rules.nameSpan(tree, pair.node);
            if (span.start < group.rep_start) {
                group.rep_start = span.start;
                group.rep_symbol = pair.symbol;
            }
            if (span.start < group.first_start) {
                group.first_start = span.start;
                group.first_node = pair.node;
            }
        }

        for (groups.items) |group| {
            if (group.rep_symbol == .none or group.first_node == .null) continue;
            if (self.tsRulesOn(ctx) and group.functions and group.has_class and
                !group.has_conflict_decl) continue;
            const flags = symbols.symbol(group.rep_symbol).flags;
            const name = tree.string(symbols.symbol(group.rep_symbol).name);
            const kind = flags.toString();
            const article: []const u8 = switch (kind[0]) {
                'a', 'e', 'i', 'o', 'u' => "an",
                else => "a",
            };
            const block_scoped = flags.block_scoped_var and !group.functions;
            const diagnostic_code: u16 = if (flags.regular_enum or flags.const_enum)
                2567
            else if (block_scoped)
                2451
            else
                2300;
            const first = try self.fmt(
                "'{s}' was first declared as {s} {s} here",
                .{ name, article, kind },
            );
            const help = try self.fmt("Rename or remove this declaration of '{s}'", .{name});
            const first_span = ts_rules.nameSpan(tree, group.first_node);
            for (group.decls.items) |site| {
                const site_span = ts_rules.nameSpan(tree, site);
                const site_flags = if (node_flags.getPtr(site)) |f| f.* else Symbol.Flags{};
                if (self.tsRulesOn(ctx) and group.functions and site_flags.class and
                    site_span.start >= group.last_variable_start) continue;
                const site_name = tree.source[site_span.start..site_span.end];
                const message: []const u8 = switch (diagnostic_code) {
                    2567 => "Enum declarations can only merge with namespace or other enum declarations.",
                    2451 => try self.fmt("Cannot redeclare block-scoped variable '{s}'.", .{site_name}),
                    else => try self.fmt("Duplicate identifier '{s}'.", .{site_name}),
                };
                const label_slice = try self.allocator.alloc(ast.Label, 2);
                label_slice[0] = .{ .span = first_span, .message = first };
                label_slice[1] = .{ .span = site_span, .message = "cannot be redeclared here" };
                try self.recordFreshDiagnostic(seen, fresh, .{
                    .message = message,
                    .span = site_span,
                    .help = help,
                    .labels = label_slice,
                    .layer = .semantic,
                    .code = diagnostic_code,
                });
            }
        }
    }

    const Details = struct {
        help: ?[]const u8 = null,
        labels: []const ast.Label = &.{},
        /// Every rule here needs the symbols and scopes the binder built, so it
        /// belongs to the semantic layer unless its site says otherwise.
        layer: ast.Layer = .semantic,
        /// 规则对应的 tsc 编号；没有编号的自有诊断留 0。
        code: u16 = 0,
        /// 这条走 tsc 的 `grammarError*`，整份文件有解析错误时它不报。
        checker_grammar: bool = false,
        /// tsc 把这条放进 `parseDiagnostics`，所以注释指令抑制不了它。
        suppressible: bool = true,
    };

    fn report(self: *Self, node: NodeIndex, message: []const u8, details: Details) Error!void {
        try self.tree.addDiagnostic(.{
            .message = message,
            .span = self.tree.span(node),
            .help = details.help,
            .labels = details.labels,
            .layer = details.layer,
            .code = details.code,
            .checker_grammar = details.checker_grammar,
            .suppressible = details.suppressible,
        });
    }

    fn label(self: *const Self, node: NodeIndex, message: []const u8) ast.Label {
        return .{ .span = self.tree.span(node), .message = message };
    }

    fn labels(self: *Self, items: []const ast.Label) Error![]const ast.Label {
        return self.allocator.dupe(ast.Label, items);
    }

    fn fmt(self: *Self, comptime format: []const u8, args: anytype) Error![]u8 {
        return self.allocator.print(format, args);
    }
};

/// tsc 的 namesShareScope：块级声明在函数体 / module 块 / 源文件（以及箭头函数体的块）
/// 时，`var` 与它同属一个重声明组；普通块 / switch 块里只由 TS2481 接管。
fn sharesBlockScopedScope(ctx: *const Ctx, scope_id: scope.ScopeId) bool {
    const current = ctx.scope.get(scope_id);
    return switch (current.kind) {
        .global, .module, .function, .function_body, .static_block, .ts_module => true,
        .block => blk: {
            const parent = ctx.scope.get(current.parent);
            if (parent.kind != .function) break :blk false;
            break :blk switch (ctx.tree.data(parent.node)) {
                .arrow_function_expression => true,
                else => false,
            };
        },
        else => false,
    };
}

fn symbolFind(
    dsu: *std.AutoHashMapUnmanaged(binder.SymbolId, binder.SymbolId),
    allocator: Allocator,
    id: binder.SymbolId,
) Error!binder.SymbolId {
    var root = id;
    while (true) {
        const parent = dsu.get(root) orelse break;
        if (parent == root) break;
        root = parent;
    }
    var current = id;
    while (true) {
        const parent = dsu.get(current) orelse break;
        if (parent == current) break;
        try dsu.put(allocator, current, root);
        current = parent;
    }
    return root;
}

fn symbolUnion(
    allocator: Allocator,
    dsu: *std.AutoHashMapUnmanaged(binder.SymbolId, binder.SymbolId),
    a: binder.SymbolId,
    b: binder.SymbolId,
) Error!void {
    const root_a = try symbolFind(dsu, allocator, a);
    const root_b = try symbolFind(dsu, allocator, b);
    try dsu.put(allocator, root_a, root_a);
    try dsu.put(allocator, root_b, root_b);
    if (root_a != root_b) try dsu.put(allocator, root_a, root_b);
}

inline fn isStrict(ctx: *const Ctx) bool {
    return ctx.scope.get(ctx.scope.current).flags.strict;
}

fn strictTypeContext(ctx: *const Ctx) ?enum { class, other } {
    if (ctx.symbols.ambient) return null;
    // 绑定器也给无实现的 overload 打 ambient 标记；它并没有 `declare` 豁免。
    var in_class = false;
    var iter = ctx.path.ancestors();
    while (iter.next()) |ancestor| {
        const data = ctx.tree.data(ancestor);
        if (ts_syntax.hasDeclareModifier(data)) return null;
        if (data == .property_definition and data.property_definition.declare) return null;
        if (data == .class) in_class = true;
    }
    return if (in_class) .class else .other;
}

fn bindingTypeAnnotation(data: ast.NodeData) NodeIndex {
    return switch (data) {
        .binding_identifier => |p| p.type_annotation,
        .array_pattern => |p| p.type_annotation,
        .object_pattern => |p| p.type_annotation,
        .assignment_pattern => |p| p.type_annotation,
        else => .null,
    };
}

/// ambient 容器里第一条不声明的语句收 TS1036；tsc 在那条语句上已报过 1036 后
/// 跳过 for 头的 grammar 检查（多声明、using、初值、注解一起让位），TS2491 不在
/// 那条路径上所以照报。容器与「首条」口径跟 parser 的 `statement_reported` 一致：
/// 每个 program / block / module block / static block 各算一份，函数体开头就占掉。
fn chargedAmbientStatement(ctx: *const Ctx, node: NodeIndex) bool {
    if (!inAmbientContext(ctx)) return false;
    const parent = ctx.path.parent() orelse return false;
    const siblings: []const NodeIndex = switch (ctx.tree.data(parent)) {
        .program => |program| ctx.tree.extra(program.body),
        .block_statement => |block| ctx.tree.extra(block.body),
        .ts_module_block => |block| ctx.tree.extra(block.body),
        .static_block => |block| ctx.tree.extra(block.body),
        else => return false,
    };
    for (siblings) |sibling| {
        if (sibling == node) return true;
        if (!declaresSomething(ctx.tree.data(sibling))) return false;
    }
    return false;
}

fn inAmbientContext(ctx: *const Ctx) bool {
    if (ctx.tree.lang == .dts) return true;
    const is_ts = ctx.tree.isTs();
    var iter = ctx.path.ancestors();
    while (iter.next()) |ancestor| {
        switch (ctx.tree.data(ancestor)) {
            .variable_declaration => |decl| if (decl.declare) return true,
            .function => |func| if (func.declare and is_ts) return true,
            .class => |cls| if (cls.declare and is_ts) return true,
            .ts_enum_declaration => |decl| if (decl.declare and is_ts) return true,
            .ts_module_declaration => |decl| if (decl.declare and is_ts) return true,
            .ts_global_declaration => |decl| if (decl.declare and is_ts) return true,
            else => {},
        }
    }
    return false;
}

fn declaresSomething(data: ast.NodeData) bool {
    return data.isDeclaration() or
        data == .ts_export_assignment or
        data == .ts_namespace_export_declaration;
}

/// 节点是否落在某个 `with` 语句的 body 里。tsc 的 checker 不进 body，那里的语义诊断
/// 一条都不报；`with (import.meta) {}` 的 object 不在 body 范围内，照报。
fn insideWithBody(ctx: *const Ctx, node: NodeIndex) bool {
    const span = ctx.tree.span(node);
    var iter = ctx.path.ancestors();
    while (iter.next()) |ancestor| {
        const data = ctx.tree.data(ancestor);
        if (data != .with_statement) continue;
        const body = ctx.tree.span(data.with_statement.body);
        if (span.start >= body.start and span.end <= body.end) return true;
    }
    return false;
}

fn enclosing(ctx: *const Ctx, comptime tags: []const ast.NodeTag) ?ast.NodeData {
    const set = comptime std.EnumSet(ast.NodeTag).initMany(tags);
    var iter = ctx.path.ancestors();
    while (iter.next()) |i| {
        const data = ctx.tree.data(i);
        if (set.contains(data)) return data;
    }
    return null;
}

fn isSwitch(data: ast.NodeData) bool {
    return switch (data) {
        .switch_statement => true,
        .dialect => |node| dialect.shape(node.kind).@"switch",
        else => false,
    };
}
