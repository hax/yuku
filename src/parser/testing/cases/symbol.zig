const std = @import("std");
const parser = @import("parser");
const helpers = @import("../helpers.zig");

const ast = parser.ast;
const semantic = parser.semantic;
const SymbolId = semantic.SymbolId;
const traverser = parser.traverser;

const testing = std.testing;

test "lookup agrees with resolution when a var passes through a catch scope" {
    var a = try helpers.analyze("try {} catch (e) { { var e; e; } }", .{ .source_type = .script });
    defer a.deinit();

    var buf: [4]helpers.SymbolEntry = undefined;
    const es = a.symbolsNamed("e", &buf);
    try testing.expectEqual(@as(usize, 2), es.len);
    const catch_param = if (es[0].symbol.flags.catch_var) es[0] else es[1];
    const hoisted_var = if (es[0].symbol.flags.catch_var) es[1] else es[0];
    try testing.expect(catch_param.symbol.flags.catch_var);
    try testing.expect(hoisted_var.symbol.flags.isHoistingVar());

    const ref = try a.onlyReferenceNamed("e");
    try testing.expectEqual(catch_param.id, ref.reference.symbol);
    try testing.expectEqual(catch_param.id, a.sem.lookup(ref.reference.scope, "e", .any).?);
    try testing.expectEqual(hoisted_var.id, a.sem.binding(ref.reference.scope, "e").?);
}

test "symbolOf answers for both declaration and reference nodes" {
    var a = try helpers.analyze("let q = 1; q;", .{});
    defer a.deinit();

    const q = try a.symbolNamed("q");
    const binding_node = try a.bindingNamed("q");
    const ref_node = try a.referenceNamed("q");

    try testing.expectEqual(q.id, a.sem.symbolOf(binding_node).?);
    try testing.expectEqual(q.id, a.sem.symbolOf(ref_node).?);

    try testing.expect(a.sem.referenceOf(ref_node) != null);
    try testing.expectEqual(
        @as(?semantic.ReferenceId, null),
        a.sem.referenceOf(binding_node),
    );

    try testing.expectEqual(@as(?SymbolId, null), a.sem.symbolOf(a.tree.root));
}

test "parentOf and ancestors walk the structural tree" {
    var a = try helpers.analyze("let q = 1;", .{});
    defer a.deinit();

    const binding_node = try a.bindingNamed("q");
    const declarator = a.sem.parentOf(binding_node).?;
    try testing.expect(a.tree.data(declarator) == .variable_declarator);
    const declaration = a.sem.parentOf(declarator).?;
    try testing.expect(a.tree.data(declaration) == .variable_declaration);
    try testing.expectEqual(a.tree.root, a.sem.parentOf(declaration).?);
    try testing.expectEqual(@as(?ast.NodeIndex, null), a.sem.parentOf(a.tree.root));

    var it = a.sem.ancestors(binding_node);
    try testing.expectEqual(binding_node, it.next().?);
    try testing.expectEqual(declarator, it.next().?);
    try testing.expectEqual(declaration, it.next().?);
    try testing.expectEqual(a.tree.root, it.next().?);
    try testing.expectEqual(@as(?ast.NodeIndex, null), it.next());
}

test "lookup walks the scope chain, binding does not" {
    var a = try helpers.analyze("let outer = 1; { let inner = 2; }", .{});
    defer a.deinit();

    const outer = try a.symbolNamed("outer");
    const inner = try a.symbolNamed("inner");
    const block_scope = inner.symbol.scope;

    try testing.expectEqual(inner.id, a.sem.lookup(block_scope, "inner", .any).?);
    try testing.expectEqual(outer.id, a.sem.lookup(block_scope, "outer", .any).?);
    try testing.expectEqual(@as(?SymbolId, null), a.sem.lookup(block_scope, "missing", .any));

    try testing.expectEqual(@as(?SymbolId, null), a.sem.binding(block_scope, "outer"));
    try testing.expectEqual(inner.id, a.sem.binding(block_scope, "inner").?);
}

test "reference ids round-trip through their nodes" {
    var a = try helpers.analyze("let x = 1; function f(y) { x; y; }", .{});
    defer a.deinit();

    try testing.expect(a.sem.references.len > 0);
    for (a.sem.references, 0..) |reference, i| {
        const id: semantic.ReferenceId = @fromBackingInt(@intCast(i));
        try testing.expectEqual(id, a.sem.referenceOf(reference.node).?);
    }
}

test "every declared symbol is reachable through its scope's bindings" {
    var a = try helpers.analyze("let x = 1; function f(y) { var z; }", .{});
    defer a.deinit();

    for (a.sem.symbols, 0..) |symbol, i| {
        const found = a.sem.binding(symbol.scope, a.tree.string(symbol.name)) orelse
            return error.SymbolNotInScopeMap;
        try testing.expectEqual(@as(SymbolId, @fromBackingInt(@intCast(i))), found);
    }
}

test "member resolves a qualified name across merged bodies" {
    var a = try helpers.analyze(
        \\enum E { A }
        \\enum E { B = 1 }
        \\namespace E { export const x = 1; const y = 2; export type T = string; }
        \\namespace Outer.Inner {}
        \\const plain = 1;
    , .{ .lang = .ts });
    defer a.deinit();

    const e = (try a.symbolNamed("E")).id;
    for ([_][]const u8{ "A", "B", "x" }) |name| {
        try testing.expectEqual((try a.symbolNamed(name)).id, a.sem.member(e, name, .value).?);
    }
    try testing.expectEqual((try a.symbolNamed("T")).id, a.sem.member(e, "T", .type).?);
    try testing.expectEqual(@as(?SymbolId, null), a.sem.member(e, "T", .value));
    try testing.expectEqual(@as(?SymbolId, null), a.sem.member(e, "y", .value));

    const outer = (try a.symbolNamed("Outer")).id;
    const inner = (try a.symbolNamed("Inner")).id;
    try testing.expectEqual(inner, a.sem.member(outer, "Inner", .namespace).?);
    const plain = (try a.symbolNamed("plain")).id;
    try testing.expectEqual(@as(?SymbolId, null), a.sem.member(plain, "plain", .value));
}

test "an unnamed enum body does not attach to a body-less namespace" {
    var a = try helpers.analyzeAllowErrors(
        \\namespace N { export const x = 1 }
        \\declare namespace N;
        \\enum { A }
    , .{ .lang = .ts });
    defer a.deinit();

    const n = (try a.symbolNamed("N")).id;
    try testing.expectEqual(@as(?SymbolId, null), a.sem.member(n, "A", .type));
    try testing.expectEqual((try a.symbolNamed("x")).id, a.sem.member(n, "x", .value).?);
}

const CtxProbeVisitor = struct {
    saw_probe: bool = false,
    saw_type_ref: bool = false,
    failure: ?anyerror = null,

    pub fn enter_identifier_reference(
        self: *CtxProbeVisitor,
        id: ast.IdentifierReference,
        _: ast.NodeIndex,
        ctx: *traverser.semantic.Ctx,
    ) traverser.Action {
        if (std.mem.eql(u8, ctx.tree.string(id.name), "probe")) {
            self.saw_probe = true;
            checkProbe(ctx) catch |err| {
                self.failure = err;
            };
        }
        return .proceed;
    }

    pub fn enter_ts_type_reference(
        self: *CtxProbeVisitor,
        _: ast.TSTypeReference,
        _: ast.NodeIndex,
        ctx: *traverser.semantic.Ctx,
    ) traverser.Action {
        self.saw_type_ref = true;
        testing.expect(ctx.inTypePosition()) catch |err| {
            self.failure = err;
        };
        return .proceed;
    }

    fn checkProbe(ctx: *traverser.semantic.Ctx) !void {
        try testing.expect(!ctx.inTypePosition());
        try testing.expect(ctx.inTsNamespace());

        try testing.expectEqual(
            @as(?SymbolId, null),
            ctx.symbols.ownBinding(ctx.scope.current, "hv"),
        );
        const hv = ctx.symbols.binding(ctx.scope.current, "hv") orelse
            return error.HoistingVarInvisible;
        try testing.expect(ctx.symbols.symbol(hv).flags.function_scoped_var);
        const first = ctx.symbols.firstDeclOf(hv);
        try testing.expect(ctx.tree.data(first) == .binding_identifier);
    }
};

