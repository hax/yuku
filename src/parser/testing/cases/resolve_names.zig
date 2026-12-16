const std = @import("std");
const parser = @import("parser");
const helpers = @import("../helpers.zig");

const ast = parser.ast;
const semantic = parser.semantic;
const SymbolId = semantic.SymbolId;

const testing = std.testing;

// 点分名一段一个作用域，段数由输入决定，链可以比 parser 的嵌套预算深得多；
// 写出来的嵌套会被那个预算挡住
fn deepNamespace(alloc: std.mem.Allocator, segments: usize, body: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    try out.appendSlice(alloc, "namespace a");
    for (1..segments) |_| try out.appendSlice(alloc, ".a");
    try out.appendSlice(alloc, " {\n");
    try out.appendSlice(alloc, body);
    try out.appendSlice(alloc, "\n}\n");
    return out.toOwnedSlice(alloc);
}

test "a deep dotted namespace chain leaves a name no scope binds unresolved" {
    const alloc = testing.allocator;
    const source = try deepNamespace(alloc, 3000, "let x = unbound;");
    defer alloc.free(source);

    var a = try helpers.analyze(source, .{ .lang = .ts });
    defer a.deinit();

    const ref = try a.onlyReferenceNamed("unbound");
    try testing.expectEqual(SymbolId.none, ref.reference.symbol);
    try testing.expectEqual(
        @as(?SymbolId, null),
        a.sem.lookup(ref.reference.scope, "unbound", .value),
    );
    // 链本身仍然一段一个命名空间符号
    try testing.expectEqual(@as(usize, 3000), countNamed(&a, "a"));
}

test "a deep dotted namespace chain still resolves a name its outer scope binds" {
    const alloc = testing.allocator;
    const decl = try deepNamespace(alloc, 3000, "let x = q;");
    defer alloc.free(decl);
    const source = try std.mem.concat(alloc, u8, &.{ "declare var q: number;\n", decl });
    defer alloc.free(source);

    var a = try helpers.analyze(source, .{ .lang = .ts });
    defer a.deinit();

    const q = try a.symbolNamed("q");
    const ref = try a.onlyReferenceNamed("q");
    try testing.expectEqual(q.id, ref.reference.symbol);
    try testing.expectEqual(@as(?SymbolId, q.id), a.sem.lookup(ref.reference.scope, "q", .value));
}

test "a use inside a namespace body resolves through a sibling body" {
    const alloc = testing.allocator;
    const deep = try deepNamespace(alloc, 3000, "let x = B.y;");
    defer alloc.free(deep);
    const source = try std.mem.concat(alloc, u8, &.{
        "namespace B { export const y = 1; }\n",
        "namespace B { export const z = 1; }\n",
        deep,
    });
    defer alloc.free(source);

    var a = try helpers.analyze(source, .{ .lang = .ts });
    defer a.deinit();

    const b = (try a.symbolNamed("B")).id;
    try testing.expectEqual((try a.symbolNamed("y")).id, a.sem.member(b, "y", .any).?);
    try testing.expectEqual((try a.symbolNamed("z")).id, a.sem.member(b, "z", .any).?);

    // `B` resolves from the deep body, and the merged bodies hold one `y`
    const ref = try a.onlyReferenceNamed("B");
    try testing.expectEqual(b, ref.reference.symbol);
    try testing.expectEqual(@as(usize, 1), countNamed(&a, "y"));
}

