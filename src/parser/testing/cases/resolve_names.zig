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
    // 合法的 `import.meta` 定。无效的 `import.<名字>` 只是带恢复节点的错：它既不是模块
    // 信号，也不该让定位规则多报一条 tsc 没有的诊断。负例与正例只差决定性的那个输入，
    // 同一组断言在正例上有输出，所以负例的沉默来自判据而不是提前返回。
    const Signal = struct {
        source: []const u8,
        meta: bool,
        augmentation: bool,
        // 剩下那条诊断：17012 是无效属性，0 是定位规则
        code: u16,
        span: [2]u32,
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
        try testing.expectEqual(@as(usize, 1), script.diagnostics.items.len);
        const diagnostic = script.diagnostics.items[0];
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

    var buf: [2]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 2), decls.len);
    const init = declaratorInit(&a.tree, decls[1]);
    try testing.expectEqual(
        ast.NodeTag.arrow_function_expression,
        std.meta.activeTag(a.tree.data(init)),
    );
    const params = a.tree.data(init).arrow_function_expression.params;
    try testing.expect(a.tree.data(params).formal_parameters.rest != .null);

    // 解析错 + 重声明两条：恢复不该把让位的 rest 规则再放出来
    try testing.expectEqual(@as(usize, 2), a.tree.diagnostics.items.len);
    const parse_error = a.tree.diagnostics.items[0];
    try testing.expectEqual(@as(u16, 0), parse_error.code);
    try testing.expectEqual(ast.Span{ .start = 39, .end = 40 }, parse_error.span);
    try testing.expectEqualStrings("Expected an expression, but found ';'", parse_error.message);
    const redeclaration = a.tree.diagnostics.items[1];
    try testing.expectEqual(@as(u16, 0), redeclaration.code);
    try testing.expectEqual(ast.Span{ .start = 11, .end = 12 }, redeclaration.span);
    try testing.expectEqualStrings(
        "Cannot redeclare block-scoped variable 'x'",
        redeclaration.message,
    );
}

test "a broken jsx attribute value keeps the element and its duplicate name" {
    const source = "let x; let x = <div a={} />;\nconst t = ;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .tsx });
    defer a.deinit();

    var buf: [2]ast.NodeIndex = undefined;
    const decls = declarations(&a.tree, &buf);
    try testing.expectEqual(@as(usize, 2), decls.len);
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

    try testing.expectEqual(@as(usize, 2), a.tree.diagnostics.items.len);
    try testing.expectEqual(
        ast.Span{ .start = 39, .end = 40 },
        a.tree.diagnostics.items[0].span,
    );
    try testing.expectEqual(ast.Span{ .start = 11, .end = 12 }, a.tree.diagnostics.items[1].span);
    try testing.expectEqualStrings(
        "Cannot redeclare block-scoped variable 'x'",
        a.tree.diagnostics.items[1].message,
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
        "A rest parameter cannot have a trailing comma",
        a.tree.diagnostics.items[0].message,
    );
}

test "a duplicate name is still reported when the file has a parse error" {
    const source = "let x; let x;\nconst t = ;\n";
    var a = try helpers.analyzeAllowErrors(source, .{ .lang = .ts });
    defer a.deinit();

    try testing.expectEqual(@as(usize, 2), a.tree.diagnostics.items.len);
    try testing.expectEqualStrings(
        "Expected an expression, but found ';'",
        a.tree.diagnostics.items[0].message,
    );
    try testing.expectEqual(ast.Span{ .start = 11, .end = 12 }, a.tree.diagnostics.items[1].span);
    try testing.expectEqualStrings(
        "Cannot redeclare block-scoped variable 'x'",
        a.tree.diagnostics.items[1].message,
    );
}

fn countNamed(a: *const helpers.Analyzed, name: []const u8) usize {
    var count: usize = 0;
    for (a.sem.symbols) |symbol| {
        if (std.mem.eql(u8, a.tree.string(symbol.name), name)) count += 1;
    }
    return count;
}