test "analyze without check reports nothing and builds the checked model" {
    var tree = try parser.parse(testing.allocator, "let a = 1; let a = 2; a;", .{});
    defer tree.deinit();
    try testing.expectEqual(0, tree.diagnostics.items.len);

    const unchecked = try semantic.analyze(&tree, .{ .check = false });
    try testing.expectEqual(0, tree.diagnostics.items.len);

    const checked = try semantic.analyze(&tree, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqualStrings(
        "Cannot redeclare block-scoped variable 'a'",
        tree.diagnostics.items[0].message,
    );
    try testing.expectEqual(ast.Layer.semantic, tree.diagnostics.items[0].layer);
    // 重声明类按 pair 跨 tsc 的 TS2300/TS2451/TS2567 等规则，逐 pair 钉码前保持 0
    try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);

    try testing.expectEqual(@as(usize, 1), unchecked.references.len);
    const id = unchecked.references[0].symbol;
    try testing.expect(id != .none);
    try testing.expectEqual(checked.references[0].symbol, id);
    try testing.expectEqual(@as(usize, 2), unchecked.decls(id).len);
    try testing.expectEqualSlices(ast.NodeIndex, checked.decls(id), unchecked.decls(id));
}

test "a parse problem reports at its rule's layer" {
    var lexical = try parser.parse(testing.allocator, "'unterminated", .{});
    defer lexical.deinit();
    try testing.expect(lexical.diagnostics.items.len > 0);
    try testing.expectEqual(ast.Layer.lexical, lexical.diagnostics.items[0].layer);

    // #74：缺终止符是语法规则；同一输入 tsc 报 TS1434 等，不是单一规则
    var separator = try parser.parse(testing.allocator, "x {}", .{});
    defer separator.deinit();
    try testing.expect(separator.diagnostics.items.len > 0);
    try testing.expectEqual(ast.Layer.syntax, separator.diagnostics.items[0].layer);

    var expected = try parser.parse(testing.allocator, "if (", .{});
    defer expected.deinit();
    try testing.expect(expected.diagnostics.items.len > 0);
    try testing.expectEqual(ast.Layer.syntax, expected.diagnostics.items[0].layer);
}

test "a diagnostic code pins only a confirmed rule" {
    // 三个已确认的词法映射：TS1002 / TS1160 / TS1010
    var string = try parser.parse(testing.allocator, "'unterminated", .{});
    defer string.deinit();
    try testing.expect(string.diagnostics.items.len > 0);
    try testing.expectEqual(@as(u16, 1002), string.diagnostics.items[0].code);

    var template = try parser.parse(testing.allocator, "let t = `abc", .{});
    defer template.deinit();
    try testing.expect(template.diagnostics.items.len > 0);
    try testing.expectEqual(ast.Layer.lexical, template.diagnostics.items[0].layer);
    try testing.expectEqual(@as(u16, 1160), template.diagnostics.items[0].code);

    var comment = try parser.parse(testing.allocator, "let x = 1; /* open", .{});
    defer comment.deinit();
    try testing.expect(comment.diagnostics.items.len > 0);
    try testing.expectEqual(ast.Layer.lexical, comment.diagnostics.items[0].layer);
    try testing.expectEqual(@as(u16, 1010), comment.diagnostics.items[0].code);

    // 未确认映射的词法规则保持 0
    var unconfirmed = try parser.parse(testing.allocator, "let x = 1__2;", .{});
    defer unconfirmed.deinit();
    try testing.expect(unconfirmed.diagnostics.items.len > 0);
    try testing.expectEqual(ast.Layer.lexical, unconfirmed.diagnostics.items[0].layer);
    try testing.expectEqual(@as(u16, 0), unconfirmed.diagnostics.items[0].code);

    // #74：缺终止符的分隔符错误保持 0；yuku 报缺分号而 tsc 在同输入报 TS1434
    // （`x {}` / `x y;`）或 TS2427（`interface void {}`），并非单一 tsc 规则
    var separator = try parser.parse(testing.allocator, "x y;", .{});
    defer separator.deinit();
    try testing.expect(separator.diagnostics.items.len > 0);
    try testing.expectEqual(@as(u16, 0), separator.diagnostics.items[0].code);

    // 三个已确认的 tuple 标记规则：TS5087 / TS5086 / TS5085（tsc 6.0.3 实测）
    var misplaced_rest = try parser.parse(
        testing.allocator,
        "type A = [x: ...T[]];",
        .{ .lang = .ts },
    );
    defer misplaced_rest.deinit();
    try testing.expectEqual(@as(usize, 1), misplaced_rest.diagnostics.items.len);
    try testing.expectEqual(ast.Layer.syntax, misplaced_rest.diagnostics.items[0].layer);
    try testing.expectEqual(@as(u16, 5087), misplaced_rest.diagnostics.items[0].code);

    var misplaced_optional = try parser.parse(
        testing.allocator,
        "type A = [x: string?];",
        .{ .lang = .ts },
    );
    defer misplaced_optional.deinit();
    try testing.expectEqual(@as(usize, 1), misplaced_optional.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 5086), misplaced_optional.diagnostics.items[0].code);

    var rest_and_optional = try parser.parse(
        testing.allocator,
        "type A = [...x?: T[]];",
        .{ .lang = .ts },
    );
    defer rest_and_optional.deinit();
    try testing.expectEqual(@as(usize, 1), rest_and_optional.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 5085), rest_and_optional.diagnostics.items[0].code);
}

test "a TypeScript numeric suffix reports TS1351 at the suffix and keeps the number" {
    var tree = try parser.parse(testing.allocator, "123abc;", .{
        .lang = .ts,
        .source_type = .script,
        .tokens = true,
    });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    const suffix = tree.diagnostics.items[0];
    try testing.expectEqualStrings(
        "An identifier or keyword cannot immediately follow a numeric literal",
        suffix.message,
    );
    try testing.expectEqual(ast.Layer.lexical, suffix.layer);
    try testing.expectEqual(@as(u16, 1351), suffix.code);
    try testing.expectEqual(ast.Span{ .start = 3, .end = 6 }, suffix.span);

    // 数字先作为完整 token 交出，后缀是正常扫描出的下一个 token
    const tokens = tree.tokensIn(.{ .start = 0, .end = 7 });
    try testing.expectEqual(@as(usize, 4), tokens.len);
    try testing.expectEqualStrings("123", tokens[0].text(tree.source));
    try testing.expectEqual(.numeric_literal, tokens[0].tag);
    try testing.expectEqualStrings("abc", tokens[1].text(tree.source));
    try testing.expectEqual(.identifier, tokens[1].tag);
    try testing.expectEqual(ast.Span{ .start = 3, .end = 6 }, tokens[1].span);
    try testing.expectEqual(.eof, tokens[3].tag);

    // 进制/遗留八进制不报 TS1351，但保留原词法错误（code 0）
    var hex = try parser.parse(testing.allocator, "0x10k;", .{
        .lang = .ts,
        .source_type = .script,
    });
    defer hex.deinit();
    try testing.expectEqual(@as(usize, 2), hex.diagnostics.items.len);
    try testing.expectEqualStrings(
        "An identifier or keyword cannot immediately follow a numeric literal",
        hex.diagnostics.items[0].message,
    );
    try testing.expectEqual(ast.Layer.lexical, hex.diagnostics.items[0].layer);
    try testing.expectEqual(@as(u16, 0), hex.diagnostics.items[0].code);
    try testing.expectEqual(ast.Span{ .start = 4, .end = 5 }, hex.diagnostics.items[0].span);
    try testing.expectEqualStrings(
        "Expected ';' after the statement, but found 'k'",
        hex.diagnostics.items[1].message,
    );

    // 后缀是运算符关键字时 parser 会把表达式读下去，原词法错误仍必须存在
    var operator_suffix = try parser.parse(testing.allocator, "0x1in obj;", .{
        .lang = .ts,
        .source_type = .script,
    });
    defer operator_suffix.deinit();
    try testing.expectEqual(@as(usize, 1), operator_suffix.diagnostics.items.len);
    try testing.expectEqualStrings(
        "An identifier or keyword cannot immediately follow a numeric literal",
        operator_suffix.diagnostics.items[0].message,
    );
    try testing.expectEqual(ast.Layer.lexical, operator_suffix.diagnostics.items[0].layer);
    try testing.expectEqual(@as(u16, 0), operator_suffix.diagnostics.items[0].code);
    try testing.expectEqual(
        ast.Span{ .start = 3, .end = 4 },
        operator_suffix.diagnostics.items[0].span,
    );

    // JS 对照仍是原来的词法错误，码不升级
    var js = try parser.parse(testing.allocator, "123abc;", .{ .source_type = .script });
    defer js.deinit();
    try testing.expectEqual(@as(usize, 1), js.diagnostics.items.len);
    try testing.expectEqual(ast.Layer.lexical, js.diagnostics.items[0].layer);
    try testing.expectEqual(@as(u16, 0), js.diagnostics.items[0].code);
    try testing.expectEqual(ast.Span{ .start = 3, .end = 4 }, js.diagnostics.items[0].span);
}