test "a deep dotted declare namespace keeps its uses and its export =" {
    const alloc = testing.allocator;
    const decl = try deepNamespace(alloc, 64, "export const v = 1;\n  const w = v;");
    defer alloc.free(decl);
    const source = try std.mem.concat(alloc, u8, &.{ decl, "export = a;\n" });
    defer alloc.free(source);

    var tree = try parser.parse(alloc, source, .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    const sem = try semantic.analyze(&tree, .{ .check = false });
    const records = try semantic.module_record.collect(&tree, &sem);

    var equals: ?semantic.module_record.Export = null;
    for (records.exports) |record| {
        if (record.kind == .equals) equals = record;
    }
    const exported = sem.symbol(equals.?.symbol);
    try testing.expectEqualStrings("a", tree.string(exported.name));

    var resolved: usize = 0;
    for (sem.references) |reference| {
        if (!std.mem.eql(u8, "v", tree.string(reference.name))) continue;
        try testing.expect(reference.symbol != .none);
        resolved += 1;
    }
    try testing.expectEqual(@as(usize, 1), resolved);

    // `declare module "m"` 在脚本里是 ambient 声明，在模块里是增强；脚本的模块事实由
    // `import.meta` 定；转义后解码为 `meta` 时，保留 tsc 的模块信号，另报文法错误。
    // 解码后名字仍不对的恢复节点既不是模块信号，也不会触发定位规则。负例与正例只差决定性的输入，
    // 同一组断言在正例上有输出，所以负例的沉默来自判据而不是提前返回。
    const Signal = struct {
        source: []const u8,
        meta: bool,
        augmentation: bool,
        // 剩下那条诊断：17012 是无效属性，0 是定位规则
        code: u16,
        span: [2]u32,
        escaped: bool = false,
    };
    const signals = [_]Signal{
        .{
            .source = "import.oops;\ndeclare module \"m\" { export const token: 1; }\n",
            .meta = false,
            .augmentation = false,
            .code = 17012,
            .span = .{ 7, 11 },
        },
        .{
            .source = "import.meta;\ndeclare module \"m\" { export const token: 1; }\n",
            .meta = true,
            .augmentation = true,
            .code = 0,
            .span = .{ 0, 11 },
        },
        .{
            .source = "import.m\\u0065ta;\ndeclare module \"m\" { export const token: 1; }\n",
            .meta = true,
            .augmentation = true,
            .code = 0,
            .span = .{ 0, 16 },
            .escaped = true,
        },
        .{
            .source = "import.o\\u006fps;\ndeclare module \"m\" { export const token: 1; }\n",
            .meta = false,
            .augmentation = false,
            .code = 17012,
            .span = .{ 7, 16 },
        },
    };
    for (signals) |signal| {
        var script = try parser.parse(alloc, signal.source, .{
            .lang = .ts,
            .source_type = .script,
        });
        defer script.deinit();
        const script_sem = try semantic.analyze(&script, .{ .check = true });
        const signal_records = try semantic.module_record.collect(&script, &script_sem);

        try testing.expectEqual(signal.meta, signal_records.flags.uses_import_meta);
        const augmentations = if (signal.augmentation) @as(usize, 1) else @as(usize, 0);
        try testing.expectEqual(augmentations, signal_records.imports.len);
        for (signal_records.imports) |record| {
            try testing.expectEqual(semantic.module_record.Import.Kind.augmentation, record.kind);
            try testing.expectEqualStrings("m", script.string(record.specifier));
        }
        try testing.expectEqual(@as(usize, if (signal.escaped) 2 else 1), script.diagnostics.items.len);
        if (signal.escaped) {
            const escape = script.diagnostics.items[0];
            try testing.expectEqual(@as(u16, 0), escape.code);
            try testing.expectEqual(ast.Layer.syntax, escape.layer);
            try testing.expectEqual(ast.Span{ .start = 7, .end = 16 }, escape.span);
        }
        const diagnostic = script.diagnostics.items[script.diagnostics.items.len - 1];
        try testing.expectEqual(signal.code, diagnostic.code);
        try testing.expectEqual(signal.span[0], diagnostic.span.start);
        try testing.expectEqual(signal.span[1], diagnostic.span.end);
    }
}

test "a written-out namespace chain resolves the outer binding at every level" {
    const levels = 64;
    const alloc = testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(alloc);
    try out.appendSlice(alloc, "declare var outer: number;\n");
    for (0..levels) |level| {
        // 只有最外层能带 declare，嵌进已 ambient 的体里会报 TS1038
        const modifier = if (level == 0) "declare " else "";
        try out.print(alloc, "{s}namespace N{d} {{\n  const u{d}: typeof outer;\n", .{
            modifier,
            level,
            level,
        });
    }
    for (0..levels) |_| try out.appendSlice(alloc, "}\n");

    var a = try helpers.analyze(out.items, .{ .lang = .ts });
    defer a.deinit();

    const outer = (try a.symbolNamed("outer")).id;
    var checked: usize = 0;
    for (a.sem.references) |reference| {
        if (!std.mem.eql(u8, "outer", a.tree.string(reference.name))) continue;
        try testing.expectEqual(outer, reference.symbol);
        checked += 1;
    }
    try testing.expectEqual(@as(usize, levels), checked);
    try testing.expectEqual(@as(usize, 1), countNamed(&a, "N0"));
    try testing.expectEqual(@as(usize, 1), countNamed(&a, "N63"));
}

test "a use falls past a binding the position hides to the outer one" {
    // 值位置的 `A` 看不见同名的类型别名，外层的同名值才是答案；类型位置反过来
    const source =
        \\declare const A: number;
        \\function f() {
        \\  type A = string;
        \\  const t: A = "x";
        \\  return A;
        \\}
    ;
    var a = try helpers.analyze(source, .{ .lang = .ts });
    defer a.deinit();

    var values: usize = 0;
    var types: usize = 0;
    for (a.sem.references) |reference| {
        if (!std.mem.eql(u8, "A", a.tree.string(reference.name))) continue;
        const sym = a.sem.symbol(reference.symbol);
        if (reference.flags.type_position) {
            try testing.expect(sym.flags.type_alias);
            types += 1;
        } else {
            try testing.expect(sym.flags.const_var);
            values += 1;
        }
    }
    try testing.expectEqual(@as(usize, 1), types);
    try testing.expectEqual(@as(usize, 1), values);
}

test "a member a sibling body exports still resolves from a deep chain" {
    const alloc = testing.allocator;
    const deep = try deepNamespace(alloc, 3000, "y;");
    defer alloc.free(deep);
    const source = try std.mem.concat(alloc, u8, &.{
        "namespace M { export const y = 1; }\n",
        "namespace M {\n",
        deep,
        "}\n",
    });
    defer alloc.free(source);

    var a = try helpers.analyze(source, .{ .lang = .ts });
    defer a.deinit();

    const y = (try a.symbolNamed("y")).id;
    const ref = try a.onlyReferenceNamed("y");
    try testing.expectEqual(y, ref.reference.symbol);
    try testing.expectEqual(@as(usize, 1), countNamed(&a, "y"));
}

// 共享成员索引在解析引用之前建，它自己也要分配；这一段的失败点必须同样不留尾巴
fn sweepMergedBody(allocator: std.mem.Allocator, check: bool) !void {
    const source = "namespace M { export const x = 1; } namespace M { const y = x; }";
    var tree = try parser.parse(allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    const sem = try semantic.analyze(&tree, .{ .check = check });
    // 兄弟体导出的 x 只能靠共享成员索引找到，走到了才说明这一段的分配都发生过
    const ref = sem.references[0];
    try testing.expectEqualStrings("x", tree.string(ref.name));
    try testing.expect(ref.symbol != SymbolId.none);
}

test "every allocation failure while sharing a merged body frees what it took (model)" {
    try testing.checkAllAllocationFailures(testing.allocator, sweepMergedBody, .{false});
}

test "every allocation failure while sharing a merged body frees what it took (check)" {
    try testing.checkAllAllocationFailures(testing.allocator, sweepMergedBody, .{true});
}

// 恢复路径留下的声明也要按源码顺序排进来：节点按建表顺序不一定是源码顺序
fn declarations(tree: *const ast.Tree, buf: []ast.NodeIndex) []ast.NodeIndex {
    var len: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const index: ast.NodeIndex = @fromBackingInt(i);
        if (tree.data(index) != .variable_declaration) continue;
        std.debug.assert(len < buf.len);
        buf[len] = index;
        len += 1;
    }
    const Edge = struct {
        fn startsBefore(t: *const ast.Tree, x: ast.NodeIndex, y: ast.NodeIndex) bool {
            return t.span(x).start < t.span(y).start;
        }
    };
    std.sort.insertion(ast.NodeIndex, buf[0..len], tree, Edge.startsBefore);
    return buf[0..len];
}

fn declaratorInit(tree: *const ast.Tree, declaration: ast.NodeIndex) ast.NodeIndex {
    const declarators = tree.extra(tree.data(declaration).variable_declaration.declarators);
    return tree.data(declarators[0]).variable_declarator.init;
}

// 让位的 grammar 规则不能顺手把声明删掉：绑定不在了，同文件的重名就永远看不到第二次声明
test "a broken rest parameter keeps the arrow declaration and its duplicate name" {
    const source = "let x; let x = (...a,) => 1;\nconst t = ;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .ts });
    defer a.deinit();

    var buf: [3]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 3), decls.len);
    const init = declaratorInit(&a.tree, decls[1]);
    try testing.expectEqual(
        ast.NodeTag.arrow_function_expression,
        std.meta.activeTag(a.tree.data(init)),
    );
    const params = a.tree.data(init).arrow_function_expression.params;
    try testing.expect(a.tree.data(params).formal_parameters.rest != .null);

    // `const t = ;` 的声明项也在树里，值位是空的：初始化式读不出不再带走整条声明
    try testing.expectEqual(ast.NodeIndex.null, declaratorInit(&a.tree, decls[2]));

    // 两个声明位各一条重声明诊断，解析错排在后面：恢复不该把让位的 rest 规则再放出来
    try testing.expectEqual(@as(usize, 3), a.tree.diagnostics.items.len);
    for (a.tree.diagnostics.items[0..2], [_]ast.Span{
        .{ .start = 4, .end = 5 },
        .{ .start = 11, .end = 12 },
    }) |redeclaration, span| {
        try testing.expectEqual(@as(u16, 2451), redeclaration.code);
        try testing.expectEqual(span, redeclaration.span);
        try testing.expectEqualStrings(
            "Cannot redeclare block-scoped variable 'x'.",
            redeclaration.message,
        );
    }
    const parse_error = a.tree.diagnostics.items[2];
    try testing.expectEqual(@as(u16, 0), parse_error.code);
    try testing.expectEqual(ast.Span{ .start = 39, .end = 40 }, parse_error.span);
    try testing.expectEqualStrings("Expected an expression, but found ';'", parse_error.message);
}

