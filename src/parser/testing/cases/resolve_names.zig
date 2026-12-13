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

fn countNamed(a: *const helpers.Analyzed, name: []const u8) usize {
    var count: usize = 0;
    for (a.sem.symbols) |symbol| {
        if (std.mem.eql(u8, a.tree.string(symbol.name), name)) count += 1;
    }
    return count;
}