test "a malformed escape suffix keeps the lexical error and following declaration" {
    const source = "123a\\u00Q1; const after=2;";
    var tree = try parser.parse(testing.allocator, source, .{
        .lang = .ts,
        .source_type = .script,
        .tokens = true,
    });
    defer tree.deinit();
    try testing.expect(tree.diagnostics.items.len > 0);
    try testing.expectEqualStrings(
        "An identifier or keyword cannot immediately follow a numeric literal",
        tree.diagnostics.items[0].message,
    );
    try testing.expectEqual(ast.Layer.lexical, tree.diagnostics.items[0].layer);
    try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);
    try testing.expectEqual(ast.Span{ .start = 3, .end = 4 }, tree.diagnostics.items[0].span);
    var saw_after = false;
    for (tree.tokensIn(.{ .start = 0, .end = @intCast(source.len) })) |token| {
        if (std.mem.eql(u8, token.text(tree.source), "after")) {
            saw_after = true;
            break;
        }
    }
    try testing.expect(saw_after);
}

test "an export of an undeclared local is semantic" {
    var missing = try parser.parse(testing.allocator, "export { missing };", .{
        .source_type = .module,
        .lang = .ts,
    });
    defer missing.deinit();
    _ = try semantic.analyze(&missing, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), missing.diagnostics.items.len);
    try testing.expectEqualStrings(
        "Cannot export 'missing' because it is not declared in this module",
        missing.diagnostics.items[0].message,
    );
    try testing.expectEqual(ast.Layer.semantic, missing.diagnostics.items[0].layer);
    try testing.expectEqual(@as(u16, 0), missing.diagnostics.items[0].code);

    // 同名已有声明是负例，不报
    var found = try parser.parse(testing.allocator, "const found = 1;\nexport { found };", .{
        .source_type = .module,
        .lang = .ts,
    });
    defer found.deinit();
    _ = try semantic.analyze(&found, .{ .check = true });
    try testing.expectEqual(@as(usize, 0), found.diagnostics.items.len);
}

test "an operand-less await key recovers to an identifier reference" {
    // 正例：TS module 顶层对象与类的 `[await]` 保住 identifier reference；
    // 容器、值与后继声明完整，诊断锚在 `await` 上并携带 D0 元数据
    const source = "const v = { [await]: 1 };\nclass C { [await] = 2; }\nconst after = 3;";
    var tree = try parser.parse(testing.allocator, source, .{
        .lang = .ts,
        .source_type = .module,
    });
    defer tree.deinit();

    const body = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 3), body.len);

    var refs: usize = 0;
    var exprs: usize = 0;
    for (tree.nodes.items(.data)) |*data| switch (data.*) {
        .identifier_reference => |ref| {
            if (std.mem.eql(u8, tree.string(ref.name), "await")) refs += 1;
        },
        .await_expression => exprs += 1,
        else => {},
    };
    try testing.expectEqual(@as(usize, 2), refs);
    try testing.expectEqual(@as(usize, 0), exprs);

    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    const first: u32 = @intCast(std.mem.indexOf(u8, source, "await").?);
    const second: u32 = @intCast(std.mem.indexOfPos(u8, source, first + 5, "await").?);
    for (tree.diagnostics.items, [2]u32{ first, second }) |d, start| {
        try testing.expectEqual(ast.Layer.syntax, d.layer);
        try testing.expectEqual(@as(u16, 0), d.code);
        try testing.expectEqual(start, d.span.start);
        try testing.expectEqual(start + 5, d.span.end);
        try testing.expect(std.mem.indexOf(u8, d.message, "reserved word") != null);
    }
}

test "a computed await key is a plain name in a script" {
    // script 里 `await` 就是普通名字：合法、无诊断，键读作 identifier reference
    const source = "var v = { [await]: foo };";
    var tree = try parser.parse(testing.allocator, source, .{ .source_type = .script });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);

    var refs: usize = 0;
    for (tree.nodes.items(.data)) |*data| switch (data.*) {
        .identifier_reference => |ref| {
            if (std.mem.eql(u8, tree.string(ref.name), "await")) refs += 1;
        },
        else => {},
    };
    try testing.expectEqual(@as(usize, 1), refs);
}

test "an operand-less await in an async body or head is still an error" {
    // async 环境中无操作数是真错（tsc 报 TS1109），不恢复成标识符键
    for ([_][]const u8{
        "async function f() {\n  const v = { [await]: 1 };\n}",
        "async function f({ [await]: v }) {}",
    }) |source| {
        var tree = try parser.parse(testing.allocator, source, .{});
        defer tree.deinit();
        try testing.expect(tree.diagnostics.items.len > 0);
    }
}

test "a nested plain function restores the outer await context" {
    // 嵌套普通函数体内 `await` 恢复为名字（tsc 只从名字解析报 TS2304）；
    // 回到外层 async 函数体仍是真错——一次解析里两种上下文都要对
    const source = "async function f() {\n  function g() {\n    const v = { [await]: 1 };\n  }\n  const w = { [await]: 2 };\n}";
    var tree = try parser.parse(testing.allocator, source, .{});
    defer tree.deinit();
    try testing.expect(tree.diagnostics.items.len > 0);

    var refs: usize = 0;
    for (tree.nodes.items(.data)) |*data| switch (data.*) {
        .identifier_reference => |ref| {
            if (std.mem.eql(u8, tree.string(ref.name), "await")) refs += 1;
        },
        else => {},
    };
    try testing.expectEqual(@as(usize, 1), refs);
}

test "an operand-bearing await in a computed name stays an operator" {
    // 同一 parsePropertyKey 路径上的 `[await x]` 不受影响，仍是 await 表达式
    const source = "const x = 1;\nconst v = { [await x]: 1 };";
    var tree = try parser.parse(testing.allocator, source, .{ .source_type = .module });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);

    var exprs: usize = 0;
    for (tree.nodes.items(.data)) |*data| switch (data.*) {
        .await_expression => exprs += 1,
        else => {},
    };
    try testing.expectEqual(@as(usize, 1), exprs);
}

test "a failed async arrow head keeps the expression error" {
    // 泛型/非泛型 async 箭头头里的 `[await]` 是真错：不得落回外层 module 的
    // 标识符恢复（保留字报告与键节点都不该出现）
    for ([_][]const u8{
        "const f = async <T>({ [await]: v }: T) => v;",
        "const g = async <T>({ [await]: v }) => v;",
        "const h = async ({ [await]: v }: T) => v;",
    }) |source| {
        var tree = try parser.parse(testing.allocator, source, .{
            .lang = .ts,
            .source_type = .module,
        });
        defer tree.deinit();
        try testing.expect(tree.diagnostics.items.len > 0);
        for (tree.diagnostics.items) |d| {
            try testing.expect(std.mem.indexOf(u8, d.message, "reserved word") == null);
        }
        for (tree.nodes.items(.data)) |data| switch (data) {
            .identifier_reference => |ref| try testing.expect(
                !std.mem.eql(u8, tree.string(ref.name), "await"),
            ),
            else => {},
        };
    }
}

test "a generic call keeps its recovered computed key" {
    // 同形的普通泛型调用是负对照：键按 Yuku 约定保住，保留字报告照常
    const source = "const f = async<T>({ [await]: 1 });";
    var tree = try parser.parse(testing.allocator, source, .{
        .lang = .ts,
        .source_type = .module,
    });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expect(
        std.mem.indexOf(u8, tree.diagnostics.items[0].message, "reserved word") != null,
    );

    var refs: usize = 0;
    for (tree.nodes.items(.data)) |data| switch (data) {
        .identifier_reference => |ref| {
            if (std.mem.eql(u8, tree.string(ref.name), "await")) refs += 1;
        },
        else => {},
    };
    try testing.expectEqual(@as(usize, 1), refs);
}