test "a broken jsx attribute value keeps the element and its duplicate name" {
    const source = "let x; let x = <div a={} />;\nconst t = ;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
    defer a.deinit();

    var buf: [3]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 3), decls.len);
    const init = declaratorInit(&a.tree, decls[1]);
    try testing.expectEqual(ast.NodeTag.jsx_element, std.meta.activeTag(a.tree.data(init)));
    // 空值容器留在属性上：元素级规则随后按它判
    const opening = a.tree.data(init).jsx_element.opening_element;
    const attributes = a.tree.extra(a.tree.data(opening).jsx_opening_element.attributes);
    try testing.expectEqual(@as(usize, 1), attributes.len);
    const value = a.tree.data(attributes[0]).jsx_attribute.value;
    try testing.expectEqual(
        ast.NodeTag.jsx_expression_container,
        std.meta.activeTag(a.tree.data(value)),
    );
    try testing.expectEqual(
        ast.NodeTag.jsx_empty_expression,
        std.meta.activeTag(a.tree.data(a.tree.data(value).jsx_expression_container.expression)),
    );

    // `const t = ;` 的声明项也在树里，值位是空的：初始化式读不出不再带走整条声明
    try testing.expectEqual(ast.NodeIndex.null, declaratorInit(&a.tree, decls[2]));

    try testing.expectEqual(@as(usize, 3), a.tree.diagnostics.items.len);
    try testing.expectEqual(ast.Span{ .start = 4, .end = 5 }, a.tree.diagnostics.items[0].span);
    try testing.expectEqual(ast.Span{ .start = 11, .end = 12 }, a.tree.diagnostics.items[1].span);
    try testing.expectEqualStrings(
        "Cannot redeclare block-scoped variable 'x'.",
        a.tree.diagnostics.items[0].message,
    );
    try testing.expectEqualStrings(
        "Cannot redeclare block-scoped variable 'x'.",
        a.tree.diagnostics.items[1].message,
    );
    try testing.expectEqual(
        ast.Span{ .start = 39, .end = 40 },
        a.tree.diagnostics.items[2].span,
    );
}

// tsc 的 17000 是元素级规则：一个元素多个空值也只报一次，锚在第一个空值上
test "one jsx element reports one empty attribute value" {
    const source = "const e = <div a={} b={} />;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
    defer a.deinit();

    var buf: [1]ast.NodeIndex = undefined;
    try testing.expectEqual(@as(usize, 1), declarations(&a.tree, &buf).len);
    try testing.expectEqual(@as(usize, 1), a.tree.diagnostics.items.len);
    const diagnostic = a.tree.diagnostics.items[0];
    try testing.expectEqual(ast.Span{ .start = 17, .end = 19 }, diagnostic.span);
    try testing.expectEqualStrings(
        "A JSX attribute value cannot be an empty expression",
        diagnostic.message,
    );
}

// 负例自证：只有一处绑定时重名规则沉默；沉默不能来自声明丢失 —— 声明和箭头都在树里
test "a single broken declaration keeps its binding without a duplicate name" {
    const source = "const f = (...a,) => 1;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .ts });
    defer a.deinit();

    var buf: [1]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 1), decls.len);
    try testing.expectEqual(
        ast.NodeTag.arrow_function_expression,
        std.meta.activeTag(a.tree.data(declaratorInit(&a.tree, decls[0]))),
    );
    try testing.expectEqual(@as(usize, 1), a.tree.diagnostics.items.len);
    try testing.expectEqualStrings(
        "A rest parameter or binding pattern may not have a trailing comma.",
        a.tree.diagnostics.items[0].message,
    );
}

test "a duplicate name is still reported when the file has a parse error" {
    const source = "let x; let x;\nconst t = ;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .ts });
    defer a.deinit();

    try testing.expectEqual(@as(usize, 3), a.tree.diagnostics.items.len);
    try testing.expectEqual(ast.Span{ .start = 4, .end = 5 }, a.tree.diagnostics.items[0].span);
    try testing.expectEqual(ast.Span{ .start = 11, .end = 12 }, a.tree.diagnostics.items[1].span);
    for (a.tree.diagnostics.items[0..2]) |redeclaration| {
        try testing.expectEqualStrings(
            "Cannot redeclare block-scoped variable 'x'.",
            redeclaration.message,
        );
    }
    try testing.expectEqualStrings(
        "Expected an expression, but found ';'",
        a.tree.diagnostics.items[2].message,
    );
}