test "an async head without the await key keeps the ordinary path" {
    // 无 R03 冲突形态的头不进消歧冷路径：cover 读不完仍是平常失败通路，不在高
    // 优先级位置强造箭头，也不多读一遍头
    for ([_][]const u8{ "async(1 + );", "async(,);" }) |source| {
        var tree = try parser.parse(testing.allocator, source, .{
            .lang = .ts,
            .source_type = .module,
        });
        defer tree.deinit();
        try testing.expect(tree.diagnostics.items.len > 0);
        for (tree.nodes.items(.data)) |data| switch (data) {
            .arrow_function_expression => try testing.expect(false),
            else => {},
        };
    }

    // 高优先级位置的普通参数头仍是失败通路，不静默建成箭头
    var operand = try parser.parse(testing.allocator, "const r = 1 + async(a: number) => a;", .{
        .lang = .ts,
        .source_type = .module,
    });
    defer operand.deinit();
    try testing.expect(operand.diagnostics.items.len > 0);

    // 有括号的合法对照照常建箭头、零诊断
    var parenthesized = try parser.parse(
        testing.allocator,
        "const r = 1 + (async (a: number) => a);",
        .{ .lang = .ts, .source_type = .module },
    );
    defer parenthesized.deinit();
    try testing.expectEqual(@as(usize, 0), parenthesized.diagnostics.items.len);

    var arrows: usize = 0;
    for (parenthesized.nodes.items(.data)) |data| switch (data) {
        .arrow_function_expression => arrows += 1,
        else => {},
    };
    try testing.expectEqual(@as(usize, 1), arrows);
}

test "a nested async body error does not reclassify an enclosing ordinary call" {
    // 阻塞反例：内层 async 体里 `[await]` 的真错不能写成外层普通调用的 head
    // 冲突。没有本次试读自己的事实，就沿 D0 的原路：诊断在内层 `]`，after 还在。
    for ([_][]const u8{
        "const r = async(async () => ({ [await]: 1 }));\nconst after = 2;",
        "const r = async(async <T>() => ({ [await]: 1 }));\nconst after = 2;",
    }) |source| {
        var tree = try parser.parse(testing.allocator, source, .{
            .lang = .ts,
            .source_type = .module,
        });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const diag = tree.diagnostics.items[0];
        if (std.mem.indexOf(u8, source, "async <T>")) |inner| {
            try testing.expectEqualStrings("Unexpected token '=>'", diag.message);
            try testing.expectEqual(@as(u32, @intCast(inner)), diag.span.start);
            try testing.expectEqual(@as(u32, @intCast(inner + 11)), diag.span.end);
        } else {
            const closing = (std.mem.indexOf(u8, source, "[await]") orelse unreachable) + 6;
            try testing.expectEqualStrings("Expected an expression, but found ']'", diag.message);
            try testing.expectEqual(@as(u32, @intCast(closing)), diag.span.start);
            try testing.expectEqual(@as(u32, @intCast(closing + 1)), diag.span.end);
        }

        const body = tree.extra(tree.data(tree.root).program.body);
        try testing.expectEqual(@as(usize, 1), body.len);
        const declaration = tree.data(body[0]).variable_declaration;
        const declarator = tree.extra(declaration.declarators)[0];
        const id = tree.data(tree.data(declarator).variable_declarator.id).binding_identifier;
        try testing.expectEqualStrings("after", tree.string(id.name));
    }
}

test "a nested async body in a parameter default keeps its own error" {
    // 泛型箭头参数默认值里的嵌套 async 体不是当前形参头的键。外层不能因为
    // 它而重读成外层箭头头，D0 的 `]` 或 `=>` 真错位置要保留。
    for ([_][]const u8{
        "const r = async <T>(x = async () => ({ [await]: 1 })) => x;",
        "const r = async <T>(x = async <U>() => ({ [await]: 1 })) => x;",
    }) |source| {
        var tree = try parser.parse(testing.allocator, source, .{
            .lang = .ts,
            .source_type = .module,
        });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const diag = tree.diagnostics.items[0];
        if (std.mem.indexOf(u8, source, "async <U>")) |inner| {
            try testing.expectEqualStrings("Unexpected token '=>'", diag.message);
            try testing.expectEqual(@as(u32, @intCast(inner)), diag.span.start);
            try testing.expectEqual(@as(u32, @intCast(inner + 11)), diag.span.end);
        } else {
            const closing = (std.mem.indexOf(u8, source, "[await]") orelse unreachable) + 6;
            try testing.expectEqualStrings("Expected an expression, but found ']'", diag.message);
            try testing.expectEqual(@as(u32, @intCast(closing)), diag.span.start);
            try testing.expectEqual(@as(u32, @intCast(closing + 1)), diag.span.end);
        }
    }
}

test "the enclosing ordinary call stays ordinary inside an async body" {
    const source =
        "async function h() { const r = async(async () => ({ [await]: 1 })); const after = 2; }";
    var tree = try parser.parse(testing.allocator, source, .{
        .lang = .ts,
        .source_type = .module,
    });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    const closing = (std.mem.indexOf(u8, source, "[await]") orelse unreachable) + 6;
    try testing.expectEqualStrings("Expected an expression, but found ']'", tree.diagnostics.items[0].message);
    try testing.expectEqual(@as(u32, @intCast(closing)), tree.diagnostics.items[0].span.start);
    const paren = std.mem.indexOfPos(u8, source, closing, ")") orelse unreachable;
    try testing.expectEqualStrings("Expected an expression, but found ')'", tree.diagnostics.items[1].message);
    try testing.expectEqual(@as(u32, @intCast(paren)), tree.diagnostics.items[1].span.start);
}

test "a rejected arrow speculation keeps the await-head fact" {
    // 同一实参位置会在外层回退后以同一 context 再试一次：负缓存命中不能丢掉
    // 本次试读的冲突事实，否则内层 true error 会落回 module 标识符恢复。
    const source = "const f = <T>(x = async <U>({ [await]: 1 }) => 1) => x;";
    var tree = try parser.parse(testing.allocator, source, .{
        .lang = .ts,
        .source_type = .module,
    });
    defer tree.deinit();
    const closing = (std.mem.indexOf(u8, source, "[await]") orelse unreachable) + 6;
    var found_expression_error = false;
    for (tree.diagnostics.items) |diag| {
        try testing.expect(std.mem.indexOf(u8, diag.message, "reserved word") == null);
        if (diag.span.start == @as(u32, @intCast(closing)) and
            std.mem.eql(u8, diag.message, "Expected an expression, but found ']'"))
        {
            found_expression_error = true;
        }
    }
    try testing.expect(found_expression_error);
}

test "the await recovery cold path only applies in module identifier context" {
    // Script/async-body/static-block outer contexts never recover `[await]` as a
    // module identifier. They already fail at the bracket; the module cold path
    // must not re-read the head or add its parameter-list diagnostic.
    for ([_][]const u8{
        "class C { static { const f = async ({ [await]: v }) => v; } }",
        "class C { static { const f = async <T>({ [await]: v }) => v; } }",
        "class C { static { const f = async<T>({ [await]: 1 }); } }",
    }) |source| {
        var tree = try parser.parse(testing.allocator, source, .{
            .lang = .ts,
            .source_type = .script,
        });
        defer tree.deinit();
        try testing.expect(tree.diagnostics.items.len > 0);
        for (tree.diagnostics.items) |diag| {
            try testing.expect(std.mem.indexOf(u8, diag.message, "close the parameter list") == null);
        }
    }

    // Script generic async arrows keep D0's ordinary-fallback diagnostics;
    // module recovery is not in play, so there is no extra head re-read.
    for ([_]struct { source: []const u8, expected: []const u8 }{
        .{
            .source = "const f = async <T>({ [await]: v }) => v;",
            .expected = "Unexpected token '=>'",
        },
        .{
            .source = "const f = async <T>({ [await]: v }: T) => v;",
            .expected = "Expected ')' to close the call arguments, but found ':'",
        },
    }) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{
            .lang = .ts,
            .source_type = .script,
        });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        try testing.expectEqualStrings(case.expected, tree.diagnostics.items[0].message);
    }
}

test "the semantic Ctx exposes type position, namespace state, and the tracker" {
    const source =
        \\namespace N {
        \\  export function f(): void {
        \\    { var hv; probe; }
        \\  }
        \\  export let ann: SomeType;
        \\}
    ;
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    try testing.expect(!tree.hasErrors());

    var visitor = CtxProbeVisitor{};
    _ = try traverser.semantic.traverse(CtxProbeVisitor, &tree, &visitor);

    try testing.expect(visitor.saw_probe);
    try testing.expect(visitor.saw_type_ref);
    if (visitor.failure) |err| return err;
}

const RootActionVisitor = struct {
    action: traverser.Action,

    pub fn enter_program(
        self: *RootActionVisitor,
        _: ast.Program,
        _: ast.NodeIndex,
        _: *traverser.semantic.Ctx,
    ) traverser.Action {
        return self.action;
    }
};

test "a semantic walk models the whole tree when its visitor skips or stops" {
    var tree = try parser.parse(testing.allocator, "function f() { let a; } f();", .{});
    defer tree.deinit();
    const want = try semantic.analyze(&tree, .{ .check = false });

    for ([_]traverser.Action{ .skip, .stop }) |action| {
        var visitor: RootActionVisitor = .{ .action = action };
        const got = try traverser.semantic.traverse(RootActionVisitor, &tree, &visitor);
        try testing.expectEqualDeep(want.scopes.list, got.scopes.list);
        try testing.expectEqualDeep(want.symbols, got.symbols);
        try testing.expectEqualDeep(want.references, got.references);
    }
}

test "module records collect an export pattern of any depth" {
    const depth = 32;
    const pattern = helpers.repeat("[", depth) ++ "a" ++ helpers.repeat("]", depth);
    var a = try helpers.analyze("export const " ++ pattern ++ " = x;", .{});
    defer a.deinit();
    const records = try semantic.module_record.collect(&a.tree, &a.sem);
    try testing.expectEqual(@as(usize, 1), records.exports.len);
}

test "every allocation failure returns an error" {
    const source = "const { a = 1 } = b as C<D>; /* c */ f(`x${a}`);";
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing: std.testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = index });
        var tree = parser.parse(failing.allocator(), source, .{
            .lang = .ts,
            .comments = .attach,
        }) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        defer tree.deinit();
        try testing.expect(!failing.has_induced_failure);
        break;
    }
}

// R05：`import defer` 后错位的命名/默认 clause 不再毁掉整条 import，读完
// clause 后按整段 `defer <clause>` 报 TS18059 / TS18058（D0 layer/code 契约）。
test "a misplaced deferred clause keeps the import and its bindings" {
    const source = "import defer { foo } from \"m\";\nconst after = 1;";
    var tree = try parser.parse(testing.allocator, source, .{
        .lang = .ts,
        .source_type = .module,
    });
    defer tree.deinit();

    // import 与后继声明都从 program 可达
    const body = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 2), body.len);
    const declaration = tree.data(body[0]);
    try testing.expect(declaration == .import_declaration);
    try testing.expectEqual(ast.ImportPhase.@"defer", declaration.import_declaration.phase.?);

    // 命名 clause 的绑定还在
    const specifiers = tree.extra(declaration.import_declaration.specifiers);
    try testing.expectEqual(@as(usize, 1), specifiers.len);
    const specifier = tree.data(specifiers[0]);
    try testing.expect(specifier == .import_specifier);
    const foo = tree.data(specifier.import_specifier.local);
    try testing.expectEqualStrings("foo", tree.string(foo.binding_identifier.name));

    const statement = tree.data(body[1]);
    try testing.expect(statement == .variable_declaration);
    const declarator = tree.data(tree.extra(statement.variable_declaration.declarators)[0]);
    const after = tree.data(declarator.variable_declarator.id);
    try testing.expectEqualStrings("after", tree.string(after.binding_identifier.name));

    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const diagnostic = tree.diagnostics.items[0];
    try testing.expectEqualStrings(
        "Named imports are not allowed in a deferred import",
        diagnostic.message,
    );
    try testing.expectEqual(@as(u32, 7), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 20), diagnostic.span.end);
    try testing.expectEqual(ast.Layer.syntax, diagnostic.layer);
    try testing.expectEqual(@as(u16, 18059), diagnostic.code);
}

// tsc 圈整段 `defer <clause>`（TS18059 / TS18058），从 `defer` 起到 clause 末尾。
test "a misplaced deferred clause reports the clause span" {
    const cases = [_]struct { source: []const u8, end: u32, code: u16 }{
        .{ .source = "import defer { foo } from \"m\";\n", .end = 20, .code = 18059 },
        .{ .source = "import defer foo from \"m\";\n", .end = 16, .code = 18058 },
        .{ .source = "import defer foo, { a } from \"m\";\n", .end = 23, .code = 18058 },
    };
    for (cases) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{
            .lang = .ts,
            .source_type = .module,
        });
        defer tree.deinit();
        const body = tree.extra(tree.data(tree.root).program.body);
        const declaration = tree.data(body[0]);
        try testing.expectEqual(ast.ImportPhase.@"defer", declaration.import_declaration.phase.?);
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const diagnostic = tree.diagnostics.items[0];
        try testing.expectEqual(@as(u32, 7), diagnostic.span.start);
        try testing.expectEqual(case.end, diagnostic.span.end);
        try testing.expectEqual(case.code, diagnostic.code);
        try testing.expectEqual(ast.Layer.syntax, diagnostic.layer);
    }
}

// 合法 `* as` 与名为 `defer` 的默认导入、普通 import 都不误报。
test "a legal deferred import and a binding named defer report nothing" {
    const cases = [_]struct { source: []const u8, phase: ?ast.ImportPhase }{
        .{ .source = "import defer * as ns from \"m\";\n", .phase = .@"defer" },
        .{ .source = "import defer from \"m\";\n", .phase = null },
        .{ .source = "import defer, { a } from \"m\";\n", .phase = null },
        .{ .source = "import { defer } from \"m\";\n", .phase = null },
    };
    for (cases) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{
            .lang = .ts,
            .source_type = .module,
        });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
        const body = tree.extra(tree.data(tree.root).program.body);
        try testing.expectEqual(case.phase, tree.data(body[0]).import_declaration.phase);
    }

    // 默认绑定落进 defer 分支时仍报 18058，span 盖住 `defer from`
    var binding = try parser.parse(testing.allocator, "import defer from from \"m\";\n", .{
        .lang = .ts,
        .source_type = .module,
    });
    defer binding.deinit();
    const body = binding.extra(binding.data(binding.root).program.body);
    try testing.expectEqual(
        @as(?ast.ImportPhase, .@"defer"),
        binding.data(body[0]).import_declaration.phase,
    );
    try testing.expectEqual(@as(usize, 1), binding.diagnostics.items.len);
    const diagnostic = binding.diagnostics.items[0];
    try testing.expectEqual(@as(u32, 7), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 17), diagnostic.span.end);
    try testing.expectEqual(@as(u16, 18058), diagnostic.code);
}

// 没有全文件闸门：解析错误与错位规则各自报各自的。
test "a misplaced deferred clause reports beside a parse error" {
    const source = "import defer { foo } from \"m\";\nconst malformed = ;";
    var tree = try parser.parse(testing.allocator, source, .{
        .lang = .ts,
        .source_type = .module,
    });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqualStrings(
        "Named imports are not allowed in a deferred import",
        tree.diagnostics.items[0].message,
    );
    try testing.expectEqual(@as(u16, 18059), tree.diagnostics.items[0].code);
    try testing.expectEqualStrings(
        "Expected an expression, but found ';'",
        tree.diagnostics.items[1].message,
    );
}

// JSX：配对闭合的空属性容器（`a={}` / `a={/* c */}`）保住 container 与
// empty expression，沿用原诊断，后继属性/语句继续；未闭合与缺值不混入。
test "a closed empty JSX attribute keeps its container" {
    const source = "<X a={} b=\"1\" />;\nconst after = 1;";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .jsx });
    defer tree.deinit();

    const body = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 2), body.len);
    var containers: usize = 0;
    var empties: usize = 0;
    var attributes: usize = 0;
    for (tree.nodes.items(.data)) |*data| switch (data.*) {
        .jsx_expression_container => containers += 1,
        .jsx_empty_expression => empties += 1,
        .jsx_attribute => attributes += 1,
        else => {},
    };
    try testing.expectEqual(@as(usize, 1), containers);
    try testing.expectEqual(@as(usize, 1), empties);
    try testing.expectEqual(@as(usize, 2), attributes);

    const statement = tree.data(body[1]);
    try testing.expect(statement == .variable_declaration);
    const declarator = tree.data(tree.extra(statement.variable_declaration.declarators)[0]);
    const after = tree.data(declarator.variable_declarator.id);
    try testing.expectEqualStrings("after", tree.string(after.binding_identifier.name));

    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const diagnostic = tree.diagnostics.items[0];
    try testing.expectEqualStrings(
        "A JSX attribute value cannot be an empty expression",
        diagnostic.message,
    );
    try testing.expectEqual(@as(u32, 5), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 7), diagnostic.span.end);
}

test "a commented empty JSX attribute covers the comment span" {
    const source = "<X a={/* c */} />;";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .jsx });
    defer tree.deinit();

    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqualStrings(
        "A JSX attribute value cannot be an empty expression",
        tree.diagnostics.items[0].message,
    );
    try testing.expectEqual(@as(u32, 5), tree.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 14), tree.diagnostics.items[0].span.end);

    // empty expression 的 span 盖住 `/* c */`
    var i: u32 = 0;
    var found: usize = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const data = tree.data(@fromBackingInt(i));
        if (data != .jsx_empty_expression) continue;
        found += 1;
        const span = tree.span(@fromBackingInt(i));
        try testing.expectEqual(@as(u32, 6), span.start);
        try testing.expectEqual(@as(u32, 13), span.end);
    }
    try testing.expectEqual(@as(usize, 1), found);
}