fn onlyNode(a: *const helpers.Analyzed, tag: ast.NodeTag) !ast.NodeIndex {
    var found: ast.NodeIndex = .null;
    var i: u32 = 0;
    while (i < a.tree.nodes.len) : (i += 1) {
        const index: ast.NodeIndex = @fromBackingInt(i);
        if (std.meta.activeTag(a.tree.data(index)) != tag) continue;
        if (found != .null) return error.MoreThanOneNode;
        found = index;
    }
    return if (found == .null) error.NodeNotFound else found;
}

fn initTag(a: *const helpers.Analyzed, declaration: ast.NodeIndex) ast.NodeTag {
    const init = declaratorInit(&a.tree, declaration);
    return std.meta.activeTag(a.tree.data(init));
}

// 参数表只有一个 rest 槽：rest 之后还有参数时，后面的进 items，rest 留在 rest 位。
// 规则报完不中断，声明、函数名和两个绑定都要在树里
test "a rest parameter before other parameters keeps the function declaration" {
    const source = "function h(...a, b) {}\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .ts });
    defer a.deinit();

    const declaration = try onlyNode(&a, .function);
    const f = a.tree.data(declaration).function;
    try testing.expectEqual(ast.FunctionType.function_declaration, f.type);
    try testing.expectEqualStrings("h", a.tree.string(a.tree.data(f.id).binding_identifier.name));
    const params = a.tree.data(f.params).formal_parameters;
    try testing.expectEqual(@as(usize, 1), a.tree.extra(params.items).len);
    try testing.expect(params.rest != .null);
    const item = a.tree.data(a.tree.extra(params.items)[0]).formal_parameter.pattern;
    try testing.expectEqualStrings("b", a.tree.string(a.tree.data(item).binding_identifier.name));

    try testing.expectEqual(@as(usize, 1), a.tree.diagnostics.items.len);
    const order = a.tree.diagnostics.items[0];
    try testing.expectEqual(ast.Span{ .start = 11, .end = 15 }, order.span);
    try testing.expectEqualStrings("A rest parameter must be last in a parameter list.", order.message);
    // TS1014 与 TS1013 同属 checker 的 grammar 路径：文件里有解析错时 tsc 一起让位
    try testing.expect(order.checker_grammar);
    try testing.expect(!order.parse_error);
}

// 负例自证：让位来自那道闸门，不是声明又丢了 —— 同一条规则、同一个参数表，
// 加上另一处解析错后诊断消失，函数与两个绑定仍在
test "a file level parse error drops the rest order rule but keeps the bindings" {
    const source = "function h(...a, b) {}\nconst t = ;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .ts });
    defer a.deinit();

    const declaration = try onlyNode(&a, .function);
    const f = a.tree.data(declaration).function;
    const params = a.tree.data(f.params).formal_parameters;
    try testing.expectEqual(@as(usize, 1), a.tree.extra(params.items).len);
    try testing.expect(params.rest != .null);

    try testing.expectEqual(@as(usize, 1), a.tree.diagnostics.items.len);
    const parse_error = a.tree.diagnostics.items[0];
    try testing.expect(parse_error.parse_error);
    try testing.expectEqual(ast.Span{ .start = 33, .end = 34 }, parse_error.span);
    try testing.expectEqualStrings("Expected an expression, but found ';'", parse_error.message);
}

test "a rest parameter before other parameters keeps the async arrow declaration" {
    const source = "const f = async (...a, b) => 1;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .ts });
    defer a.deinit();

    var buf: [1]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 1), decls.len);
    try testing.expectEqual(ast.NodeTag.arrow_function_expression, initTag(&a, decls[0]));
    const arrow = a.tree.data(declaratorInit(&a.tree, decls[0])).arrow_function_expression;
    const params = a.tree.data(arrow.params).formal_parameters;
    try testing.expectEqual(@as(usize, 1), a.tree.extra(params.items).len);
    try testing.expect(params.rest != .null);

    try testing.expectEqual(@as(usize, 1), a.tree.diagnostics.items.len);
    try testing.expectEqualStrings(
        "A rest parameter must be last in a parameter list.",
        a.tree.diagnostics.items[0].message,
    );
}

// 尾逗号让箭头头经 parseFormalParameters 报，不走括号表达式那条：声明和箭头都留下
test "a trailing comma after a rest parameter keeps the typed arrow declaration" {
    const source = "const f = (...a,): void => 1;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .ts });
    defer a.deinit();

    var buf: [1]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 1), decls.len);
    try testing.expectEqual(ast.NodeTag.arrow_function_expression, initTag(&a, decls[0]));
    const arrow = a.tree.data(declaratorInit(&a.tree, decls[0])).arrow_function_expression;
    try testing.expect(arrow.return_type != .null);
    try testing.expect(a.tree.data(arrow.params).formal_parameters.rest != .null);

    try testing.expectEqual(@as(usize, 1), a.tree.diagnostics.items.len);
    const trailing = a.tree.diagnostics.items[0];
    try testing.expectEqualStrings("A rest parameter or binding pattern may not have a trailing comma.", trailing.message);
    try testing.expectEqual(ast.Span{ .start = 15, .end = 16 }, trailing.span);
    try testing.expect(trailing.checker_grammar);
}