test "a JSX child comment container stays legal" {
    const source = "<X>{/* c */}</X>;";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .jsx });
    defer tree.deinit();

    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    var containers: usize = 0;
    var empties: usize = 0;
    for (tree.nodes.items(.data)) |*data| switch (data.*) {
        .jsx_expression_container => containers += 1,
        .jsx_empty_expression => empties += 1,
        else => {},
    };
    try testing.expectEqual(@as(usize, 1), containers);
    try testing.expectEqual(@as(usize, 1), empties);
}

test "an unclosed or valueless JSX attribute is not recovered" {
    var unclosed = try parser.parse(testing.allocator, "<X a={", .{ .lang = .jsx });
    defer unclosed.deinit();
    try testing.expect(unclosed.diagnostics.items.len > 0);

    var missing = try parser.parse(testing.allocator, "<X a= />;", .{ .lang = .jsx });
    defer missing.deinit();
    try testing.expect(missing.diagnostics.items.len > 0);
    var reported = false;
    for (missing.diagnostics.items) |diagnostic| {
        if (std.mem.indexOf(u8, diagnostic.message, "Expected an attribute value") != null) {
            reported = true;
        }
    }
    try testing.expect(reported);

    // 两种失败都不许凭空造出空容器节点
    for ([_]*const ast.Tree{ &unclosed, &missing }) |tree| {
        for (tree.nodes.items(.data)) |*data| switch (data.*) {
            .jsx_expression_container, .jsx_empty_expression => return error.EmptyContainerInvented,
            else => {},
        };
    }
}

test "an invalid update target keeps its operand and node" {
    // 非法更新目标通用保节点：链、调用、字面量等操作数一律保留，诊断照报；
    // optional 专用与通用两分支文案按 unwrapped 判形，层与 code 原样
    const cases = [_]struct { source: []const u8, optional: bool }{
        .{ .source = "obj?.x++;", .optional = true },
        .{ .source = "--obj?.x;", .optional = true },
        .{ .source = "(obj?.x)++;", .optional = true },
        .{ .source = "(obj?.x.y)++;", .optional = true },
        .{ .source = "1++;", .optional = false },
        .{ .source = "f()++;", .optional = false },
        .{ .source = "(a + b)++;", .optional = false },
    };
    for (cases) |c| {
        var tree = try parser.parse(testing.allocator, c.source, .{
            .lang = .ts,
            .source_type = .module,
        });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const d = tree.diagnostics.items[0];
        try testing.expectEqual(
            c.optional,
            std.mem.indexOf(u8, d.message, "may not be an optional") != null,
        );
        try testing.expectEqual(ast.Layer.syntax, d.layer);
        try testing.expectEqual(@as(u16, 0), d.code);

        var updates: usize = 0;
        for (tree.nodes.items(.data)) |data| switch (data) {
            .update_expression => updates += 1,
            else => {},
        };
        try testing.expectEqual(@as(usize, 1), updates);
    }
}

// 两棵树的更新链全形状一致：operator/prefix/operand 递归比较（打印字符串幂等
// 不足以发现前/后置互换一类的结构漂移）
fn sameUpdateShape(
    a_tree: *const ast.Tree,
    a: ast.NodeIndex,
    b_tree: *const ast.Tree,
    b: ast.NodeIndex,
) bool {
    if (!std.mem.eql(u8, @tagName(a_tree.data(a)), @tagName(b_tree.data(b)))) return false;
    switch (a_tree.data(a)) {
        .update_expression => |au| {
            const bu = b_tree.data(b).update_expression;
            return au.operator == bu.operator and au.prefix == bu.prefix and
                sameUpdateShape(a_tree, au.argument, b_tree, bu.argument);
        },
        .member_expression => |am| {
            const bm = b_tree.data(b).member_expression;
            return am.optional == bm.optional and
                sameUpdateShape(a_tree, am.object, b_tree, bm.object);
        },
        .parenthesized_expression => |ap| return sameUpdateShape(
            a_tree,
            ap.expression,
            b_tree,
            b_tree.data(b).parenthesized_expression.expression,
        ),
        else => return true,
    }
}

// 语句根上的更新表达式：直接取表达式语句的表达式（穿透 as-written 括号），
// 不依赖节点数组顺序（pp:false 剥括号会留下孤儿副本）
fn statementUpdate(tree: *const ast.Tree) ast.NodeIndex {
    const body = tree.extra(tree.data(tree.root).program.body);
    var node = tree.data(body[0]).expression_statement.expression;
    while (tree.data(node) == .parenthesized_expression)
        node = tree.data(node).parenthesized_expression.expression;
    return node;
}

test "a kept update operand round-trips without becoming another tree" {
    // 操作数形态与打印逐模式对照：pp:true 保 as-written；pp:false 补必要括号；
    // 重解析树与原树更新链全形状一致，后继语句保留
    const cases = [_]struct {
        source: []const u8,
        pp_on: []const u8,
        pp_off: []const u8,
        printed_on: []const u8,
        printed_off: []const u8,
    }{
        .{ .source = "(a + b)++;", .pp_on = "parenthesized_expression", .pp_off = "binary_expression", .printed_on = "(a + b)++;", .printed_off = "(a + b)++;" },
        .{ .source = "++(a + b);", .pp_on = "parenthesized_expression", .pp_off = "binary_expression", .printed_on = "++(a + b);", .printed_off = "++(a + b);" },
        .{ .source = "(a, b)++;", .pp_on = "parenthesized_expression", .pp_off = "sequence_expression", .printed_on = "(a, b)++;", .printed_off = "(a, b)++;" },
        .{ .source = "(a = b)++;", .pp_on = "parenthesized_expression", .pp_off = "assignment_expression", .printed_on = "(a = b)++;", .printed_off = "(a = b)++;" },
        .{ .source = "(void x)++;", .pp_on = "parenthesized_expression", .pp_off = "unary_expression", .printed_on = "(void x)++;", .printed_off = "(void x)++;" },
        .{ .source = "++(void x);", .pp_on = "parenthesized_expression", .pp_off = "unary_expression", .printed_on = "++(void x);", .printed_off = "++void x;" },
        .{ .source = "(x ? y : z)++;", .pp_on = "parenthesized_expression", .pp_off = "conditional_expression", .printed_on = "(x ? y : z)++;", .printed_off = "(x ? y : z)++;" },
        .{ .source = "(a || b)++;", .pp_on = "parenthesized_expression", .pp_off = "logical_expression", .printed_on = "(a || b)++;", .printed_off = "(a || b)++;" },
        .{ .source = "(x => x)++;", .pp_on = "parenthesized_expression", .pp_off = "arrow_function_expression", .printed_on = "((x) => x)++;", .printed_off = "((x) => x)++;" },
        .{ .source = "(x as T)++;", .pp_on = "ts_as_expression", .pp_off = "ts_as_expression", .printed_on = "(x as T)++;", .printed_off = "(x as T)++;" },
        .{ .source = "(1 as T)++;", .pp_on = "parenthesized_expression", .pp_off = "ts_as_expression", .printed_on = "(1 as T)++;", .printed_off = "(1 as T)++;" },
        .{ .source = "(obj?.x).y++;", .pp_on = "member_expression", .pp_off = "member_expression", .printed_on = "(obj?.x).y++;", .printed_off = "(obj?.x).y++;" },
        .{ .source = "obj?.x++;", .pp_on = "chain_expression", .pp_off = "chain_expression", .printed_on = "obj?.x++;", .printed_off = "obj?.x++;" },
        .{ .source = "f()++;", .pp_on = "call_expression", .pp_off = "call_expression", .printed_on = "f()++;", .printed_off = "f()++;" },
        .{ .source = "(1)++;", .pp_on = "parenthesized_expression", .pp_off = "numeric_literal", .printed_on = "(1)++;", .printed_off = "1++;" },
        .{ .source = "(a++)++;", .pp_on = "parenthesized_expression", .pp_off = "update_expression", .printed_on = "(a++)++;", .printed_off = "(a++)++;" },
        .{ .source = "(++a)++;", .pp_on = "parenthesized_expression", .pp_off = "update_expression", .printed_on = "(++a)++;", .printed_off = "(++a)++;" },
        .{ .source = "(a--)--;", .pp_on = "parenthesized_expression", .pp_off = "update_expression", .printed_on = "(a--)--;", .printed_off = "(a--)--;" },
        .{ .source = "(a++)--;", .pp_on = "parenthesized_expression", .pp_off = "update_expression", .printed_on = "(a++)--;", .printed_off = "(a++)--;" },
        .{ .source = "++(a--);", .pp_on = "parenthesized_expression", .pp_off = "update_expression", .printed_on = "++(a--);", .printed_off = "++a--;" },
        .{ .source = "++(a++);", .pp_on = "parenthesized_expression", .pp_off = "update_expression", .printed_on = "++(a++);", .printed_off = "++a++;" },
        .{ .source = "((a++)++)++;", .pp_on = "parenthesized_expression", .pp_off = "update_expression", .printed_on = "((a++)++)++;", .printed_off = "((a++)++)++;" },
        .{ .source = "++(++a);", .pp_on = "parenthesized_expression", .pp_off = "update_expression", .printed_on = "++(++a);", .printed_off = "++ ++a;" },
        .{ .source = "({ a: 1 })++;", .pp_on = "parenthesized_expression", .pp_off = "object_expression", .printed_on = "({ a: 1 })++;", .printed_off = "({ a: 1 })++;" },
        .{ .source = "(function () {})++;", .pp_on = "parenthesized_expression", .pp_off = "function", .printed_on = "(function() {})++;", .printed_off = "(function() {})++;" },
        .{ .source = "(class {})++;", .pp_on = "parenthesized_expression", .pp_off = "class", .printed_on = "(class {})++;", .printed_off = "(class {})++;" },
    };
    for (cases) |c| {
        for ([_]bool{ true, false }) |preserve| {
            const source = try std.fmt.allocPrint(
                testing.allocator,
                "{s}\nconst after = 1;",
                .{c.source},
            );
            defer testing.allocator.free(source);
            var tree = try parser.parse(testing.allocator, source, .{
                .lang = .ts,
                .source_type = .module,
                .preserve_parens = preserve,
            });
            defer tree.deinit();
            try testing.expectEqual(@as(usize, 2), tree.extra(tree.data(tree.root).program.body).len);

            const update = statementUpdate(&tree);
            try testing.expect(update != .null);
            try testing.expectEqualStrings(
                if (preserve) c.pp_on else c.pp_off,
                @tagName(tree.data(tree.data(update).update_expression.argument)),
            );

            const printed = try parser.codegen.generate(testing.allocator, &tree, .{});
            defer printed.deinit(testing.allocator);
            const expected = try std.fmt.allocPrint(
                testing.allocator,
                "{s}\nconst after = 1;",
                .{if (preserve) c.printed_on else c.printed_off},
            );
            defer testing.allocator.free(expected);
            try testing.expectEqualStrings(expected, printed.code);

            var reparsed = try parser.parse(testing.allocator, printed.code, .{
                .lang = .ts,
                .source_type = .module,
                .preserve_parens = preserve,
            });
            defer reparsed.deinit();
            const again = statementUpdate(&reparsed);
            try testing.expect(again != .null);
            try testing.expect(sameUpdateShape(&tree, update, &reparsed, again));
            try testing.expectEqual(
                @as(usize, 2),
                reparsed.extra(reparsed.data(reparsed.root).program.body).len,
            );
        }
    }
}