// 位置规则在第一个 rest 上就收手：后面那个 rest 的尾逗号不另报一条。
// 三种入参形态走的是同一份参数表解析，结果必须一致
test "a second rest parameter reports nothing of its own" {
    const cases = [_]struct {
        source: []const u8,
        /// 整个参数表：`(...a, ...b,)`
        params: ast.Span,
        arrow: bool,
    }{
        .{
            .source = "const f = async (...a, ...b,) => 0;\n",
            .params = .{ .start = 16, .end = 29 },
            .arrow = true,
        },
        .{
            .source = "const f = (...a, ...b,) => 0;\n",
            .params = .{ .start = 10, .end = 23 },
            .arrow = true,
        },
        .{
            .source = "function h(...a, ...b,) {}\n",
            .params = .{ .start = 10, .end = 23 },
            .arrow = false,
        },
    };
    for (cases) |case| {
        var a = try helpers.analyzeAllowErrors(case.source, .{ .lang = .ts });
        defer a.deinit();

        const params: ast.NodeIndex = if (case.arrow) blk: {
            var buf: [1]ast.NodeIndex = undefined;
            const decls = declarations(&a.tree, &buf);
            try testing.expectEqual(@as(usize, 1), decls.len);
            const init = declaratorInit(&a.tree, decls[0]);
            try testing.expectEqual(ast.NodeTag.arrow_function_expression, initTag(&a, decls[0]));
            break :blk a.tree.data(init).arrow_function_expression.params;
        } else blk: {
            const declaration = try onlyNode(&a, .function);
            break :blk a.tree.data(declaration).function.params;
        };

        // 整个参数表都在：两个 rest 和一个尾逗号都被读进来，rest 槽留后一个
        try testing.expectEqual(case.params, a.tree.span(params));
        try testing.expect(a.tree.data(params).formal_parameters.rest != .null);

        try testing.expectEqual(@as(usize, 1), a.tree.diagnostics.items.len);
        const order = a.tree.diagnostics.items[0];
        try testing.expectEqualStrings("A rest parameter must be last in a parameter list.", order.message);
        try testing.expect(order.checker_grammar);
    }
}

// 负例自证：规则没有整体停报 —— 同一个锚点，单个 rest 的尾逗号照样报
test "a single rest parameter still reports its trailing comma" {
    const source = "function h(...a,) {}\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .ts });
    defer a.deinit();

    const declaration = try onlyNode(&a, .function);
    try testing.expect(a.tree.data(a.tree.data(declaration).function.params)
        .formal_parameters.rest != .null);

    try testing.expectEqual(@as(usize, 1), a.tree.diagnostics.items.len);
    const trailing = a.tree.diagnostics.items[0];
    try testing.expectEqualStrings("A rest parameter or binding pattern may not have a trailing comma.", trailing.message);
    try testing.expectEqual(ast.Span{ .start = 15, .end = 16 }, trailing.span);
    try testing.expect(trailing.checker_grammar);
}

// 括号表达式的三条规则也报完不中断：第二次声明进树，重名规则才看得见它
test "a broken parenthesized initializer keeps the declaration and its duplicate name" {
    const cases = [_]struct {
        source: []const u8,
        message: []const u8,
        init: ast.NodeTag,
        /// 括号里留下的表达式个数；展开元素不是表达式，一个可用的都没有
        kept: usize,
        inner: ast.NodeTag,
    }{
        .{
            .source = "let x; let x = ();\n",
            .message = "Empty parentheses are only allowed as arrow function parameters",
            .init = .parenthesized_expression,
            .kept = 0,
            .inner = .sequence_expression,
        },
        .{
            .source = "let x; let x = (a,);\n",
            .message = "A parenthesized expression cannot have a trailing comma",
            .init = .parenthesized_expression,
            .kept = 1,
            .inner = .identifier_reference,
        },
        .{
            .source = "let x; let x = (...a);\n",
            .message = "A rest parameter is only allowed in arrow function parameters",
            .init = .parenthesized_expression,
            .kept = 0,
            .inner = .sequence_expression,
        },
    };
    for (cases) |case| {
        var a = try helpers.analyzeAllowErrors(case.source, .{ .lang = .ts });
        defer a.deinit();

        var buf: [2]ast.NodeIndex = undefined;
        const decls = declarations(&a.tree, &buf);
        try testing.expectEqual(@as(usize, 2), decls.len);
        try testing.expectEqual(case.init, initTag(&a, decls[1]));
        const inner = a.tree.data(declaratorInit(&a.tree, decls[1])).parenthesized_expression.expression;
        try testing.expectEqual(case.inner, std.meta.activeTag(a.tree.data(inner)));
        if (case.inner == .sequence_expression) {
            try testing.expectEqual(
                case.kept,
                a.tree.extra(a.tree.data(inner).sequence_expression.expressions).len,
            );
        }

        // 可见解析错不被闸门压掉；两个声明位各一条重名诊断排在解析错之前
        try testing.expectEqual(@as(usize, 3), a.tree.diagnostics.items.len);
        for (a.tree.diagnostics.items[0..2], [_]ast.Span{
            .{ .start = 4, .end = 5 },
            .{ .start = 11, .end = 12 },
        }) |redeclaration, span| {
            try testing.expectEqual(span, redeclaration.span);
            try testing.expectEqualStrings(
                "Cannot redeclare block-scoped variable 'x'.",
                redeclaration.message,
            );
        }
        const parse_error = a.tree.diagnostics.items[2];
        try testing.expectEqualStrings(case.message, parse_error.message);
        try testing.expect(parse_error.parse_error);
    }
}

// 空括号的值位是空序列而不是 `.null`：不保括号的那条收尾路径会顺着值位下潜
test "an empty parenthesized initializer survives dropping parentheses" {
    const source = "let x; let x = ();\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .ts, .preserve_parens = false });
    defer a.deinit();

    var buf: [2]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 2), decls.len);
    const init = declaratorInit(&a.tree, decls[1]);
    try testing.expectEqual(ast.NodeTag.sequence_expression, std.meta.activeTag(a.tree.data(init)));
    try testing.expectEqual(@as(usize, 0), a.tree.extra(a.tree.data(init).sequence_expression.expressions).len);
}

// 坏属性值报完跳到标记结尾：元素、声明和后面的语句都不丢
test "a broken jsx attribute value keeps the element and the following statements" {
    const source = "let x; let x = <div a=1 />;\nconst y = 1;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
    defer a.deinit();

    const program = a.tree.data(a.tree.root).program;
    const stmts = a.tree.extra(program.body);
    try testing.expectEqual(@as(usize, 3), stmts.len);

    var buf: [3]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 3), decls.len);
    try testing.expectEqual(ast.NodeTag.jsx_element, initTag(&a, decls[1]));

    // 值位是 `.null`：只有坏值那条恢复路径能留下这种属性
    const element = declaratorInit(&a.tree, decls[1]);
    const opening = a.tree.data(element).jsx_element.opening_element;
    const attributes = a.tree.extra(a.tree.data(opening).jsx_opening_element.attributes);
    try testing.expectEqual(@as(usize, 1), attributes.len);
    try testing.expect(a.tree.data(attributes[0]).jsx_attribute.value == .null);

    try testing.expectEqual(@as(usize, 3), a.tree.diagnostics.items.len);
    try testing.expectEqual(ast.Span{ .start = 4, .end = 5 }, a.tree.diagnostics.items[0].span);
    try testing.expectEqual(ast.Span{ .start = 11, .end = 12 }, a.tree.diagnostics.items[1].span);
    try testing.expectEqualStrings(
        "Cannot redeclare block-scoped variable 'x'.",
        a.tree.diagnostics.items[0].message,
    );
    try testing.expectEqualStrings(
        "Cannot redeclare block-scoped variable 'x'.",
        a.tree.diagnostics.items[1].message,
    );
    try testing.expectEqual(ast.Span{ .start = 22, .end = 23 }, a.tree.diagnostics.items[2].span);
    try testing.expectEqualStrings(
        "Expected an attribute value, but found '1'",
        a.tree.diagnostics.items[2].message,
    );
}

// 负例自证：合法值位仍然读到值、属性表照常走 —— 恢复分支不是必经之路
test "a valid jsx attribute value keeps its value node" {
    const source = "const e = <div a=\"x\" b={1} />;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
    defer a.deinit();

    var buf: [1]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 1), decls.len);
    try testing.expectEqual(ast.NodeTag.jsx_element, initTag(&a, decls[0]));
    const element = declaratorInit(&a.tree, decls[0]);
    const opening = a.tree.data(element).jsx_element.opening_element;
    const attributes = a.tree.extra(a.tree.data(opening).jsx_opening_element.attributes);
    try testing.expectEqual(@as(usize, 2), attributes.len);
    try testing.expectEqual(
        ast.NodeTag.string_literal,
        std.meta.activeTag(a.tree.data(a.tree.data(attributes[0]).jsx_attribute.value)),
    );
    try testing.expectEqual(
        ast.NodeTag.jsx_expression_container,
        std.meta.activeTag(a.tree.data(a.tree.data(attributes[1]).jsx_attribute.value)),
    );
    try testing.expectEqual(@as(usize, 0), a.tree.diagnostics.items.len);
}

// 坏值恢复停在下一个属性名上：`b={…}` 是自己的属性，值和引用都要留在树里
test "a broken jsx attribute value stops before the next attribute" {
    const source = "let x; let x = <div a= b={value} />;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
    defer a.deinit();

    var buf: [2]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 2), decls.len);
    const element = declaratorInit(&a.tree, decls[1]);
    try testing.expectEqual(ast.NodeTag.jsx_element, std.meta.activeTag(a.tree.data(element)));
    const opening = a.tree.data(element).jsx_element.opening_element;
    const attributes = a.tree.extra(a.tree.data(opening).jsx_opening_element.attributes);
    try testing.expectEqual(@as(usize, 2), attributes.len);
    try testing.expectEqualStrings(
        "a",
        a.tree.string(a.tree.data(a.tree.data(attributes[0]).jsx_attribute.name).jsx_identifier.name),
    );
    // 值位是 `.null`：只有坏值那条恢复路径能留下这种属性
    try testing.expect(a.tree.data(attributes[0]).jsx_attribute.value == .null);
    const second = a.tree.data(attributes[1]).jsx_attribute;
    try testing.expectEqualStrings("b", a.tree.string(a.tree.data(second.name).jsx_identifier.name));
    const container = a.tree.data(second.value).jsx_expression_container;
    try testing.expectEqualStrings(
        "value",
        a.tree.string(a.tree.data(container.expression).identifier_reference.name),
    );

    try testing.expectEqual(@as(usize, 3), a.tree.diagnostics.items.len);
    try testing.expectEqual(ast.Span{ .start = 4, .end = 5 }, a.tree.diagnostics.items[0].span);
    try testing.expectEqual(ast.Span{ .start = 11, .end = 12 }, a.tree.diagnostics.items[1].span);
    for (a.tree.diagnostics.items[0..2]) |redeclaration| {
        try testing.expectEqualStrings(
            "Cannot redeclare block-scoped variable 'x'.",
            redeclaration.message,
        );
    }
    const parse_error = a.tree.diagnostics.items[2];
    try testing.expectEqual(ast.Span{ .start = 23, .end = 24 }, parse_error.span);
    try testing.expectEqualStrings("Expected an attribute value, but found 'b'", parse_error.message);
}

// `{1/2}` 里的 `/` 是除号，不是标记收尾：恢复越过去就会在 `2` 上多报一条「期望 >」
test "a division inside a jsx expression is not the tag end" {
    const source = "let x; let x = <div a= b={1/2} />;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
    defer a.deinit();

    var buf: [2]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 2), decls.len);
    const element = declaratorInit(&a.tree, decls[1]);
    const opening = a.tree.data(element).jsx_element.opening_element;
    const attributes = a.tree.extra(a.tree.data(opening).jsx_opening_element.attributes);
    try testing.expectEqual(@as(usize, 2), attributes.len);
    const container = a.tree.data(a.tree.data(attributes[1]).jsx_attribute.value)
        .jsx_expression_container;
    try testing.expectEqual(
        ast.NodeTag.binary_expression,
        std.meta.activeTag(a.tree.data(container.expression)),
    );

    try testing.expectEqual(@as(usize, 3), a.tree.diagnostics.items.len);
    try testing.expectEqual(ast.Span{ .start = 4, .end = 5 }, a.tree.diagnostics.items[0].span);
    try testing.expectEqual(ast.Span{ .start = 11, .end = 12 }, a.tree.diagnostics.items[1].span);
    for (a.tree.diagnostics.items[0..2]) |redeclaration| {
        try testing.expectEqualStrings(
            "Cannot redeclare block-scoped variable 'x'.",
            redeclaration.message,
        );
    }
    const parse_error = a.tree.diagnostics.items[2];
    try testing.expectEqual(ast.Span{ .start = 23, .end = 24 }, parse_error.span);
    try testing.expectEqualStrings("Expected an attribute value, but found 'b'", parse_error.message);
}