test "a kept update operand survives source-less printing" {
    // 脱离源码：清掉 raw 词法后打印仍从值还原同一形态
    const source = "(\"s\")++; (a + b)++; obj?.x++;";
    var tree = try parser.parse(testing.allocator, source, .{
        .lang = .ts,
        .source_type = .module,
    });
    defer tree.deinit();
    const before = try parser.codegen.generate(testing.allocator, &tree, .{});
    defer before.deinit(testing.allocator);

    for (tree.nodes.items(.data)) |*data| switch (data.*) {
        .string_literal => |*literal| literal.raw = .empty,
        else => {},
    };
    const after = try parser.codegen.generate(testing.allocator, &tree, .{});
    defer after.deinit(testing.allocator);
    try testing.expectEqualStrings(before.code, after.code);
}

test "adjacent update operators keep their token boundary" {
    // `+ ++` / `- --` 相邻 token 的留空：pretty 与 compact 打印后重解析都打回同一串
    for ([_][]const u8{ "a + ++b;", "a - --b;", "a++ + ++b;", "a-- - --b;", "++ +a;", "-- -a;" }) |source| {
        for ([_]*const parser.codegen.Options{ &.{}, &.{ .format = .compact } }) |options| {
            var tree = try parser.parse(testing.allocator, source, .{
                .lang = .ts,
                .source_type = .module,
            });
            defer tree.deinit();
            const printed = try parser.codegen.generate(testing.allocator, &tree, options.*);
            defer printed.deinit(testing.allocator);

            var reparsed = try parser.parse(testing.allocator, printed.code, .{
                .lang = .ts,
                .source_type = .module,
            });
            defer reparsed.deinit();
            const again = try parser.codegen.generate(testing.allocator, &reparsed, options.*);
            defer again.deinit(testing.allocator);
            try testing.expectEqualStrings(printed.code, again.code);
        }
    }
}

test "legal update forms are unchanged" {
    // 合法前后置与换行限制：零诊断、逐字、换行仍是两句
    for ([_][]const u8{
        "a++;", "++a;", "a.b++;", "++a.b;", "x[0]++;", "--x.y;", "(obj?.x).y++;",
    }) |source| {
        var tree = try parser.parse(testing.allocator, source, .{
            .lang = .ts,
            .source_type = .module,
        });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
        const printed = try parser.codegen.generate(testing.allocator, &tree, .{});
        defer printed.deinit(testing.allocator);
        try testing.expectEqualStrings(source, printed.code);
    }

    var broken = try parser.parse(testing.allocator, "a\n++b;", .{
        .lang = .ts,
        .source_type = .module,
    });
    defer broken.deinit();
    try testing.expectEqual(@as(usize, 0), broken.diagnostics.items.len);
    const body = broken.extra(broken.data(broken.root).program.body);
    try testing.expectEqual(@as(usize, 2), body.len);
}

test "wrong meta property names keep their node without meta semantics" {
    const Case = struct { source: []const u8, name: []const u8, diagnostics: usize };
    for ([_]Case{
        .{ .source = "import.meta;", .name = "meta", .diagnostics = 0 },
        .{ .source = "import.foo;", .name = "foo", .diagnostics = 1 },
        .{ .source = "import.#meta;", .name = "#meta", .diagnostics = 1 },
        .{ .source = "new.target;", .name = "target", .diagnostics = 1 },
        .{ .source = "new.foo;", .name = "foo", .diagnostics = 1 },
        .{ .source = "new.#target;", .name = "#target", .diagnostics = 1 },
    }) |item| {
        var a = try helpers.analyzeAllowErrors(item.source, .{
            .lang = .js,
            .source_type = .module,
        });
        defer a.deinit();
        try testing.expectEqual(item.diagnostics, a.tree.diagnostics.items.len);

        var metas: usize = 0;
        for (a.tree.nodes.items(.data)) |data| switch (data) {
            .meta_property => |meta| {
                metas += 1;
                const property = a.tree.data(meta.property);
                try testing.expect(property == .identifier_name);
                try testing.expectEqualStrings(
                    item.name,
                    a.tree.string(property.identifier_name.name),
                );
            },
            else => {},
        };
        try testing.expectEqual(@as(usize, 1), metas);

        const records = try semantic.module_record.collect(&a.tree, &a.sem);
        try testing.expectEqual(
            std.mem.eql(u8, item.source, "import.meta;"),
            records.flags.uses_import_meta,
        );
    }

    // 错名 import 只保留恢复节点，不是模块事实，也不触发定位规则。
    for ([_][]const u8{ "import.foo;", "import.#meta;" }) |source| {
        var a = try helpers.analyzeAllowErrors(source, .{
            .lang = .js,
            .source_type = .script,
        });
        defer a.deinit();
        try testing.expectEqual(@as(usize, 1), a.tree.diagnostics.items.len);
        try testing.expectEqual(ast.SourceType.script, a.tree.source_type);
        const records = try semantic.module_record.collect(&a.tree, &a.sem);
        try testing.expect(!records.flags.uses_import_meta);
    }

    // 转义拼写仍走未恢复的现有失败路径（不留下节点）。
    var escaped = try helpers.analyzeAllowErrors("import.m\\u0065ta;", .{
        .lang = .js,
        .source_type = .module,
    });
    defer escaped.deinit();
    try testing.expectEqual(@as(usize, 1), escaped.tree.diagnostics.items.len);
    try testing.expect(
        std.mem.indexOf(u8, escaped.tree.diagnostics.items[0].message, "not a valid meta-property") !=
            null,
    );
    for (escaped.tree.nodes.items(.data)) |data| switch (data) {
        .meta_property => return error.EscapedMetaPropertyRecovered,
        else => {},
    };
}