// 坏值之后成对跳过 `{…}`：括号里的除号不能停在标记上，也不能把后面的属性吞掉
test "a brace group after a broken jsx attribute value keeps both attributes" {
    const source = "let x; let x = <div a=1 {2/3} b={4} />;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
    defer a.deinit();

    var buf: [2]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 2), decls.len);
    const element = declaratorInit(&a.tree, decls[1]);
    const opening = a.tree.data(element).jsx_element.opening_element;
    const attributes = a.tree.extra(a.tree.data(opening).jsx_opening_element.attributes);
    try testing.expectEqual(@as(usize, 2), attributes.len);
    try testing.expectEqualStrings(
        "b",
        a.tree.string(a.tree.data(a.tree.data(attributes[1]).jsx_attribute.name).jsx_identifier.name),
    );

    try testing.expectEqual(@as(usize, 3), a.tree.diagnostics.items.len);
    try testing.expectEqual(ast.Span{ .start = 4, .end = 5 }, a.tree.diagnostics.items[0].span);
    try testing.expectEqual(ast.Span{ .start = 11, .end = 12 }, a.tree.diagnostics.items[1].span);
    for (a.tree.diagnostics.items[0..2]) |redeclaration| {
        try testing.expectEqualStrings(
            "Cannot redeclare block-scoped variable 'x'.",
            redeclaration.message,
        );
    }
    const parse_error = a.tree.diagnostics.items[2];
    try testing.expectEqual(ast.Span{ .start = 22, .end = 23 }, parse_error.span);
    try testing.expectEqualStrings("Expected an attribute value, but found '1'", parse_error.message);
}

/// 元素属性表里的属性节点，按源序
fn jsxAttributes(tree: *const ast.Tree, element: ast.NodeIndex) []const ast.NodeIndex {
    const opening = tree.data(element).jsx_element.opening_element;
    return tree.extra(tree.data(opening).jsx_opening_element.attributes);
}

fn attributeName(a: *const helpers.Analyzed, attribute: ast.NodeIndex) []const u8 {
    return a.tree.string(a.tree.data(a.tree.data(attribute).jsx_attribute.name).jsx_identifier.name);
}

// 坏值里的 `{…}` 的组尾只能由语法判：`/[{]/`、`/}/`、`/[}]/` 里的括号不是成对标记。
// 旧恢复按标记计括号，`/{/` 把组拖到文件尾、`/}/` 提前收组，两种都让下一行的语句消失。
test "a regex in a broken jsx value keeps the group and the next statement" {
    const sources = [_][]const u8{
        "let x; let x = <div a=1 {/[{]/} />;\nlet tail;\n",
        "let x; let x = <div a=1 {/}/} />;\nlet tail;\n",
        "let x; let x = <div a=1 {/[}]/} b={4} />;\nlet tail;\n",
    };
    for (sources) |source| {
        var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
        defer a.deinit();

        // 三条语句都在：丢了 `let tail` 就是分组吞过了行尾
        const stmts = a.tree.extra(a.tree.data(a.tree.root).program.body);
        try testing.expectEqual(@as(usize, 3), stmts.len);
        var count: usize = 0;
        for (a.tree.nodes.items(.data)) |data| {
            if (data == .binding_identifier and
                std.mem.eql(u8, a.tree.string(data.binding_identifier.name), "tail")) count += 1;
        }
        try testing.expectEqual(@as(usize, 1), count);

        // 元素自己也留着：坏值只丢值位，不丢属性表和标记
        var buf: [3]ast.NodeIndex = undefined;
        const decls = declarations(&a.tree, &buf);
        try testing.expectEqual(@as(usize, 3), decls.len);
        try testing.expectEqual(ast.NodeTag.jsx_element, initTag(&a, decls[1]));

        // 两个声明位各一条重名诊断，之后只有坏值那一条：没有「期望 >」的收尾诊断
        try testing.expectEqual(@as(usize, 3), a.tree.diagnostics.items.len);
        try testing.expectEqual(ast.Span{ .start = 4, .end = 5 }, a.tree.diagnostics.items[0].span);
        try testing.expectEqual(ast.Span{ .start = 11, .end = 12 }, a.tree.diagnostics.items[1].span);
        for (a.tree.diagnostics.items[0..2]) |redeclaration| {
            try testing.expectEqualStrings(
                "Cannot redeclare block-scoped variable 'x'.",
                redeclaration.message,
            );
        }
        const parse_error = a.tree.diagnostics.items[2];
        try testing.expectEqual(ast.Span{ .start = 22, .end = 23 }, parse_error.span);
        try testing.expectEqualStrings(
            "Expected an attribute value, but found '1'",
            parse_error.message,
        );
    }
}

// 连续缺值：每一条都按「属性没有值」收下，恢复停在下一个属性名上，
// 不能让中间那条被前一条的坏值吞掉（tsc 在 b、c 上各报一次）
test "consecutive missing jsx attribute values keep every attribute" {
    const source = "let x; let x = <div a= b= c={x} />; let tail;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
    defer a.deinit();

    var buf: [3]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 3), decls.len);
    const element = declaratorInit(&a.tree, decls[1]);
    try testing.expectEqual(ast.NodeTag.jsx_element, std.meta.activeTag(a.tree.data(element)));
    const attributes = jsxAttributes(&a.tree, element);
    try testing.expectEqual(@as(usize, 3), attributes.len);
    try testing.expectEqualStrings("a", attributeName(&a, attributes[0]));
    try testing.expectEqualStrings("b", attributeName(&a, attributes[1]));
    try testing.expectEqualStrings("c", attributeName(&a, attributes[2]));
    try testing.expect(a.tree.data(attributes[0]).jsx_attribute.value == .null);
    // 中间那条也是「没有值」，不是被跳过
    try testing.expect(a.tree.data(attributes[1]).jsx_attribute.value == .null);
    const container = a.tree.data(a.tree.data(attributes[2]).jsx_attribute.value)
        .jsx_expression_container;
    try testing.expectEqualStrings(
        "x",
        a.tree.string(a.tree.data(container.expression).identifier_reference.name),
    );

    try testing.expectEqual(@as(usize, 4), a.tree.diagnostics.items.len);
    try testing.expectEqual(ast.Span{ .start = 4, .end = 5 }, a.tree.diagnostics.items[0].span);
    try testing.expectEqual(ast.Span{ .start = 11, .end = 12 }, a.tree.diagnostics.items[1].span);
    try testing.expectEqual(ast.Span{ .start = 23, .end = 24 }, a.tree.diagnostics.items[2].span);
    try testing.expectEqualStrings(
        "Expected an attribute value, but found 'b'",
        a.tree.diagnostics.items[2].message,
    );
    try testing.expectEqual(ast.Span{ .start = 26, .end = 27 }, a.tree.diagnostics.items[3].span);
    try testing.expectEqualStrings(
        "Expected an attribute value, but found 'c'",
        a.tree.diagnostics.items[3].message,
    );
}

test "a missing jsx attribute value right before the tag end reports once" {
    const source = "let x; let x = <div a= b= />; let tail;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
    defer a.deinit();

    try testing.expectEqual(@as(usize, 4), a.tree.diagnostics.items.len);
    try testing.expectEqual(ast.Span{ .start = 4, .end = 5 }, a.tree.diagnostics.items[0].span);
    try testing.expectEqual(ast.Span{ .start = 11, .end = 12 }, a.tree.diagnostics.items[1].span);
    try testing.expectEqual(ast.Span{ .start = 23, .end = 24 }, a.tree.diagnostics.items[2].span);
    try testing.expectEqual(ast.Span{ .start = 26, .end = 27 }, a.tree.diagnostics.items[3].span);
    try testing.expectEqualStrings(
        "Expected an attribute value, but found '/'",
        a.tree.diagnostics.items[3].message,
    );
}

// 试读的节点、诊断随 rewind 消失，解出来的字符串也要一起消失：`X&` 只存在于
// 那条没读成的属性里，留在 `Tree.strings` 就等于把试读结果带进了公开的树
test "a failed jsx attribute leaves no decoded string in the tree" {
    const source = "const e=<div a= b=\"X&amp;\" @ c />;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
    defer a.deinit();

    try testing.expectEqual(
        @as(?usize, null),
        std.mem.indexOf(u8, a.tree.strings.extra.items, "X&"),
    );
    try testing.expectEqual(@as(usize, 1), a.tree.diagnostics.items.len);
    try testing.expectEqual(ast.Span{ .start = 16, .end = 17 }, a.tree.diagnostics.items[0].span);

    var buf: [1]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 1), decls.len);
    const element = declaratorInit(&a.tree, decls[0]);
    const attributes = jsxAttributes(&a.tree, element);
    try testing.expectEqual(@as(usize, 2), attributes.len);
    try testing.expectEqualStrings("a", attributeName(&a, attributes[0]));
    try testing.expectEqualStrings("c", attributeName(&a, attributes[1]));
}

// 负例自证：回退只退试读读出来的那一段，保留下来的属性里的实体字符串照旧进池，
// 同一文本之后还能正常驻留（退掉字节后驻留表里的旧键必须一起清）
test "a kept jsx attribute still interns its decoded string after a rollback" {
    const source = "const e=<div a= b=\"X&amp;\" @ c />;\nconst f = <div d=\"X&amp;\" />;\n" ++
        "const g = <p q=\"X&amp;\" />;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
    defer a.deinit();

    try testing.expectEqualStrings("X&", a.tree.strings.extra.items);
    var buf: [3]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 3), decls.len);
    for (decls[1..]) |decl| {
        const attributes = jsxAttributes(&a.tree, declaratorInit(&a.tree, decl));
        try testing.expectEqual(@as(usize, 1), attributes.len);
        const value = a.tree.data(attributes[0]).jsx_attribute.value;
        try testing.expectEqualStrings("X&", a.tree.string(a.tree.data(value).string_literal.value));
    }
}

// 跳过的坏值组里的注释是源码的注释，不随组一起丢，也不因跳过而重复收
test "a comment inside a skipped jsx brace group survives once" {
    const source = "let x; let x = <div a=1 {/[{]/ /* c */} b={2} />;\nlet tail;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
    defer a.deinit();

    try testing.expectEqual(@as(usize, 1), a.tree.comments.len);
    try testing.expectEqual(ast.Span{ .start = 31, .end = 38 }, a.tree.comments[0].span);
    try testing.expectEqual(ast.Comment.Type.block, a.tree.comments[0].type);
}

// 每层坏值跟着一个嵌套元素值：试读不能把内层再读一遍，否则深度每加四层约 ×16。
// 行为下限是每层都还在 —— 属性、值位元素和各自的诊断一条不少
test "a chain of nested broken jsx attributes keeps every level" {
    const alloc = testing.allocator;
    const depth: usize = 20;
    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(alloc);
    try source.appendSlice(alloc, "let x; let x = ");
    for (0..depth - 1) |_| try source.appendSlice(alloc, "<D a=1 b=");
    try source.appendSlice(alloc, "<D />");
    for (0..depth - 1) |_| try source.appendSlice(alloc, " />");
    try source.appendSlice(alloc, ";\nlet tail;\n");

    var a = try helpers.analyzeAllowErrors(source.items, .{ .lang = .tsx });
    defer a.deinit();

    // 两个声明位各一条重名诊断，加每层一个 `a=1` 的坏值；最深那层没有
    try testing.expectEqual(depth + 1, a.tree.diagnostics.items.len);
    var elements: usize = 0;
    var attributes: usize = 0;
    for (a.tree.nodes.items(.data)) |data| {
        switch (data) {
            .jsx_element => elements += 1,
            .jsx_attribute => attributes += 1,
            else => {},
        }
    }
    try testing.expectEqual(depth, elements);
    // 每层 `a` 与 `b`；最内层没有
    try testing.expectEqual((depth - 1) * 2, attributes);
}

fn countNamed(a: *const helpers.Analyzed, name: []const u8) usize {
    var count: usize = 0;
    for (a.sem.symbols) |symbol| {
        if (std.mem.eql(u8, a.tree.string(symbol.name), name)) count += 1;
    }
    return count;
}