fn countAwaitExpressions(tree: *const ast.Tree) usize {
    var count: usize = 0;
    for (tree.nodes.items(.data)) |*data| switch (data.*) {
        .await_expression => count += 1,
        else => {},
    };
    return count;
}

fn countAwaitReferences(tree: *const ast.Tree, name: []const u8) usize {
    var count: usize = 0;
    for (tree.nodes.items(.data)) |*data| switch (data.*) {
        .identifier_reference => |ref| if (std.mem.eql(u8, tree.string(ref.name), name)) {
            count += 1;
        },
        else => {},
    };
    return count;
}

test "an unambiguous await operand recovers in a non-async function" {
    const Case = struct {
        source: []const u8,
        source_type: ast.SourceType,
        lang: ast.Lang,
        reference: ?[]const u8 = null,
    };
    const cases = [_]Case{
        .{
            .source = "function f() { return await work(); }",
            .source_type = .script,
            .lang = .js,
            .reference = "work",
        },
        .{
            .source = "function f() { return await work(); }",
            .source_type = .module,
            .lang = .js,
            .reference = "work",
        },
        .{
            .source = "function f() { return await work<T>(); }",
            .source_type = .script,
            .lang = .ts,
            .reference = "work",
        },
        .{
            .source = "function f() { return await x as any; }",
            .source_type = .script,
            .lang = .ts,
            .reference = "x",
        },
        .{
            .source = "function f() { return await 1; }",
            .source_type = .script,
            .lang = .js,
        },
        .{
            .source = "function f() { return await new X(); }",
            .source_type = .script,
            .lang = .js,
            .reference = "X",
        },
        .{
            .source = "function f() { return await typeof x; }",
            .source_type = .script,
            .lang = .js,
            .reference = "x",
        },
    };

    for (cases) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{
            .source_type = case.source_type,
            .lang = case.lang,
        });
        defer tree.deinit();

        try testing.expectEqual(@as(usize, 1), countAwaitExpressions(&tree));
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const diagnostic = tree.diagnostics.items[0];
        const at: u32 = @intCast(std.mem.indexOf(u8, case.source, "await").?);
        try testing.expectEqual(at, diagnostic.span.start);
        try testing.expectEqual(at + 5, diagnostic.span.end);
        try testing.expectEqual(ast.Layer.syntax, diagnostic.layer);
        try testing.expectEqual(@as(u16, 0), diagnostic.code);
        try testing.expectEqualStrings(
            "'await' cannot be used as an operator in this context",
            diagnostic.message,
        );

        // The operator await is not an identifier reference; its operand still is.
        try testing.expectEqual(@as(usize, 0), countAwaitReferences(&tree, "await"));
        if (case.reference) |name| {
            try testing.expectEqual(@as(usize, 1), countAwaitReferences(&tree, name));
        }
    }
}

test "await keeps every identifier reading before it becomes an operator" {
    const Case = struct {
        source: []const u8,
        lang: ast.Lang = .js,
    };
    const cases = [_]Case{
        .{ .source = "function f() { await(x); }" },
        .{ .source = "function f() { return await + x; }" },
        .{ .source = "function f() { return await.x; }" },
        .{ .source = "function f() { return await[x]; }" },
        .{ .source = "function f() { return await`x`; }" },
        .{ .source = "function f() { return await => x; }" },
        .{ .source = "function f() { return await in x; }" },
        .{ .source = "function f() { return await instanceof X; }" },
        .{ .source = "function f() { return await as any; }", .lang = .ts },
        .{ .source = "function f() { return await satisfies any; }", .lang = .ts },
        .{ .source = "function f() { return await<T>(x); }", .lang = .ts },
        .{ .source = "const f = (await) => await(x);" },
        .{ .source = "const f = (await = work()) => await(x);" },
        .{ .source = "const f = (x = await) => x;" },
        .{ .source = "const f = (x = await + 1) => x;" },
        .{ .source = "const f = (x = await(x)) => x;" },
        .{ .source = "function f() { for (await of xs) {} }" },
        .{ .source = "function f() { for (await in xs) {} }" },
        .{ .source = "function f() { return await\nwork(); }" },
        .{ .source = "function f() { return await\n(x); }" },
    };

    for (cases) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{
            .source_type = .script,
            .lang = case.lang,
        });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
        try testing.expectEqual(@as(usize, 0), countAwaitExpressions(&tree));
    }
}

test "await using declarations and for heads keep their own entries" {
    const Case = struct {
        source: []const u8,
        source_type: ast.SourceType,
    };
    const valid = [_]Case{
        .{ .source = "await using x = res;", .source_type = .module },
        .{ .source = "for (await using x of xs) {}", .source_type = .module },
        .{ .source = "async function f() { await using x = res; }", .source_type = .script },
        .{ .source = "async function f() { for (await using x of xs) {} }", .source_type = .script },
        .{ .source = "async function f() { for await (await using x of xs) {} }", .source_type = .script },
    };
    for (valid) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{
            .source_type = case.source_type,
        });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
        try testing.expectEqual(@as(usize, 0), countAwaitExpressions(&tree));
    }

    // Outside an await context these are still not declarations. In particular the
    // new recovery must not turn `.using` into an operand token (the baseline
    // diagnostics stay at `using` instead of becoming an `await` operator error).
    const invalid = [_][]const u8{
        "await using x = res;",
        "function f() { await using x = res; }",
        "for (await using x of xs) {}",
        "function f() { for (await using x of xs) {} }",
    };
    for (invalid) |source| {
        var tree = try parser.parse(testing.allocator, source, .{ .source_type = .script });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 0), countAwaitExpressions(&tree));
        try testing.expect(tree.diagnostics.items.len > 0);
        try testing.expect(std.mem.indexOf(u8, tree.diagnostics.items[0].message, "using") != null);
        const using_at: u32 = @intCast(std.mem.indexOf(u8, source, "using").?);
        try testing.expectEqual(using_at, tree.diagnostics.items[0].span.start);
    }
}

test "an await default keeps its arrow parameters" {
    for ([_]ast.Lang{ .js, .ts }) |lang| {
        const source = "const f = (x = await work()) => x;";
        var tree = try parser.parse(testing.allocator, source, .{
            .source_type = .script,
            .lang = lang,
        });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), countAwaitExpressions(&tree));
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        var arrows: usize = 0;
        for (tree.nodes.items(.data)) |*data| switch (data.*) {
            .arrow_function_expression => arrows += 1,
            else => {},
        };
        try testing.expectEqual(@as(usize, 1), arrows);
    }
}

test "an await context keeps the existing operator path" {
    const Case = struct {
        source: []const u8,
        source_type: ast.SourceType,
    };
    const cases = [_]Case{
        .{
            .source = "async function f() { return await work(); }",
            .source_type = .script,
        },
        .{
            .source = "async function f() { return await + x; }",
            .source_type = .script,
        },
        .{
            .source = "const x = await work();",
            .source_type = .module,
        },
    };
    for (cases) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{
            .source_type = case.source_type,
        });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), countAwaitExpressions(&tree));
        try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    }
}

test "a computed member keeps max_depth boundaries for empty and partial indexes" {
    const Case = struct { source: []const u8, depth: u32, nested: bool };
    const cases = [_]Case{
        .{ .source = "a[]", .depth = 2, .nested = false },
        .{ .source = "a[ /* c */ ]", .depth = 2, .nested = false },
        .{ .source = "a[b + ]", .depth = 2, .nested = true },
        .{ .source = "a[;]", .depth = 2, .nested = true },
        .{ .source = "a[b]", .depth = 2, .nested = true },
        .{ .source = "a[b]", .depth = 3, .nested = false },
    };
    for (cases) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{
            .lang = .js,
            .max_depth = case.depth,
        });
        defer tree.deinit();
        if (case.nested) {
            try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
            try testing.expectEqualStrings(
                "Code is nested too deeply to parse",
                tree.diagnostics.items[0].message,
            );
        } else if (std.mem.eql(u8, case.source, "a[b]")) {
            try testing.expect(!tree.hasErrors());
        } else {
            try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
            try testing.expect(std.mem.startsWith(
                u8,
                tree.diagnostics.items[0].message,
                "Expected an expression",
            ));
        }
    }
}

test "a private enum member name reports its rule code" {
    var tree = try parser.parse(testing.allocator, "enum E { #x = 1, y = 2 }", .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(ast.Layer.syntax, tree.diagnostics.items[0].layer);
    try testing.expectEqual(@as(u16, 18024), tree.diagnostics.items[0].code);
    try testing.expectEqualStrings(
        "An enum member cannot be named with a private identifier.",
        tree.diagnostics.items[0].message,
    );
}
