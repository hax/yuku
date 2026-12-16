//! The statement rules that depend on where a declaration sits: the modifier order
//! tsc still parses, an export assignment at the top level of an ambient file, and
//! `import ... =` in a JavaScript file.
//!
//! Every expectation is the diagnostic tsc 7.1.0-beta reports for the same source:
//! the code, the byte span, and the message.

const std = @import("std");
const parser = @import("parser");

const ast = parser.ast;
const testing = std.testing;

const helpers = @import("../helpers.zig");

const Diag = struct {
    start: u32,
    end: u32,
    code: u16,
    message: []const u8,
};

/// `with` 语句自己那条类型规则（TS2410），与严格的 TS1101 各一条
const with_not_supported =
    "The 'with' statement is not supported. All symbols in a 'with' block will have type 'any'.";

fn printDiagnostics(tree: *const ast.Tree) void {
    for (tree.diagnostics.items) |d| {
        std.debug.print("  {d}..{d} code={d} {s}\n", .{ d.span.start, d.span.end, d.code, d.message });
    }
}

fn expectDiagnostics(
    label: []const u8,
    source: []const u8,
    options: parser.Options,
    expect: []const Diag,
) !void {
    var tree = try parser.parse(testing.allocator, source, options);
    defer tree.deinit();
    try expectTreeDiagnostics(label, &tree, expect);
}

/// 同一条规则的整份文件判定（`checkFilePlacement`）要等语义阶段，所以这里跑一遍。
fn expectCheckedDiagnostics(
    label: []const u8,
    source: []const u8,
    options: parser.Options,
    expect: []const Diag,
) !void {
    var tree = try parser.parse(testing.allocator, source, options);
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    try expectTreeDiagnostics(label, &tree, expect);
}

fn expectTreeDiagnostics(label: []const u8, tree: *const ast.Tree, expect: []const Diag) !void {
    if (tree.diagnostics.items.len != expect.len) {
        std.debug.print("{s}: {d} diagnostics, expected {d}\n", .{
            label, tree.diagnostics.items.len, expect.len,
        });
        printDiagnostics(tree);
        return error.UnexpectedDiagnosticCount;
    }
    for (tree.diagnostics.items, expect) |d, e| {
        if (d.span.start != e.start or d.span.end != e.end or d.code != e.code or
            !std.mem.eql(u8, d.message, e.message))
        {
            std.debug.print("{s}: {d}..{d} code={d} {s}, expected {d}..{d} code={d} {s}\n", .{
                label,   d.span.start, d.span.end, d.code,    d.message,
                e.start, e.end,        e.code,     e.message,
            });
            return error.UnexpectedDiagnostic;
        }
    }
}

fn countTag(tree: *const ast.Tree, comptime tag: ast.NodeTag) usize {
    var count: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        if (std.meta.activeTag(tree.data(@fromBackingInt(i))) == tag) count += 1;
    }
    return count;
}

const Exported = struct {
    class: ast.Class,
    /// `export declare class` 那条路径给的是 `.type`，这里必须一致
    export_kind: ast.ImportOrExportKind,
};

/// The single class the statement declares, reached through its `export`.
fn exportedClass(tree: *const ast.Tree) !Exported {
    var found: ?Exported = null;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const node: ast.NodeIndex = @fromBackingInt(i);
        const data = tree.data(node);
        if (std.meta.activeTag(data) != .export_named_declaration) continue;
        const named = data.export_named_declaration;
        if (named.declaration == .null) continue;
        const declaration = tree.data(named.declaration);
        if (std.meta.activeTag(declaration) != .class or found != null) {
            return error.UnexpectedDeclaration;
        }
        found = .{ .class = declaration.class, .export_kind = named.export_kind };
    }
    return found orelse error.ExportNotFound;
}

// tsc parses a declaration whose modifiers are out of order (`abstract export`,
// `declare export`, `abstract declare export`) and reports TS1029 on the first
// misplaced modifier, naming the modifier it must precede. `export` before
// `declare` before `abstract` is the order tsc 7.1.1-rc enforces.
test "a misplaced export keeps the declaration" {
    const Case = struct {
        source: []const u8,
        at: u32,
        modifier: []const u8,
        preceding: []const u8,
        /// 只对 class 有意义：树里那个 class 的修饰符
        class: ?struct { declare: bool, abstract: bool } = null,
    };
    const cases = [_]Case{
        .{
            .source = "abstract export class A {}\n",
            .at = 9,
            .modifier = "export",
            .preceding = "abstract",
            .class = .{ .declare = false, .abstract = true },
        },
        .{
            .source = "declare export class A {}\n",
            .at = 8,
            .modifier = "export",
            .preceding = "declare",
            .class = .{ .declare = true, .abstract = false },
        },
        .{
            .source = "declare abstract export class A {}\n",
            .at = 17,
            .modifier = "export",
            .preceding = "declare",
            .class = .{ .declare = true, .abstract = true },
        },
        // tsc 7.1.1-rc: `declare` 排 `abstract` 前面，错位在更早的 `declare` 上
        .{
            .source = "abstract declare export class A {}\n",
            .at = 9,
            .modifier = "declare",
            .preceding = "abstract",
            .class = .{ .declare = true, .abstract = true },
        },
        .{
            .source = "abstract export declare class A {}\n",
            .at = 9,
            .modifier = "export",
            .preceding = "abstract",
            .class = .{ .declare = true, .abstract = true },
        },
        .{ .source = "declare export interface I {}\n", .at = 8, .modifier = "export", .preceding = "declare" },
        .{ .source = "declare export type T = number;\n", .at = 8, .modifier = "export", .preceding = "declare" },
        .{ .source = "declare export function f(): void;\n", .at = 8, .modifier = "export", .preceding = "declare" },
        .{ .source = "declare export const enum E { A }\n", .at = 8, .modifier = "export", .preceding = "declare" },
        .{ .source = "declare export var v: number;\n", .at = 8, .modifier = "export", .preceding = "declare" },
        .{ .source = "declare export namespace N {}\n", .at = 8, .modifier = "export", .preceding = "declare" },
        // `export` 后换行是正常的 export 写法
        .{
            .source = "declare export\nclass A {}\n",
            .at = 8,
            .modifier = "export",
            .preceding = "declare",
            .class = .{ .declare = true, .abstract = false },
        },
    };
    for (cases) |case| {
        const message = try std.fmt.allocPrint(
            testing.allocator,
            "'{s}' modifier must precede '{s}' modifier.",
            .{ case.modifier, case.preceding },
        );
        defer testing.allocator.free(message);

        var tree = try parser.parse(testing.allocator, case.source, .{ .lang = .ts });
        defer tree.deinit();

        try expectDiagnostics(case.source, case.source, .{ .lang = .ts }, &.{.{
            .start = case.at,
            .end = case.at + @as(u32, @intCast(case.modifier.len)),
            .code = 1029,
            .message = message,
        }});

        // 声明仍然是带修饰符的那个：`declare` 不降级成普通 export
        if (case.class) |expected| {
            const exported = try exportedClass(&tree);
            try testing.expectEqual(expected.declare, exported.class.declare);
            try testing.expectEqual(expected.abstract, exported.class.abstract);
            try testing.expectEqual(
                if (expected.declare) ast.ImportOrExportKind.type else ast.ImportOrExportKind.value,
                exported.export_kind,
            );
        }
    }
}

// `declare` 保留下来才有 TS1183：报告顺序也是 tsc 的，先码后实现体。
test "a misplaced export keeps declare ambient" {
    const source = "declare export class C { m() { return 1; } }\n";
    try expectDiagnostics(source, source, .{ .lang = .ts }, &.{
        .{
            .start = 8,
            .end = 14,
            .code = 1029,
            .message = "'export' modifier must precede 'declare' modifier.",
        },
        .{
            .start = 29,
            .end = 30,
            .code = 1183,
            .message = "An implementation cannot be declared in ambient contexts.",
        },
    });

    // 负例与上面只差 `declare`：同一处判定，非 ambient 的 class 与只有签名的
    // ambient class 都沉默
    const silent =
        \\class A { m() { return 1; } }
        \\declare class B { m(): void; }
        \\
    ;
    try expectDiagnostics("ambient implementations", silent, .{ .lang = .ts }, &.{});
}

test "the legal modifier orders stay silent" {
    const source =
        \\export declare class A {}
        \\export abstract class B { abstract m(): void; }
        \\export declare abstract class C { abstract m(): void; }
        \\declare abstract class D { abstract m(): void; }
        \\declare class F {}
        \\abstract class G { abstract m(): void; }
        \\
    ;
    try expectDiagnostics("legal modifier orders", source, .{ .lang = .ts }, &.{});
}

// tsc 7.1.1-rc: `abstract` 后的 `declare` 报 TS1029（锚 `declare`，声明仍是带两个
// 修饰符的 class）；块内、导出、装饰器路径同一形态照报。合法顺序 `declare abstract`
// 与它只差顺序，AST 的两个修饰符标志相同，沉默来自顺序判定。
test "declare must precede abstract on a class" {
    const order = "'declare' modifier must precede 'abstract' modifier.";
    var tree = try parser.parse(testing.allocator, "abstract declare class A {}\n", .{ .lang = .ts });
    defer tree.deinit();
    try expectTreeDiagnostics("abstract declare class", &tree, &.{.{
        .start = 9,
        .end = 16,
        .code = 1029,
        .message = order,
    }});
    const statement = tree.extra(tree.data(tree.root).program.body)[0];
    switch (tree.data(statement)) {
        .class => |declaration| {
            try testing.expect(declaration.declare);
            try testing.expect(declaration.abstract);
        },
        else => return error.UnexpectedDeclaration,
    }

    // 负例自证：与正例只差修饰符顺序，两个标志都在，零诊断
    try expectDiagnostics("declare abstract class", "declare abstract class A {}\n", .{ .lang = .ts }, &.{});
    var legal = try parser.parse(testing.allocator, "declare abstract class A {}\n", .{ .lang = .ts });
    defer legal.deinit();
    const legal_statement = legal.extra(legal.data(legal.root).program.body)[0];
    switch (legal.data(legal_statement)) {
        .class => |declaration| {
            try testing.expect(declaration.declare);
            try testing.expect(declaration.abstract);
        },
        else => return error.UnexpectedDeclaration,
    }

    // 块内与单语句位置：首修饰符是 `abstract` 的 class 不报 TS1184，TS1029 照报
    try expectDiagnostics("block abstract declare", "{ abstract declare class A {} }\n", .{ .lang = .ts }, &.{.{
        .start = 11,
        .end = 18,
        .code = 1029,
        .message = order,
    }});
    try expectCheckedDiagnostics("nested abstract declare class", "if (true) abstract declare class A {}\n", .{ .lang = .ts }, &.{
        .{ .start = 19, .end = 26, .code = 1029, .message = order },
        .{
            .start = 33,
            .end = 34,
            .code = 1156,
            .message = "'class' declarations can only be declared inside a block.",
        },
    });

    // 导出：`export abstract declare` 锚 declare；合法顺序沉默。声明体自己的诊断排在后面
    try expectDiagnostics("exported abstract declare", "export abstract declare class A {}\n", .{ .lang = .ts }, &.{.{
        .start = 16,
        .end = 23,
        .code = 1029,
        .message = order,
    }});
    try expectDiagnostics("exported declare abstract", "export declare abstract class A {}\n", .{ .lang = .ts }, &.{});
    try expectCheckedDiagnostics(
        "ambient body after abstract declare",
        "abstract declare class A { m() {} }\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 9, .end = 16, .code = 1029, .message = order },
            .{
                .start = 31,
                .end = 32,
                .code = 1183,
                .message = "An implementation cannot be declared in ambient contexts.",
            },
        },
    );
    var exported_tree = try parser.parse(
        testing.allocator,
        "export abstract declare class A {}\n",
        .{ .lang = .ts },
    );
    defer exported_tree.deinit();
    const exported = try exportedClass(&exported_tree);
    try testing.expect(exported.class.declare and exported.class.abstract);

    // 装饰器路径（class.parseClass / 导出装饰器入口）读同一套修饰符顺序
    try expectDiagnostics("decorated abstract declare", "@x() abstract declare class A {}\n", .{ .lang = .ts }, &.{.{
        .start = 14,
        .end = 21,
        .code = 1029,
        .message = order,
    }});
    try expectDiagnostics("decorated export abstract declare", "@x() export abstract declare class A {}\n", .{ .lang = .ts }, &.{.{
        .start = 21,
        .end = 28,
        .code = 1029,
        .message = order,
    }});
    try expectDiagnostics("decorated default abstract declare", "export default @x(() => 0) abstract declare class {}\n", .{ .lang = .ts }, &.{.{
        .start = 36,
        .end = 43,
        .code = 1029,
        .message = order,
    }});
    try expectDiagnostics("block decorated abstract declare", "{ @dec abstract declare class A {} }\n", .{ .lang = .ts }, &.{.{
        .start = 16,
        .end = 23,
        .code = 1029,
        .message = order,
    }});

    // 嵌套位置带 export：TS1184 先报，顺序诊断让位（首修饰符是 export）
    try expectCheckedDiagnostics("nested export abstract declare", "if (true) export abstract declare class A {}\n", .{ .lang = .ts }, &.{.{
        .start = 10,
        .end = 16,
        .code = 1184,
        .message = "Modifiers cannot appear here.",
    }});

    // ambient 模块 block：顺序错在 declare 上先于 TS1038；合法的 declare abstract 仍报 TS1038
    try expectDiagnostics("abstract declare in an ambient block", "declare module \"m\" { abstract declare class A {} }\n", .{ .lang = .ts }, &.{.{
        .start = 30,
        .end = 37,
        .code = 1029,
        .message = order,
    }});
    try expectDiagnostics("declare abstract in an ambient block", "declare module \"m\" { declare abstract class A {} }\n", .{ .lang = .ts }, &.{.{
        .start = 21,
        .end = 28,
        .code = 1038,
        .message = "A 'declare' modifier cannot be used in an already ambient context.",
    }});
    // ambient block 里的 abstract export：顺序错在 export 上，TS1038 让位
    try expectCheckedDiagnostics(
        "abstract export declare in an ambient block",
        "declare namespace N { abstract export declare class A {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 31,
            .end = 37,
            .code = 1029,
            .message = "'export' modifier must precede 'abstract' modifier.",
        }},
    );

    // 命名空间默认导出先报 TS1319（default 在顺序检查之前）；ambient 模块默认导出报 TS1029
    try expectCheckedDiagnostics(
        "abstract declare default export in a namespace",
        "namespace N { export default @dec abstract declare class A {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 21,
            .end = 28,
            .code = 1319,
            .message = "A default export can only be used in an ECMAScript-style module.",
        }},
    );
    try expectCheckedDiagnostics(
        "abstract declare default export in an ambient module",
        "declare module \"m\" { export default @dec abstract declare class A {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 50,
            .end = 57,
            .code = 1029,
            .message = order,
        }},
    );

    // 负例自证：`with` 的 body 里 binder 不跑，顺序错被闸门挡下；AST 两个修饰符都在
    const with_source = "with ({}) { abstract declare class A {} }\n";
    var with_tree = try parser.parse(testing.allocator, with_source, .{ .lang = .ts });
    defer with_tree.deinit();
    _ = try parser.semantic.analyze(&with_tree, .{ .check = true });
    try testing.expectEqual(@as(usize, 2), with_tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 0), with_tree.diagnostics.items[0].code);
    try testing.expectEqual(@as(u16, 2410), with_tree.diagnostics.items[1].code);
    const with_statements = with_tree.extra(with_tree.data(with_tree.root).program.body);
    const with_body = with_tree.data(with_statements[0]).with_statement.body;
    const with_inner = with_tree.extra(with_tree.data(with_body).block_statement.body);
    try testing.expectEqual(@as(usize, 1), with_inner.len);
    switch (with_tree.data(with_inner[0])) {
        .class => |declaration| {
            try testing.expect(declaration.declare);
            try testing.expect(declaration.abstract);
        },
        else => return error.UnexpectedDeclaration,
    }
}
// TS2714 在 ambient 文件顶层与 ambient 模块里是同一条规则，只是走不同的入口。
// tsc 的修饰符诊断有优先级：语境自己报错（嵌套位置、已 ambient 的 `declare`）时，
// 同一条语句上的 TS1029 让位；首修饰符是 `abstract` 的 class 不报位置错误，所以那时
// 顺序错误照报。
test "the modifier order error yields to the context error" {
    const modifiers_here = "Modifiers cannot appear here.";
    const order = "'export' modifier must precede 'declare' modifier.";
    try expectCheckedDiagnostics(
        "nested declare export",
        "{ declare export class C {} }\n",
        .{ .lang = .ts },
        &.{.{ .start = 2, .end = 9, .code = 1184, .message = modifiers_here }},
    );
    try expectCheckedDiagnostics(
        "declare export in an ambient block",
        "declare namespace N { declare export class C {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 22,
            .end = 29,
            .code = 1038,
            .message = "A 'declare' modifier cannot be used in an already ambient context.",
        }},
    );
    // 非 ambient 的模块 block 里没有语境错误，顺序错误照报
    try expectCheckedDiagnostics(
        "declare export in a namespace",
        "namespace N { declare export class C {} }\n",
        .{ .lang = .ts },
        &.{.{ .start = 22, .end = 28, .code = 1029, .message = order }},
    );
    // 首修饰符是 `abstract` 的 class 不报位置错误
    try expectDiagnostics(
        "abstract export in a block",
        "{ abstract export class C {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 11,
            .end = 17,
            .code = 1029,
            .message = "'export' modifier must precede 'abstract' modifier.",
        }},
    );
}

// misplaced-export 扫描要认出 `default`：`declare export default class` 在 `export`
// 上报 TS1029，声明仍是 ambient 的 default 导出。
test "a misplaced export in front of a default declaration" {
    try expectCheckedDiagnostics(
        "misplaced export before default class",
        "declare export default class C { m() { return 1; } }\n",
        .{ .lang = .ts },
        &.{
            .{
                .start = 8,
                .end = 14,
                .code = 1029,
                .message = "'export' modifier must precede 'declare' modifier.",
            },
            .{
                .start = 37,
                .end = 38,
                .code = 1183,
                .message = "An implementation cannot be declared in ambient contexts.",
            },
        },
    );
    // 负例：带 `declare` 的匿名 default 签名在 ambient 语境里没有 TS2391
    try expectCheckedDiagnostics(
        "declared default signature",
        "declare export default function (): void;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 8,
            .end = 14,
            .code = 1029,
            .message = "'export' modifier must precede 'declare' modifier.",
        }},
    );
}

// 一条声明的修饰符错误只报一条：`export` 写错位置或 `declare` 重复之后，模块 block
// 里的 TS1319 让位。负例与正例只差修饰符本身，证明让位的是「已经报了修饰符错误」
// 这个事实，不是「带修饰符」。
test "a default export in a namespace yields to a modifier error" {
    const order = "'export' modifier must precede 'declare' modifier.";
    try expectCheckedDiagnostics(
        "redundant declare before a default export",
        "declare namespace N { declare export default class C {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 22,
            .end = 29,
            .code = 1038,
            .message = "A 'declare' modifier cannot be used in an already ambient context.",
        }},
    );
    try expectCheckedDiagnostics(
        "misplaced export before a default export",
        "namespace N { declare export default class C {} }\n",
        .{ .lang = .ts },
        &.{.{ .start = 22, .end = 28, .code = 1029, .message = order }},
    );
    try expectCheckedDiagnostics(
        "misplaced abstract export before a default export",
        "namespace N { abstract export default class C {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 23,
            .end = 29,
            .code = 1029,
            .message = "'export' modifier must precede 'abstract' modifier.",
        }},
    );
    // 负例：修饰符合法时 TS1319 照报，`abstract` 在 `export` 之后也一样
    try expectCheckedDiagnostics(
        "default export of an abstract class in a namespace",
        "namespace N { export default abstract class C {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 21,
            .end = 28,
            .code = 1319,
            .message = "A default export can only be used in an ECMAScript-style module.",
        }},
    );
    try expectCheckedDiagnostics(
        "default export of a class in a namespace",
        "namespace N { export default class C {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 21,
            .end = 28,
            .code = 1319,
            .message = "A default export can only be used in an ECMAScript-style module.",
        }},
    );
}

// `declare export default` 后面 tsc 只把 class / function / interface 读成声明，其余
// 是默认导出的表达式；保留字连表达式都起不了，报 TS1109 并停在语句边界。
test "a default export without a declaration reports the expression" {
    const expression_expected = "Expression expected.";
    try expectDiagnostics(
        "const after a default modifier",
        "declare export default const\n",
        .{ .lang = .ts },
        &.{.{ .start = 23, .end = 28, .code = 1109, .message = expression_expected }},
    );
    // 缺表达式的默认导出停在 `default` 后，`var` 和下一行的 `let` 各自保留为独立声明。
    const followed = "declare export default var x = 1;\nlet y = 2;\n";
    var tree = try parser.parse(testing.allocator, followed, .{ .lang = .ts });
    defer tree.deinit();
    try expectTreeDiagnostics(followed, &tree, &.{.{
        .start = 23,
        .end = 26,
        .code = 1109,
        .message = expression_expected,
    }});
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .variable_declaration));
    // 负例：声明头的 `class` 走声明那条路，没有 TS1109
    try expectDiagnostics(
        "class after a default modifier",
        "declare export default class C {}\n",
        .{ .lang = .ts },
        &.{.{
            .start = 8,
            .end = 14,
            .code = 1029,
            .message = "'export' modifier must precede 'declare' modifier.",
        }},
    );
    // 负例：装饰器后面跟的是 class，也还是声明
    try expectDiagnostics(
        "decorated class after a default modifier",
        "declare export default @dec class C {}\n",
        .{ .lang = .ts },
        &.{.{
            .start = 8,
            .end = 14,
            .code = 1029,
            .message = "'export' modifier must precede 'declare' modifier.",
        }},
    );
}

// `declare export default <expression>` 是带修饰符的 export assignment：tsc 在顶层报
// TS1120，`.js` 里一条都不报；声明形态不带这条。
test "a declared export assignment reports its modifiers" {
    const modifiers_message = "An export assignment cannot have modifiers.";
    try expectCheckedDiagnostics(
        "declared default expression",
        "declare export default foo;\n",
        .{ .lang = .ts },
        &.{.{ .start = 0, .end = 7, .code = 1120, .message = modifiers_message }},
    );
    try expectCheckedDiagnostics(
        "declared default class keeps the declaration rule",
        "declare export default class C {}\n",
        .{ .lang = .ts },
        &.{.{
            .start = 8,
            .end = 14,
            .code = 1029,
            .message = "'export' modifier must precede 'declare' modifier.",
        }},
    );
    // 负例：没有修饰符的 export assignment 合法；`.js` 的同一形态两边都不报
    try expectCheckedDiagnostics(
        "plain default expression",
        "export default foo;\n",
        .{ .lang = .ts },
        &.{},
    );
    try expectCheckedDiagnostics(
        "declared default expression in js",
        "declare export default foo;\n",
        .{ .lang = .js },
        &.{},
    );

    // block ambient 的 TS2714 也走文件级闸门：后面那个 `class` 让语句缺分号，tsc 只剩
    // `';' expected`，这条 ambient 规则让位；语句完好时它照报（下一条），沉默确实来自
    // 闸门而不是判定没跑。
    const ambient_message =
        "The expression of an export assignment must be an identifier or qualified name" ++
        " in an ambient context.";
    try expectCheckedDiagnostics(
        "unterminated default export in an ambient block",
        "declare module \"x\" { export default 1 class C {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 38,
            .end = 43,
            .code = 0,
            .message = "Expected ';' after the statement, but found 'class'",
        }},
    );
    try expectCheckedDiagnostics(
        "well formed default export in an ambient block",
        "declare module \"x\" { export default 1; }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 36,
            .end = 37,
            .code = 2714,
            .message = ambient_message,
        }},
    );
}

// `import.foo` 起得了表达式：tsc 的 parseMetaProperty 照造节点，TS17012 由 checker 报。
// 语句因此完整，TS1120 与 TS2714 都成立，并且排在表达式自己的诊断之前（tsc 的顺序）。
test "a meta property with the wrong name keeps the export assignment" {
    const modifiers_message = "An export assignment cannot have modifiers.";
    const ambient_message =
        "The expression of an export assignment must be an identifier or qualified name" ++
        " in an ambient context.";
    const import_property = "'foo' is not a valid meta-property for keyword 'import'";
    const source = "declare export default import.foo;\n";
    try expectDiagnostics("declared default meta property", source, .{ .lang = .ts }, &.{
        .{ .start = 0, .end = 7, .code = 1120, .message = modifiers_message },
        .{ .start = 23, .end = 33, .code = 2714, .message = ambient_message },
        .{ .start = 30, .end = 33, .code = 17012, .message = import_property },
    });
    // 那条 17012 是语义层的：它不挡上面两条修饰符规则（语法层的 parse 错才挡）
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(ast.Layer.semantic, tree.diagnostics.items[2].layer);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .meta_property));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .export_default_declaration));

    // `meta` 本身不报；表达式位置的同一形态只报 17012
    try expectDiagnostics("a correct meta property", "declare export default import.meta;\n", .{ .lang = .ts }, &.{
        .{ .start = 0, .end = 7, .code = 1120, .message = modifiers_message },
        .{ .start = 23, .end = 34, .code = 2714, .message = ambient_message },
    });
    try expectDiagnostics("a meta property in an expression", "const a = import.foo;\n", .{ .lang = .ts }, &.{
        .{ .start = 17, .end = 20, .code = 17012, .message = import_property },
    });
    try expectDiagnostics("a new target meta property", "new.foo;\n", .{ .lang = .ts }, &.{
        .{
            .start = 4,
            .end = 7,
            .code = 17012,
            .message = "'foo' is not a valid meta-property for keyword 'new'",
        },
    });

    // 负例自证：标记起不了名字时 tsc 只报 TS1003、不造节点，这里同样停在标记上——
    // 闸门判的是「那个标记是不是名字」，不是「属性名对不对」
    try expectDiagnostics("a meta property without a name", "import.};\n", .{ .lang = .ts }, &.{
        .{
            .start = 7,
            .end = 8,
            .code = 0,
            .message = "'}' is not a valid meta-property for keyword 'import'",
        },
    });
    // 单独的 `import` 起不了表达式：语句没有干净的表达式，两条修饰符规则都不报
    try expectDiagnostics("a bare import", "declare export default import;\n", .{ .lang = .ts }, &.{
        .{ .start = 23, .end = 29, .code = 1109, .message = "Expression expected." },
    });
}

// 装饰器写在 `export` 前面时，`default` 后面的 `declare` 仍是表达式：tsc 只把 class /
// function / interface / abstract class 与装饰器读成声明头。改前 yuku 走装饰器那条路把
// 它读成 declare class，树里留着一条假的声明，还多报一条 TS1184。
test "a declared default export after a decorator is an expression" {
    const modifiers_here = "Modifiers cannot appear here.";
    const default_export =
        "A default export must be at the top level of a file or module declaration.";

    // 正例：语句在 `class` 上缺分号（tsc 的 TS1005 就在这个 span 上），没有任何
    // 修饰符规则；`class C {}` 留给下一条语句，块里不再有错位的 `}`
    try expectDiagnostics(
        "decorated default export of a name",
        "{ @dec export default declare class C {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 30,
            .end = 35,
            .code = 0,
            .message = "Expected ';' after the statement, but found 'class'",
        }},
    );
    // 树里没有 declare class：默认导出的是表达式 `declare`，后面的 `class C {}` 是另一条
    // 语句；默认导出那条从装饰器起（tsc 的 TS1319 覆盖它）
    var tree = try parser.parse(testing.allocator, "{ @dec export default declare class C {} }\n", .{
        .lang = .ts,
    });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .class));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .export_default_declaration));
    // 语句读得完时它就是一条默认导出的表达式：嵌套位置报 TS1258
    try expectDiagnostics(
        "decorated default export of a bare name",
        "{ @dec export default declare; }\n",
        .{ .lang = .ts },
        &.{.{ .start = 2, .end = 3, .code = 1258, .message = default_export }},
    );

    // 负例自证：`abstract` 是声明头，装饰器 + abstract class 照旧安静；没有装饰器时
    // `declare class` 仍是声明，TS1184 那条判定照旧命中
    try expectDiagnostics(
        "decorated abstract class",
        "@dec export default abstract class C {}\n",
        .{ .lang = .ts },
        &.{},
    );
    try expectDiagnostics(
        "decorated declare class",
        "{ @dec declare class C {} }\n",
        .{ .lang = .ts },
        &.{.{ .start = 7, .end = 14, .code = 1184, .message = modifiers_here }},
    );

    // 装饰器贴在默认导出的表达式上：语句从装饰器起，模块 block 的 TS1319 覆盖它；
    // 缺分号的 `class` 留在同一条语句里，不吞后面的 `}`
    const default_in_namespace =
        "A default export can only be used in an ECMAScript-style module.";
    try expectDiagnostics(
        "decorated default export in a namespace",
        "namespace N { @mark export default declare class C {} }\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 14, .end = 42, .code = 1319, .message = default_in_namespace },
            .{
                .start = 43,
                .end = 48,
                .code = 0,
                .message = "Expected ';' after the statement, but found 'class'",
            },
        },
    );
    try expectDiagnostics(
        "decorated default export of an expression in a namespace",
        "namespace N { @d export default 1; }\n",
        .{ .lang = .ts },
        &.{.{ .start = 14, .end = 34, .code = 1319, .message = default_in_namespace }},
    );
    // 换行让语句在名字后结束：TS1319 的锚点仍是装饰器
    try expectDiagnostics(
        "decorated default export split by a line break",
        "namespace N { @mark export default declare\nclass C {} }\n",
        .{ .lang = .ts },
        &.{.{ .start = 14, .end = 42, .code = 1319, .message = default_in_namespace }},
    );

    // 装饰器贴在非 class 声明上：tsc 只报 TS1206，锚第一个装饰器的 `@`。文件顶层没有
    // 别的位置规则，所以那条默认导出表达式在这里也报它
    const decorators_here = "Decorators are not valid here.";
    try expectDiagnostics(
        "decorated variable declaration",
        "@d var x = 1;\n",
        .{ .lang = .ts },
        &.{.{ .start = 0, .end = 1, .code = 1206, .message = decorators_here }},
    );
    try expectDiagnostics(
        "decorated function declaration",
        "namespace N { @d function f() {} }\n",
        .{ .lang = .ts },
        &.{.{ .start = 14, .end = 15, .code = 1206, .message = decorators_here }},
    );
    try expectDiagnostics(
        "decorated default export at the top level",
        "@d export default declare;\n",
        .{ .lang = .ts },
        &.{.{ .start = 0, .end = 1, .code = 1206, .message = decorators_here }},
    );
    // `.js` 里同一条来自 parser：锚整个装饰器
    try expectDiagnostics(
        "decorated variable declaration in JavaScript",
        "@d var x = 1;\n",
        .{ .lang = .js },
        &.{.{ .start = 0, .end = 2, .code = 1206, .message = decorators_here }},
    );
    // `.js` 的 TS1206 是 parser 的规则，`with` 的 body 里照报：tsc 的 binder 闸门只管
    // 它自己那批（下面那条负例是同一道闸门的 TS 一侧）
    try expectDiagnostics(
        "decorated variable declaration in a JavaScript with body",
        "with ({}) { @d const n = 0; }\n",
        .{ .lang = .js },
        &.{.{ .start = 12, .end = 14, .code = 1206, .message = decorators_here }},
    );
    // 负例自证：`with` 的 body 里 binder 不跑，这条一条都不报（同一条判据见
    // `skipsEarlyErrors` 的其它调用点）
    try expectCheckedDiagnostics(
        "decorated variable declaration in a with body",
        "with ({}) { @d var x = 1; }\n",
        .{ .lang = .ts, .source_type = .module },
        &.{
            .{ .start = 0, .end = 27, .code = 0, .message = "'with' statements are not allowed in strict mode." },
            .{ .start = 0, .end = 27, .code = 2410, .message = with_not_supported },
        },
    );
    // 缺分号收尾的那条语句把 parse error 记到下一条语句上：它在 .d.ts 里的声明起始
    // 规则（TS1046）让位，干净文件里同一条 class 照报
    try expectDiagnostics(
        "declaration after an unterminated statement",
        "let x = 1 let z = 2;\nclass C {}\n",
        .{ .lang = .dts },
        &.{.{
            .start = 10,
            .end = 13,
            .code = 0,
            .message = "Expected ';' after the statement, but found 'let'",
        }},
    );
    try expectDiagnostics(
        "declaration in a clean declaration file",
        "class C {}\n",
        .{ .lang = .dts },
        &.{.{
            .start = 0,
            .end = 5,
            .code = 1046,
            .message = "Top-level declarations in .d.ts files must start with either a" ++
                " 'declare' or 'export' modifier.",
        }},
    );

    // 负例：`declare export default declare;` 不是装饰器语句，第二条 `declare` 是名字
    try expectDiagnostics(
        "declared default export of a bare name",
        "declare export default declare;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 0,
            .end = 7,
            .code = 1120,
            .message = "An export assignment cannot have modifiers.",
        }},
    );
}

// TS1120 与 TS2714 只在语句读完时成立：`declare export default null const tail=1;`
// 在 tsc 那边只剩 `';' expected`，残缺语句上的修饰符与 ambient 规则都不算。嵌套位置上
// 同一条语句报默认导出的位置错误，与 `export default` 开头那条同一个入口。
test "a declared default export reports only once its statement ends" {
    const modifiers_message = "An export assignment cannot have modifiers.";
    const ambient_message =
        "The expression of an export assignment must be an identifier or qualified name" ++
        " in an ambient context.";
    const default_export =
        "A default export must be at the top level of a file or module declaration.";

    // 正例：语句读完，两条都报
    try expectDiagnostics(
        "declared default expression",
        "declare export default null;\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 0, .end = 7, .code = 1120, .message = modifiers_message },
            .{ .start = 23, .end = 27, .code = 2714, .message = ambient_message },
        },
    );
    // 负例：语句没读完时同一条判定沉默，只剩缺分号那条
    try expectDiagnostics(
        "unterminated declared default expression",
        "declare export default null const tail=1;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 28,
            .end = 33,
            .code = 0,
            .message = "Expected ';' after the statement, but found 'const'",
        }},
    );
    // 同一道闸门管 ambient 文件顶层的 TS2714：`.d.ts` 里语句没读完时 tsc 也只有
    // `';' expected`，那条 ambient 规则让位。TS17012 也一样：它是 checker 的语法规则，
    // 整份文件有解析错误时与 TS2714 / TS1120 一批让位（tsc 7.1.0-beta 实测只剩
    // `';' expected`，语义侧为空）
    try expectDiagnostics(
        "unterminated declared default expression in a declaration file",
        "declare export default import.oops const next: 0;\n",
        .{ .lang = .dts },
        &.{.{
            .start = 35,
            .end = 40,
            .code = 0,
            .message = "Expected ';' after the statement, but found 'const'",
        }},
    );
    // 负例：表达式自己报了 parse 错（`super;` 起不了表达式）时同样沉默
    try expectDiagnostics(
        "declared default expression that is not an expression",
        "declare export default super;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 28,
            .end = 29,
            .code = 0,
            .message = "'super' must be followed by an argument list or member access.",
        }},
    );
    // 嵌套位置：修饰符与 ambient 两条都不报，位置错误照报（同一条入口）
    try expectDiagnostics(
        "nested declared default expression",
        "{ declare export default null; }\n",
        .{ .lang = .ts },
        &.{.{ .start = 2, .end = 9, .code = 1258, .message = default_export }},
    );
}

// `default` 后面能起表达式的保留字照常读成表达式，再由 TS2714 判它不是名字：
// `null`、`true`、`this` 与动态 `import()`、`new X()` 都是这一档。表达式读不成
// （`new;`）时 tsc 那条 export assignment 没有干净的表达式，TS1120 与 TS2714 都不报。
test "a reserved word after a declared default export is an expression" {
    const modifiers = "An export assignment cannot have modifiers.";
    const not_a_name = "The expression of an export assignment must be an identifier or qualified" ++
        " name in an ambient context.";
    const cases = [_]struct { label: []const u8, source: []const u8, end: u32 }{
        .{ .label = "null", .source = "declare export default null;\n", .end = 27 },
        .{ .label = "true", .source = "declare export default true;\n", .end = 27 },
        .{ .label = "this", .source = "declare export default this;\n", .end = 27 },
        .{ .label = "dynamic import", .source = "declare export default import(\"m\");\n", .end = 34 },
        .{ .label = "new", .source = "declare export default new X();\n", .end = 30 },
    };
    for (cases) |case| try expectDiagnostics(
        case.label,
        case.source,
        .{ .lang = .ts },
        &.{
            .{ .start = 0, .end = 7, .code = 1120, .message = modifiers },
            .{ .start = 23, .end = case.end, .code = 2714, .message = not_a_name },
        },
    );

    // ambient 语境（.d.ts 顶层）同一条：TS1120 与 TS2714 都在
    try expectDiagnostics(
        "declaration file",
        "declare export default null;\n",
        .{ .lang = .dts },
        &.{
            .{ .start = 0, .end = 7, .code = 1120, .message = modifiers },
            .{ .start = 23, .end = 27, .code = 2714, .message = not_a_name },
        },
    );

    // 负例自证：同一个 `new` 头缺构造函数时表达式读不成，两条修饰符规则一条都不报，
    // 只剩表达式自己那条错误——所以上面那两条例子的位置确实来自「表达式读干净了」
    try expectDiagnostics(
        "an expression that does not parse",
        "declare export default new;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 26,
            .end = 27,
            .code = 0,
            .message = "Expected an expression, but found ';'",
        }},
    );
    // 单独一个 `import` 也起不了表达式：停在 `import` 上报 TS1109，不进表达式那条路
    try expectDiagnostics(
        "a bare import",
        "declare export default import;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 23,
            .end = 29,
            .code = 1109,
            .message = "Expression expected.",
        }},
    );
    // 反向对照：能起表达式的保留字之外，`const` 仍停在标记上报 TS1109
    try expectDiagnostics(
        "a declaration keyword after default",
        "declare export default const;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 23,
            .end = 28,
            .code = 1109,
            .message = "Expression expected.",
        }},
    );
}

// async 声明也走统一的导出包装：`declare export default async function` 被 export
// 包住之后，文件才算有模块语法，后面的 `declare global` 才不是 TS2669。
test "an async default export keeps the export wrapper" {
    const source = "declare export default async function f(): Promise<void>;\n" ++
        "declare global {}\n";
    try expectCheckedDiagnostics(
        "async default export",
        source,
        .{ .lang = .ts },
        &.{.{
            .start = 8,
            .end = 14,
            .code = 1029,
            .message = "'export' modifier must precede 'declare' modifier.",
        }},
    );
    // 包装存在：语句是 default 导出，里面是声明形态的函数
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .export_default_declaration));
    const statement = tree.extra(tree.data(tree.root).program.body)[0];
    const declaration = tree.data(statement).export_default_declaration.declaration;
    const function = tree.data(declaration).function;
    try testing.expectEqual(ast.FunctionType.ts_declare_function, function.type);
    try testing.expect(function.async);
}

// 修饰符诊断按语言与源码顺序发射：`.js` 里先报的是「只有 TypeScript 才有」那条码，
// 修饰符顺序与位置规则让位；TS 里顺序错误照报。同一条声明的位置错误排在声明体自己的
// 诊断之前（tsc 在解析声明体之前就报它）。
test "modifier diagnostics follow the language and the source order" {
    const modifiers_here = "Modifiers cannot appear here.";
    const import_equals = "'import ... =' can only be used in TypeScript files.";
    const order = "'export' modifier must precede 'declare' modifier.";
    const declare_modifier = "The 'declare' modifier can only be used in TypeScript files.";
    // `.js`：整条语句已经报了 TS8002 / TS8009，顺序错误与位置错误不再叠加
    try expectDiagnostics(
        "js misplaced export on an alias",
        "declare export import x = y;\n",
        .{ .lang = .js },
        &.{.{ .start = 0, .end = 28, .code = 8002, .message = import_equals }},
    );
    try expectDiagnostics(
        "js nested declare",
        "{ declare class C {} }\n",
        .{ .lang = .js },
        &.{.{ .start = 2, .end = 9, .code = 8009, .message = declare_modifier }},
    );
    // 负例：同一写法在 TS 里报的是顺序错误本身；`.js` 里没有 8xxx 可报时位置错误照报
    try expectDiagnostics(
        "ts misplaced export on an alias",
        "declare export import x = y;\n",
        .{ .lang = .ts },
        &.{.{ .start = 8, .end = 14, .code = 1029, .message = order }},
    );
    // tsc 的 TS1233 只给没有声明的 export，带声明的那条由修饰符规则报
    try expectDiagnostics(
        "js nested export",
        "{ export class C {} }\n",
        .{ .lang = .js },
        &.{
            .{ .start = 2, .end = 8, .code = 1184, .message = modifiers_here },
        },
    );
    // 位置错误排在声明体之前：`declare class C { m() {} }` 里 TS1184 在 TS1183 之前
    try expectDiagnostics(
        "nested declare class",
        "{ declare class C { m() {} } }\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 2, .end = 9, .code = 1184, .message = modifiers_here },
            .{
                .start = 24,
                .end = 25,
                .code = 1183,
                .message = "An implementation cannot be declared in ambient contexts.",
            },
        },
    );
    // 负例：没有声明体的那条只报一次 TS1184（两条路径不重复）
    try expectDiagnostics(
        "nested declared const",
        "{ declare const x: number; }\n",
        .{ .lang = .ts },
        &.{.{ .start = 2, .end = 9, .code = 1184, .message = modifiers_here }},
    );
    // 声明自己的解析出错时 TS1184 让位：tsc 的语法检查在整份文件解析完才跑，那时参数
    // 恢复已经进表，只有那条解析错误（上面几条负例是同一道闸门的正向一侧）
    try expectDiagnostics(
        "nested declare class with a broken parameter",
        "{ declare class C { method(;) {} } }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 27,
            .end = 28,
            .code = 0,
            .message = "Expected an identifier or a destructuring pattern, but found ';'",
        }},
    );
    // tsc 的闸门是整份文件的：前一条语句的解析错误同样让后面语句的 TS1184 让位
    try expectDiagnostics(
        "nested declared const after a broken statement",
        "{ declare class C { method(;) {} } } { declare const y: number; }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 27,
            .end = 28,
            .code = 0,
            .message = "Expected an identifier or a destructuring pattern, but found ';'",
        }},
    );
}

// 装饰器不是修饰符：语句以装饰器开头时 TS1184 锚 `export` 关键字。装饰器分列
// export 两侧时后置装饰器也在 class 的装饰器列表里，关键字不能从列表末尾推断。
test "a decorated export anchors the modifiers error at export" {
    const modifiers_here = "Modifiers cannot appear here.";
    const after_export =
        "Decorators may not appear after 'export' or 'export default' if they also appear before" ++
        " 'export'.";
    const cases = [_]struct {
        source: []const u8,
        export_start: u32,
        statement_end: u32,
        /// `@b` 在 export 后面的那条，只有它存在时才多报
        after_export_span: ?[2]u32,
    }{
        .{
            .source = "{ @a export @b class C {} }\n",
            .export_start = 5,
            .statement_end = 25,
            .after_export_span = .{ 12, 14 },
        },
        .{
            .source = "{ @a @b export class C {} }\n",
            .export_start = 8,
            .statement_end = 25,
            .after_export_span = null,
        },
        .{
            .source = "{ @a /* export */ export class C {} }\n",
            .export_start = 18,
            .statement_end = 35,
            .after_export_span = null,
        },
    };
    for (cases) |case| {
        // tsc 的 TS1233 只给没有声明的 export；这条带 class 声明，只报修饰符那条。
        // 位置码排在语句自己的诊断之前（装饰器分列 export 两侧那条在解析时就报了）
        const modifier_error: Diag = .{
            .start = case.export_start,
            .end = case.export_start + 6,
            .code = 1184,
            .message = modifiers_here,
        };
        const expected: []const Diag = if (case.after_export_span) |span| &.{
            modifier_error,
            .{ .start = span[0], .end = span[1], .code = 0, .message = after_export },
        } else &.{modifier_error};
        try expectDiagnostics(case.source, case.source, .{ .lang = .ts }, expected);
    }

    // 负例：同一形态放到文件顶层就不报 TS1184（位置判定本身仍在跑）
    const top = "@a export @b class C {}\n";
    try expectDiagnostics("top level decorated export", top, .{ .lang = .ts }, &.{.{
        .start = 10,
        .end = 12,
        .code = 0,
        .message = after_export,
    }});
}

// 声明头是装饰器时 TS1184 仍然锚第一个修饰符——`declare export default @dec class`
// 报在 `declare` 上、`export @dec declare class` 报在 `export` 上、`@dec declare class`
// 报在 `declare` 上——并且和 tsc 一样排在声明体的诊断之前（文中 `m() {}` 的 TS1183）。
test "a decorated declaration reports the modifiers error on the first modifier" {
    const modifiers_here = "Modifiers cannot appear here.";
    const implementation = "An implementation cannot be declared in ambient contexts.";
    const cases = [_]struct { source: []const u8, expect: []const Diag }{
        .{
            .source = "{ declare export default @dec class C {} }\n",
            .expect = &.{.{ .start = 2, .end = 9, .code = 1184, .message = modifiers_here }},
        },
        .{
            // 带声明的 export 只报修饰符那条，TS1233 只给没有声明的 export
            .source = "{ export @dec declare class C {} }\n",
            .expect = &.{.{ .start = 2, .end = 8, .code = 1184, .message = modifiers_here }},
        },
        .{
            .source = "{ @dec export declare class C {} }\n",
            .expect = &.{.{ .start = 7, .end = 13, .code = 1184, .message = modifiers_here }},
        },
        .{
            .source = "{ @dec declare class C { m() {} } }\n",
            .expect = &.{
                .{ .start = 7, .end = 14, .code = 1184, .message = modifiers_here },
                .{ .start = 29, .end = 30, .code = 1183, .message = implementation },
            },
        },
        // 装饰器写在 `export` 后面（P2-6 的两个头形）：TS1184 排在同一条语句的
        // TS1183 之前，锚第一个修饰符
        .{
            .source = "{ export @sealed declare class C { p() {} } }\n",
            .expect = &.{
                .{ .start = 2, .end = 8, .code = 1184, .message = modifiers_here },
                .{ .start = 39, .end = 40, .code = 1183, .message = implementation },
            },
        },
        .{
            .source = "{ declare export @sealed class C { p() {} } }\n",
            .expect = &.{
                .{ .start = 2, .end = 9, .code = 1184, .message = modifiers_here },
                .{ .start = 39, .end = 40, .code = 1183, .message = implementation },
            },
        },
        .{
            .source = "function f() { declare export default @dec class C {} }\n",
            .expect = &.{.{ .start = 15, .end = 22, .code = 1184, .message = modifiers_here }},
        },
    };
    for (cases) |case| {
        try expectDiagnostics(case.source, case.source, .{ .lang = .ts }, case.expect);
    }

    // 负例与上面只差一个修饰符或位置：没有修饰符的 `@dec class`、首修饰符是
    // `abstract` 的 class、以及模块 block 里的同一条都沉默。装饰器形态照样进树，
    // 说明沉默的是位置判定而不是解析。
    const silent =
        \\{ @dec class C {} }
        \\{ @dec abstract class C {} }
        \\namespace N { @dec declare class C {} }
        \\
    ;
    try expectDiagnostics("decorated declarations without a misplaced modifier", silent, .{ .lang = .ts }, &.{});
    var tree = try parser.parse(testing.allocator, silent, .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 3), countTag(&tree, .class));
    var decorated: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const data = tree.data(@fromBackingInt(i));
        if (std.meta.activeTag(data) != .class) continue;
        if (tree.extra(data.class.decorators).len > 0) decorated += 1;
    }
    try testing.expectEqual(@as(usize, 3), decorated);
}

test "an ambient file reports the export assignment expression" {
    const Declare = "declare const A: number;\n";
    const message =
        "The expression of an export assignment must be an identifier or qualified name" ++
        " in an ambient context.";

    const paren_source = Declare ++ "export = (A);\n";
    try expectDiagnostics(paren_source, paren_source, .{ .lang = .dts }, &.{.{
        .start = 34,
        .end = 37,
        .code = 2714,
        .message = message,
    }});

    const binary_source = Declare ++ "export = 1 + 1;\n";
    try expectDiagnostics(binary_source, binary_source, .{ .lang = .dts }, &.{.{
        .start = 34,
        .end = 39,
        .code = 2714,
        .message = message,
    }});

    const default_source = Declare ++ "export default (A);\n";
    try expectDiagnostics(default_source, default_source, .{ .lang = .dts }, &.{.{
        .start = 40,
        .end = 43,
        .code = 2714,
        .message = message,
    }});

    // 名字形态、非表达式的 default 导出保持沉默
    const name_source = Declare ++ "export = A;\n";
    try expectDiagnostics(name_source, name_source, .{ .lang = .dts }, &.{});
    const qualified_source = Declare ++ "export = A.B;\n";
    try expectDiagnostics(qualified_source, qualified_source, .{ .lang = .dts }, &.{});
    const default_name_source = Declare ++ "export default A;\n";
    try expectDiagnostics(default_name_source, default_name_source, .{ .lang = .dts }, &.{});
    const default_class_source = "export default class C {}\n";
    try expectDiagnostics(default_class_source, default_class_source, .{ .lang = .dts }, &.{});

    // 模块 block 的那条不变，也不会被顶层规则重复报一次
    const block_source = "declare module \"m\" { export = (A) }\n";
    try expectDiagnostics(block_source, block_source, .{ .lang = .ts }, &.{.{
        .start = 30,
        .end = 33,
        .code = 2714,
        .message = message,
    }});
}
// 文件是不是模块只有整份文件读完才知道：`import.meta` 也算模块语法，脚本里的
// 顶层 `declare global` 报 TS2669，global 块再检查直接嵌套的 global 与带引号模块。
test "the file level module fact decides the global placement" {
    const global_nesting =
        "Augmentations for the global scope can only be directly nested in external modules or" ++
        " ambient module declarations.";
    // 脚本：没有模块语法，连 `import.meta` 都没有
    try expectCheckedDiagnostics(
        "script global augmentation",
        "declare global {}\n",
        .{ .lang = .ts },
        &.{.{ .start = 8, .end = 14, .code = 2669, .message = global_nesting }},
    );
    // `import.meta` 在第 0 行就让文件成为模块：`declare module "m"` 成了增强
    try expectCheckedDiagnostics(
        "import meta makes the file a module",
        "import.meta;\ndeclare module \"m\" { global {} module \"z\" {} }\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 34, .end = 40, .code = 2669, .message = global_nesting },
            .{
                .start = 51,
                .end = 54,
                .code = 2435,
                .message = "Ambient modules cannot be nested in other modules or namespaces.",
            },
        },
    );
    // global 块直接嵌套 global 块即使在外层合法时也不合法
    try expectCheckedDiagnostics(
        "global inside a global augmentation",
        "export {};\ndeclare global { global {} }\n",
        .{ .lang = .ts },
        &.{.{ .start = 28, .end = 34, .code = 2669, .message = global_nesting }},
    );
    // 负例：同一个顶层 global 在模块文件里合法，名字形态的侧效 import 也算模块
    try expectCheckedDiagnostics(
        "global augmentation in a module",
        "import \"m\";\ndeclare global {}\n",
        .{ .lang = .ts },
        &.{},
    );
    try expectCheckedDiagnostics(
        "module declaration in a script stays an ambient module",
        "declare module \"m\" { global {} }\n",
        .{ .lang = .ts },
        &.{},
    );
}

test "global augmentation exports are checked only at valid placement" {
    // 同一个 global 块只增删文件级 export；脚本里的 TS2669 证明位置判断已运行。
    try expectCheckedDiagnostics("script global export", "declare global { export {}; }\n", .{ .lang = .ts }, &.{.{
        .start = 8,
        .end = 14,
        .code = 2669,
        .message = "Augmentations for the global scope can only be directly nested in external modules or ambient module declarations.",
    }});
    const forbidden = "Exports and export assignments are not permitted in module augmentations.";
    try expectCheckedDiagnostics("global export before module indicator", "declare global { export {}; } export {};\n", .{ .lang = .ts }, &.{.{
        .start = 17,
        .end = 23,
        .code = 2666,
        .message = forbidden,
    }});
    try expectCheckedDiagnostics("global export in an ambient module", "declare module \"m\" { global { export {}; } }\n", .{ .lang = .ts }, &.{.{
        .start = 30,
        .end = 36,
        .code = 2666,
        .message = forbidden,
    }});
}

test "global augmentation export rules retain source order" {
    const forbidden = "Exports and export assignments are not permitted in module augmentations.";
    const expression = "The expression of an export assignment must be an identifier or qualified name in an ambient context.";
    const default = "A module cannot have multiple default exports.";
    try expectCheckedDiagnostics(
        "an assignment collides with a declaration in the same augmentation",
        "declare global { export default 1; export default class C {} } export {};",
        .{ .lang = .ts },
        &.{
            .{ .start = 17, .end = 23, .code = 2666, .message = forbidden },
            .{ .start = 17, .end = 34, .code = 2528, .message = default },
            .{ .start = 32, .end = 33, .code = 2714, .message = expression },
            .{ .start = 56, .end = 57, .code = 2528, .message = default },
        },
    );
    // 同一个名字的外层导出不进入增强自身的导出表；增强位置规则照跑。
    try expectCheckedDiagnostics(
        "a default export outside the augmentation is a separate declaration",
        "declare global { export default 1; } export default class C {}",
        .{ .lang = .ts },
        &.{
            .{ .start = 17, .end = 23, .code = 2666, .message = forbidden },
            .{ .start = 32, .end = 33, .code = 2714, .message = expression },
        },
    );
}

// ambient 语境里的初值：`var` / `let` 与带注解的 `const` 报 TS1039，没有注解的
// `const` 只收字面量（TS1254）。`export` 包在外面不改声明本身。
test "ambient initializers report through the export wrapper" {
    const not_allowed = "Initializers are not allowed in ambient contexts.";
    const const_literal =
        "A 'const' initializer in an ambient context must be a string or numeric literal or" ++
        " literal enum reference.";
    const cases = [_]struct { label: []const u8, source: []const u8, diag: Diag }{
        .{
            .label = "exported const call",
            .source = "export declare const x = foo();\n",
            .diag = .{ .start = 25, .end = 30, .code = 1254, .message = const_literal },
        },
        .{
            .label = "exported const in an ambient namespace",
            .source = "declare namespace N { export const x = foo(); }\n",
            .diag = .{ .start = 39, .end = 44, .code = 1254, .message = const_literal },
        },
        .{
            .label = "negative boolean",
            .source = "declare const x = -true;\n",
            .diag = .{ .start = 18, .end = 23, .code = 1254, .message = const_literal },
        },
        .{
            .label = "annotated const",
            .source = "declare const x: number = 1;\n",
            .diag = .{ .start = 26, .end = 27, .code = 1039, .message = not_allowed },
        },
        .{
            .label = "exported var",
            .source = "export declare var x = 1;\n",
            .diag = .{ .start = 23, .end = 24, .code = 1039, .message = not_allowed },
        },
    };
    for (cases) |case| try expectDiagnostics(
        case.label,
        case.source,
        .{ .lang = .ts },
        &.{case.diag},
    );

    // 负例：同一处判定放过字面量与负号数字；正例里 `foo()` 与 `-true` 被同一条批判掉
    const silent =
        \\declare const literal = 1;
        \\declare const text = "s";
        \\declare const negative = -1;
        \\declare const big = -1n;
        \\declare class C { readonly p = 1; }
        \\
    ;
    try expectDiagnostics("ambient literal initializers", silent, .{ .lang = .ts }, &.{});
}

test "ambient const and readonly initializers accept possible literal enum subscripts" {
    // 同一枚举的静态键沉默，换为变量键则由同一闸门报 TS1254。
    const source = "declare namespace N { enum E { A = \"a\" } const key = \"A\"; " ++
        "const x = E[key]; const y = E[\"A\"], z = E[`A`]; }\n" ++
        "declare class C { readonly x = N.E[\"A\"]; }\n";
    try expectDiagnostics("ambient enum subscripts", source, .{ .lang = .ts }, &.{.{
        .start = 68,
        .end = 74,
        .code = 1254,
        .message = "A 'const' initializer in an ambient context must be a string or numeric literal or literal enum reference.",
    }});
}

// `with` 的 body 里 tsc 的 binder 不跑，TS1232 / TS1234 / TS1235 / TS1184 都不报，
// 只剩 parser 自己的规则（TS1316 与 with 本身）。
test "the with body keeps only the parser placement rules" {
    const cases = [_][]const u8{
        "with ({}) { import x = M.x; declare global {} }\n",
        "with ({}) { declare const x: number; }\n",
        "with ({}) { namespace N {} }\n",
        // TS1038 与 ambient 初值规则同样来自 binder，body 里一条都不报
        "with ({}) { declare namespace N { declare const a = foo(); } }\n",
        "with ({}) { declare var a = 1; }\n",
        // TS1392 也一样：`with` 的 body 里没有那条 import 别名的规则
        "with ({}) { import type x = y; }\n",
        // TS1079 / TS1029 / TS2435 同属 binder：body 里的 namespace、错位的修饰符与
        // 嵌套的带引号模块一条都不报
        "with ({}) { namespace N { declare import x = y; } }\n",
        "with ({}) { namespace N { declare export class C {} } }\n",
        "with ({}) { namespace N { abstract export class C {} } }\n",
        "with ({}) { abstract declare class A {} }\n",
        "with ({}) { namespace A { namespace B { declare module \"x\" {} } } }\n",
        // TS1120 与 TS2714 也不在 body 里报：`declare` 的 export assignment 只剩 with 自己
        "with ({}) { declare export default null; }\n",
    };
    for (cases) |source| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
        // 只有 with 自己的那条；位置规则一条都没进来
        // `with` 自己那两条：TS1101 与 TS2410，body 里的规则一条都没进来
        try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
        try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);
        try testing.expect(std.mem.endsWith(
            u8,
            tree.diagnostics.items[0].message,
            "not allowed in strict mode.",
        ));
        try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[1].code);
        try testing.expectEqualStrings(with_not_supported, tree.diagnostics.items[1].message);
    }

    // 正例：同一条 1038 与初值规则在没有 `with` 时照报——同一批判定，差别只在容器
    try expectCheckedDiagnostics(
        "ambient declare outside the with body",
        "declare namespace N { declare const a = foo(); }\n",
        .{ .lang = .ts },
        &.{
            .{
                .start = 22,
                .end = 29,
                .code = 1038,
                .message = "A 'declare' modifier cannot be used in an already ambient context.",
            },
            .{
                .start = 40,
                .end = 45,
                .code = 1254,
                .message = "A 'const' initializer in an ambient context must be a string or numeric" ++
                    " literal or literal enum reference.",
            },
        },
    );
    // 正例：把同样的声明搬进普通 block，位置规则照报——同一批判定，差别只在容器
    try expectDiagnostics(
        "outside the with body",
        "{ import x = M.x; declare const x2: number; namespace N {} }\n",
        .{ .lang = .ts },
        &.{
            .{
                .start = 2,
                .end = 8,
                .code = 1232,
                .message = "An import declaration can only be used at the top level of a namespace" ++
                    " or module.",
            },
            .{
                .start = 18,
                .end = 25,
                .code = 1184,
                .message = "Modifiers cannot appear here.",
            },
            .{
                .start = 44,
                .end = 53,
                .code = 1235,
                .message = "A namespace declaration is only allowed at the top level of a namespace" ++
                    " or module.",
            },
        },
    );
}

// tsc 的 checker 不进入 `with` 的 body，TS1035 与 TS1036 在那里没有发射点：带引号的
// 模块与 ambient 里的普通语句都只剩 with 自己那条。`with` 语句本身仍按外层容器判，
// 它进来报 TS1036 时 body 的标志已经复原。
test "a with body silences the ambient module and statement errors" {
    const quoted = "Only ambient modules can use quoted names.";
    const statements_in_ambient = "Statements are not allowed in ambient contexts.";
    const body =
        \\with ({}) { namespace N { module "x" {} } }
        \\with ({}) { declare namespace N { 1; } }
        \\
    ;
    try expectDiagnostics("with body", body, .{ .lang = .ts }, &.{});
    // 沉默来自闸门而不是解析放弃：两条声明与那条语句都在树上
    var tree = try parser.parse(testing.allocator, body, .{ .lang = .ts });
    defer tree.deinit();
    // 两条 namespace 与那条带引号的模块都在树上，ambient 里的 `1;` 也在
    try testing.expectEqual(@as(usize, 3), countTag(&tree, .ts_module_declaration));
    try testing.expectEqual(@as(usize, 3), countTag(&tree, .ts_module_block));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .expression_statement));

    // 正例：同一对声明移出 `with` 各报自己那条，同一条判定的闸门确实走到了
    try expectDiagnostics(
        "ambient module outside the with body",
        "namespace N { module \"x\" {} }\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 21, .end = 24, .code = 1035, .message = quoted },
            .{
                .start = 21,
                .end = 24,
                .code = 2435,
                .message = "Ambient modules cannot be nested in other modules or namespaces.",
            },
        },
    );
    try expectDiagnostics(
        "ambient statement outside the with body",
        "declare namespace N { 1; }\n",
        .{ .lang = .ts },
        &.{.{ .start = 22, .end = 23, .code = 1036, .message = statements_in_ambient }},
    );

    // 反向：`with` 语句自己处在 ambient 容器里时那条 TS1036 照报，body 里的 `1;` 不报
    try expectDiagnostics(
        "an ambient container keeps the statement error of its with",
        "declare namespace N { with (o) { 1; } }\n",
        .{ .lang = .ts },
        &.{.{ .start = 22, .end = 26, .code = 1036, .message = statements_in_ambient }},
    );
}

// 闸门只跳过报告：body 里的声明体与 import 别名照常在树上，沉默因此来自闸门，
// 而不是解析提前放弃。
test "the with body still parses the declarations it silences" {
    var tree = try parser.parse(
        testing.allocator,
        "with ({}) { namespace N { declare import x = y; } }\n",
        .{ .lang = .ts },
    );
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[1].code);
    try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[1].code);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_module_declaration));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_import_equals_declaration));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_module_block));

    // 正例：同一批声明移出 `with` 各报自己那条码，负例确实走到了判定点
    try expectDiagnostics(
        "import alias with declare in a namespace",
        "namespace N { declare import x = y; }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 14,
            .end = 21,
            .code = 1079,
            .message = "A 'declare' modifier cannot be used with an import declaration.",
        }},
    );
    try expectDiagnostics(
        "misplaced export on a declare class in a namespace",
        "namespace N { declare export class C {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 22,
            .end = 28,
            .code = 1029,
            .message = "'export' modifier must precede 'declare' modifier.",
        }},
    );
    try expectDiagnostics(
        "ambient module nested in two namespaces",
        "namespace A { namespace B { declare module \"x\" {} } }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 43,
            .end = 46,
            .code = 2435,
            .message = "Ambient modules cannot be nested in other modules or namespaces.",
        }},
    );
}

// TS2668 不随 binder 一起让位：`with` 的 body 里 `export declare module "x"` 照报，
// 闸门不能一刀切在 body 上
test "the with body keeps the export on an ambient module" {
    const exported_ambient_module = "'export' modifier cannot be applied to ambient modules" ++
        " and module augmentations since they are always visible.";
    const strict_mode = "'with' statements are not allowed in strict mode.";
    try expectCheckedDiagnostics(
        "exported ambient module in a with body",
        "with ({}) { export declare module \"x\" {} }\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 12, .end = 18, .code = 2668, .message = exported_ambient_module },
            .{ .start = 0, .end = 42, .code = 0, .message = strict_mode },
            .{ .start = 0, .end = 42, .code = 2410, .message = with_not_supported },
        },
    );
    try expectCheckedDiagnostics(
        "exported ambient module in a namespace in a with body",
        "with ({}) { namespace N { export declare module \"x\" {} } }\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 26, .end = 32, .code = 2668, .message = exported_ambient_module },
            .{ .start = 0, .end = 58, .code = 0, .message = strict_mode },
            .{ .start = 0, .end = 58, .code = 2410, .message = with_not_supported },
        },
    );
}

// 带引号的模块名只有真的 ambient 上下文才是 ambient module 声明：非 ambient 的
// `module "m"` 只报 TS1035，`.js` 的 ambient 块走 TS8003，两者都不跑 TS2714。
test "only an ambient quoted module block checks its export assignment" {
    const quoted = "Only ambient modules can use quoted names.";
    // 负例：`module "m"`（没有 declare）只有 TS1035；同一条 export 检查在 ambient
    // 块里仍然报（见下一个用例）
    try expectDiagnostics(
        "non ambient quoted module",
        "module \"m\" { export = 1; }\n",
        .{ .lang = .ts },
        &.{.{ .start = 7, .end = 10, .code = 1035, .message = quoted }},
    );
    // 同一 block 里 TS1316 照报：它是 parser 的规则，不随 block 的语境分流
    try expectDiagnostics(
        "non ambient quoted module with a global export",
        "module \"m\" { export as namespace X; }\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 7, .end = 10, .code = 1035, .message = quoted },
            .{
                .start = 13,
                .end = 35,
                .code = 1316,
                .message = "Global module exports may only appear at top level.",
            },
        },
    );
    // 负例证明上面那条是「block 的语境」在分流而不是检查没跑：同一个 `export =`
    // 放进命名空间 block 就报 TS1063
    try expectDiagnostics(
        "namespace export assignment",
        "namespace N { export = 1; }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 14,
            .end = 25,
            .code = 1063,
            .message = "An export assignment cannot be used in a namespace.",
        }},
    );
    try expectDiagnostics(
        "ambient quoted module",
        "declare module \"m\" { export = 1; }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 30,
            .end = 31,
            .code = 2714,
            .message = "The expression of an export assignment must be an identifier or qualified" ++
                " name in an ambient context.",
        }},
    );
    // .js 里 tsc 只报 TS8003，ambient 块也不叠加 TS2714
    try expectDiagnostics(
        "js ambient quoted module",
        "declare module \"m\" { export = 1; }\n",
        .{ .lang = .js },
        &.{},
    );
    // TS1316 是 TS 专属规则：`.js` 的命名空间 block 里 `export as namespace` 沉默，
    // 同一个 block 放到 TS 里才报
    try expectDiagnostics(
        "js namespace global export",
        "namespace N { export as namespace X; }\n",
        .{ .lang = .js },
        &.{.{
            .start = 10,
            .end = 11,
            .code = 8006,
            .message = "'namespace' declarations can only be used in TypeScript files.",
        }},
    );
    try expectDiagnostics(
        "ts namespace global export",
        "namespace N { export as namespace X; }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 14,
            .end = 36,
            .code = 1316,
            .message = "Global module exports may only appear at top level.",
        }},
    );
}

// `.js` 里 tsc 照样解析 `import ... =`，只在整条语句上报 TS8002；别名自己的
// `type` 规则是 TS 专属的，那里不再叠加。
test "a js import assignment reports TS8002" {
    const message = "'import ... =' can only be used in TypeScript files.";
    const cases = [_]struct { source: []const u8, end: u32 }{
        .{ .source = "import x = require(\"m\");\n", .end = 24 },
        .{ .source = "import x = y;\n", .end = 13 },
        .{ .source = "import type = require(\"m\");\n", .end = 27 },
        .{ .source = "import type x = require(\"m\");\n", .end = 29 },
        // 本地实体的 `type` 别名在 .js 里也不叠加 TS1392，只有这一条
        .{ .source = "import type x = y;\n", .end = 18 },
        // 带修饰符的三种写法从整条语句起点发射，和 tsc 一样
        .{ .source = "declare import type x = y;\n", .end = 26 },
        .{ .source = "declare import x\n= y;\n", .end = 21 },
        .{ .source = "export import x = y;\n", .end = 20 },
        .{ .source = "export import type x = y;\n", .end = 25 },
        .{ .source = "export declare import x = y;\n", .end = 28 },
    };
    for (cases) |case| try expectDiagnostics(
        case.source,
        case.source,
        .{ .lang = .js },
        &.{.{ .start = 0, .end = case.end, .code = 8002, .message = message }},
    );

    // 保留字不是别名：tsc 那边 `import function = y` 不是 import 别名，这里保持
    // 原来的解析错误，不报 TS8002
    const reserved = "import function = y;\n";
    var reserved_tree = try parser.parse(testing.allocator, reserved, .{ .lang = .js });
    defer reserved_tree.deinit();
    try testing.expect(reserved_tree.diagnostics.items.len > 0);
    for (reserved_tree.diagnostics.items) |d| try testing.expect(d.code != 8002);

    // 语句本身留下，后面的语句照常解析
    const followed = "import x = require(\"m\");\nconst after = 1;\n";
    var tree = try parser.parse(testing.allocator, followed, .{ .lang = .js });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_import_equals_declaration));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .variable_declaration));
}

// TS 里 `declare` 用在 import 别名上报 TS1079；语境自己报错时它让位。
test "declare on an import alias reports TS1079" {
    const message = "A 'declare' modifier cannot be used with an import declaration.";
    const cases = [_]struct { source: []const u8, start: u32, end: u32 }{
        .{ .source = "declare import x = y;\n", .start = 0, .end = 7 },
        .{ .source = "export declare import x = y;\n", .start = 7, .end = 14 },
        // 换行不是别名的分号点
        .{ .source = "declare import x\n= y;\n", .start = 0, .end = 7 },
    };
    for (cases) |case| try expectDiagnostics(
        case.source,
        case.source,
        .{ .lang = .ts },
        &.{.{ .start = case.start, .end = case.end, .code = 1079, .message = message }},
    );

    // 负例：同一条判定在两种语境里让位，各自只报语境那条——嵌套位置报 TS1232，
    // 已 ambient 的模块 block 报 TS1038
    try expectDiagnostics(
        "nested declare import",
        "function f() { declare import x = y; }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 15,
            .end = 22,
            .code = 1232,
            .message = "An import declaration can only be used at the top level of a namespace or module.",
        }},
    );
    try expectDiagnostics(
        "ambient declare import",
        "declare module \"m\" { declare import x = y; }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 21,
            .end = 28,
            .code = 1038,
            .message = "A 'declare' modifier cannot be used in an already ambient context.",
        }},
    );
    // 错位的 `export` 改报 TS1029，不再补 TS1079
    try expectDiagnostics(
        "misplaced export on an alias",
        "declare export import x = y;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 8,
            .end = 14,
            .code = 1029,
            .message = "'export' modifier must precede 'declare' modifier.",
        }},
    );
    // 非 ambient 的命名空间里语境没有报错，TS1079 照报：`declare` 自己把 ambient
    // 置为 true，但判优先级用的是进入声明之前的那个值
    try expectDiagnostics(
        "declare import in a namespace",
        "namespace N { declare import x = y; }\n",
        .{ .lang = .ts },
        &.{.{ .start = 14, .end = 21, .code = 1079, .message = message }},
    );
    try expectDiagnostics(
        "declared export import in a namespace",
        "namespace N { export declare import x = y; }\n",
        .{ .lang = .ts },
        &.{.{ .start = 21, .end = 28, .code = 1079, .message = message }},
    );
    // 负例：同一个 `declare import` 搬进 `with` 的 body 就沉默——binder 不进那里，
    // 1079 与语境错误都不报，只剩 with 自己的一条
    var with_tree = try parser.parse(
        testing.allocator,
        "with ({}) { declare import x = y; }\n",
        .{ .lang = .ts },
    );
    defer with_tree.deinit();
    _ = try parser.semantic.analyze(&with_tree, .{ .check = true });
    try testing.expectEqual(@as(usize, 2), with_tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 0), with_tree.diagnostics.items[0].code);
    try testing.expectEqual(@as(u16, 2410), with_tree.diagnostics.items[1].code);
}

// 别名的 `type` 只能用在 `import type x from "m"`：tsc 在整条语句上报 TS1392，
// span 含分号。`import type x = require("m")` 是合法的，不报。
test "a type-only import alias reports TS1392" {
    const message = "An import alias cannot use 'import type'";
    try expectDiagnostics(
        "type-only alias",
        "import type x = y;\n",
        .{ .lang = .ts },
        &.{.{ .start = 0, .end = 18, .code = 1392, .message = message }},
    );
    try expectDiagnostics(
        "type-only qualified alias",
        "import type x = N.y;\n",
        .{ .lang = .ts },
        &.{.{ .start = 0, .end = 20, .code = 1392, .message = message }},
    );
    // `export` 包在外面的写法也锚整条语句：别名节点自己从 `import` 起
    try expectDiagnostics(
        "exported type-only alias",
        "export import type x = y;\n",
        .{ .lang = .ts },
        &.{.{ .start = 0, .end = 25, .code = 1392, .message = message }},
    );
    try expectDiagnostics(
        "exported type-only qualified alias",
        "export import type x = a.b;\n",
        .{ .lang = .ts },
        &.{.{ .start = 0, .end = 27, .code = 1392, .message = message }},
    );
    // 不带分号时 span 停在 ASI 处，`export` 仍在里面
    try expectDiagnostics(
        "exported type-only alias without a semicolon",
        "export import type x = y\n",
        .{ .lang = .ts },
        &.{.{ .start = 0, .end = 24, .code = 1392, .message = message }},
    );
    // 旧式修饰符写法：语句从 `export` 起，这里的 span 也一样
    try expectDiagnostics(
        "exported legacy modifier alias",
        "export public import type x = y;\n",
        .{ .lang = .ts },
        &.{.{ .start = 0, .end = 32, .code = 1392, .message = message }},
    );
    // `export` 与 `declare` 都在时，TS1079 锚 `declare`，TS1392 锚整条语句。tsc 的输出
    // 按位置排：1392 从语句起点起，所以要排在起点更靠后的 1079 之前
    try expectDiagnostics(
        "exported declared type-only alias",
        "export declare import type x = y;\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 0, .end = 33, .code = 1392, .message = message },
            .{
                .start = 7,
                .end = 14,
                .code = 1079,
                .message = "A 'declare' modifier cannot be used with an import declaration.",
            },
        },
    );
    // 错位的 `export` 同理：TS1029 锚 `export`（8..14），排在 1392 之后
    try expectDiagnostics(
        "misplaced export on a type-only alias",
        "declare export import type x = y;\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 0, .end = 33, .code = 1392, .message = message },
            .{
                .start = 8,
                .end = 14,
                .code = 1029,
                .message = "'export' modifier must precede 'declare' modifier.",
            },
        },
    );
    // ambient 模块 block 里 `declare` 重复（TS1038）同样排在 1392 之后
    try expectDiagnostics(
        "redundant declare on a type-only alias in an ambient block",
        "declare namespace N { export declare import type x = y; }\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 22, .end = 55, .code = 1392, .message = message },
            .{
                .start = 29,
                .end = 36,
                .code = 1038,
                .message = "A 'declare' modifier cannot be used in an already ambient context.",
            },
        },
    );
    // 负例：`declare` 自己就是语句起点时 1079 的 span 更短，反而排在 1392 前面——同一条
    // 位置规则，两条例子的先后因此不同
    try expectDiagnostics(
        "plain declared type-only alias keeps the modifier first",
        "declare import type x = y;\n",
        .{ .lang = .ts },
        &.{
            .{
                .start = 0,
                .end = 7,
                .code = 1079,
                .message = "A 'declare' modifier cannot be used with an import declaration.",
            },
            .{ .start = 0, .end = 26, .code = 1392, .message = message },
        },
    );
    // 负例：`declare` 在非 ambient 的 namespace 里同样排在 1392 前面（两处起点相同）
    try expectDiagnostics(
        "declared type-only alias in a namespace keeps the modifier first",
        "declare namespace N { declare import type x = y; }\n",
        .{ .lang = .ts },
        &.{
            .{
                .start = 22,
                .end = 29,
                .code = 1038,
                .message = "A 'declare' modifier cannot be used in an already ambient context.",
            },
            .{ .start = 22, .end = 48, .code = 1392, .message = message },
        },
    );
    // 分号是 span 的一部分，ASI 收尾时它不在
    try expectDiagnostics(
        "type-only alias without a semicolon",
        "import type x = y\n",
        .{ .lang = .ts },
        &.{.{ .start = 0, .end = 17, .code = 1392, .message = message }},
    );
    // 修饰符各自一条：`declare` 的 TS1079 在前
    try expectDiagnostics(
        "declare type-only alias",
        "declare import type x = y;\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 0, .end = 7, .code = 1079, .message = "A 'declare' modifier cannot be used with an import declaration." },
            .{ .start = 0, .end = 26, .code = 1392, .message = message },
        },
    );
    // 负例：外部的 require 别名带 `type` 是合法的，`export` 包在外面的同一条也沉默
    try expectDiagnostics(
        "type-only require alias",
        "import type x = require(\"m\");\n",
        .{ .lang = .ts },
        &.{},
    );
    try expectDiagnostics(
        "exported type-only require alias",
        "export import type x = require(\"m\");\n",
        .{ .lang = .ts },
        &.{},
    );
}

// `.js` 里 tsc 照样解析注解与 `const enum`，只把「只有 TypeScript 才有」报成
// TS8010 / TS8006。
test "a js declaration carries the typescript only code" {
    const annotation = "Type annotations can only be used in TypeScript files.";
    const cases = [_]struct { source: []const u8, diag: Diag }{
        .{
            .source = "const x: number = 1;\n",
            .diag = .{ .start = 9, .end = 15, .code = 8010, .message = annotation },
        },
        .{
            .source = "let x: number;\n",
            .diag = .{ .start = 7, .end = 13, .code = 8010, .message = annotation },
        },
        .{
            .source = "var x: number = 1;\n",
            .diag = .{ .start = 7, .end = 13, .code = 8010, .message = annotation },
        },
        .{
            .source = "export let x: number = 1;\n",
            .diag = .{ .start = 14, .end = 20, .code = 8010, .message = annotation },
        },
        .{
            .source = "const enum E { A }\n",
            .diag = .{
                .start = 11,
                .end = 12,
                .code = 8006,
                .message = "'enum' declarations can only be used in TypeScript files.",
            },
        },
        .{
            .source = "export const enum E { A }\n",
            .diag = .{
                .start = 18,
                .end = 19,
                .code = 8006,
                .message = "'enum' declarations can only be used in TypeScript files.",
            },
        },
        // 上下文关键字也是合法的变量名：`type` / `of` / `async` 后面跟注解照样报 TS8010
        .{
            .source = "let type: number;\n",
            .diag = .{ .start = 10, .end = 16, .code = 8010, .message = annotation },
        },
        .{
            .source = "var type: number;\n",
            .diag = .{ .start = 10, .end = 16, .code = 8010, .message = annotation },
        },
        .{
            .source = "const type: number = 1;\n",
            .diag = .{ .start = 12, .end = 18, .code = 8010, .message = annotation },
        },
        .{
            .source = "let of: number;\n",
            .diag = .{ .start = 8, .end = 14, .code = 8010, .message = annotation },
        },
        .{
            .source = "let async: number;\n",
            .diag = .{ .start = 11, .end = 17, .code = 8010, .message = annotation },
        },
    };
    for (cases) |case| try expectDiagnostics(case.source, case.source, .{ .lang = .js }, &.{
        case.diag,
    });

    // 负例：同一个头对普通声明不成立，注解之外的一条都不多报
    const silent =
        \\const x = 1;
        \\let y = 2;
        \\var z = 3;
        \\
    ;
    try expectDiagnostics("js declarations", silent, .{ .lang = .js }, &.{});
    // 负例：同一个上下文关键字当名字时也只在有注解时报——没有注解的 `let type`
    // 在 `.js` 里两种语言都没有诊断
    const contextual =
        \\let type;
        \\let type = 1;
        \\
    ;
    try expectDiagnostics("js contextual names", contextual, .{ .lang = .js }, &.{});
    // 负例：同一个头在 TS 里不报，证明发射面由语言决定
    try expectDiagnostics(
        "ts contextual name",
        "let type: number;\n",
        .{ .lang = .ts },
        &.{},
    );
}

test "js import forms that are not assignments stay silent" {
    const source =
        \\import type from "m";
        \\const dynamic = import("m");
        \\const meta = import.meta;
        \\
    ;
    try expectDiagnostics("js import forms", source, .{ .lang = .js }, &.{});
}

// 三种新形态都要能进语义模型：绑定、导出与 import 记录都不能让分析失败。
test "the new shapes reach the semantic model" {
    const shapes = [_]struct { source: []const u8, options: parser.Options }{
        .{ .source = "declare export class A { m(): void; }\n", .options = .{ .lang = .ts } },
        .{ .source = "declare export interface I {}\n", .options = .{ .lang = .ts } },
        .{ .source = "declare const A: number;\nexport = (A);\n", .options = .{ .lang = .dts } },
        .{ .source = "declare const A: number;\nexport default (A);\n", .options = .{ .lang = .dts } },
        .{ .source = "import x = require(\"m\");\n", .options = .{ .lang = .js } },
    };
    for (shapes) |shape| {
        var tree = try parser.parse(testing.allocator, shape.source, shape.options);
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
    }
}

test "the with body drops the class member rules" {
    const cases = [_][]const u8{
        // ambient：字段初值、方法实现、参数属性
        "with ({}) { declare class C { p: number = 1 } }\n",
        "with ({}) { declare class C { readonly p = foo() } }\n",
        "with ({}) { declare class C { m() {} } }\n",
        "with ({}) { declare class C { get x() { return 1 } } }\n",
        "with ({}) { declare class C { constructor(private x: number); } }\n",
        // abstract 成员的实现与初值
        "with ({}) { abstract class C { abstract m() {} } }\n",
        "with ({}) { abstract class C { abstract get x() { return 1 } } }\n",
        "with ({}) { abstract class C { abstract p = 1 } }\n",
        // 成员修饰符
        "with ({}) { class C { constructor<T>() {} } }\n",
        "with ({}) { class C { accessor m() {} } }\n",
        "with ({}) { class C { declare m() {} } }\n",
        "with ({}) { class C { readonly m() {} } }\n",
        "with ({}) { class C { abstract constructor() {} } }\n",
        "with ({}) { class C { async constructor() {} } }\n",
        "with ({}) { class C { *constructor() {} } }\n",
        "with ({}) { class C { get constructor() {} } }\n",
        // 成员名字与确定赋值断言
        "with ({}) { class C { static prototype } }\n",
        "with ({}) { class C { static prototype() {} } }\n",
        "with ({}) { class C { p! = 1 } }\n",
        "with ({}) { class C { p! } }\n",
        "with ({}) { declare class C { p!: number = 1 } }\n",
        // 索引签名与 static block 的修饰符
        "with ({}) { class C { declare public [x: string]: any } }\n",
        "with ({}) { class C { @dec [x: string]: any } }\n",
        "with ({}) { class C { @dec static {} } }\n",
        // 类名与字符串名字的 constructor 字段
        "with ({}) { class {} }\n",
        "with ({}) { class extends B {} }\n",
        "with ({}) { class C { \"constructor\" = 1 } }\n",
        "with ({}) { class C { \"constructor\" } }\n",
        "with ({}) { class C { \"constructor\"?: number } }\n",
        "with ({}) { class C { static \"constructor\" = 1 } }\n",
        "with ({}) { declare class C { \"constructor\" = 1 } }\n",
        "with ({}) { class C { \"constructor\"(private x); } }\n",
    };
    for (cases) |source| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
        // 只剩 with 自己那条
        // `with` 自己那两条：TS1101 与 TS2410，body 里的规则一条都没进来
        try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
        try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);
        try testing.expect(std.mem.endsWith(
            u8,
            tree.diagnostics.items[0].message,
            "not allowed in strict mode.",
        ));
        try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[1].code);
        try testing.expectEqualStrings(with_not_supported, tree.diagnostics.items[1].message);
    }

    // 嵌套的 with：里外两层都是同一个 body 语境
    var nested = try parser.parse(
        testing.allocator,
        "with (a) { with (b) { declare class C { p = 1 } } }\n",
        .{ .lang = .ts },
    );
    defer nested.deinit();
    _ = try parser.semantic.analyze(&nested, .{ .check = true });
    // 外层 with 两条（TS1101 + TS2410），内层在自己的 body 里只剩 TS1101
    try testing.expectEqual(@as(usize, 3), nested.diagnostics.items.len);
    for (nested.diagnostics.items, [_]u16{ 0, 2410, 0 }) |diagnostic, expected| {
        try testing.expectEqual(expected, diagnostic.code);
        if (expected != 0) continue;
        try testing.expect(std.mem.endsWith(u8, diagnostic.message, "not allowed in strict mode."));
    }
}

// 沉默必须来自闸门本身：同一个 body 里成员照常建树（初值、注解、函数体都在），
// 说明解析走到了 report 所在的末尾，而不是中途放弃或提前返回。
test "the with body still parses the members it silences" {
    var tree = try parser.parse(
        testing.allocator,
        "with ({}) { declare class C { p: number = 1; readonly q = foo(); m() { return 1 } } }\n",
        .{ .lang = .ts },
    );
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[1].code);

    var class_node: ast.NodeIndex = .null;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const node: ast.NodeIndex = @fromBackingInt(i);
        if (std.meta.activeTag(tree.data(node)) == .class) class_node = node;
    }
    try testing.expect(class_node != .null);
    const members = tree.extra(tree.data(tree.data(class_node).class.body).class_body.body);
    try testing.expectEqual(@as(usize, 3), members.len);
    const field = tree.data(members[0]).property_definition;
    try testing.expect(field.value != .null);
    try testing.expect(field.type_annotation != .null);
    const readonly = tree.data(members[1]).property_definition;
    try testing.expect(readonly.readonly);
    try testing.expect(readonly.value != .null);
    const method = tree.data(members[2]).method_definition;
    try testing.expect(tree.data(method.value).function.body != .null);

    // 缺名的 class 也照常建树：闸门跳过的是那条 fail，不是整个语句
    var nameless = try parser.parse(
        testing.allocator,
        "with ({}) { class {} }\n",
        .{ .lang = .ts },
    );
    defer nameless.deinit();
    _ = try parser.semantic.analyze(&nameless, .{ .check = true });
    try testing.expectEqual(@as(usize, 2), nameless.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2410), nameless.diagnostics.items[1].code);
    var found = false;
    var index: u32 = 0;
    while (index < nameless.nodes.len) : (index += 1) {
        const node: ast.NodeIndex = @fromBackingInt(index);
        if (std.meta.activeTag(nameless.data(node)) != .class) continue;
        found = true;
        try testing.expect(nameless.data(node).class.id == .null);
    }
    try testing.expect(found);
}

// static `prototype` 这条在 body 内外只差位置：body 外照报，body 内沉默。沉默只来自
// 闸门——成员照常建树就说明 `validateElementName` 的调用点走到了，而不是中途放弃。
// tsc 在 body 里留下的是 binder 的重名判定 TS2300，那是另一条规则，这里没有它。
test "a static prototype name is reported outside a with body and silent inside" {
    try expectCheckedDiagnostics(
        "static prototype method",
        "class C { static prototype() {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 17,
            .end = 26,
            .code = 0,
            .message = "Classes may not have a static property named 'prototype'",
        }},
    );

    var tree = try parser.parse(
        testing.allocator,
        "with ({}) { class C { static prototype() {} } }\n",
        .{ .lang = .ts },
    );
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    // 只剩 with 自己那两条
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);
    try testing.expect(std.mem.endsWith(
        u8,
        tree.diagnostics.items[0].message,
        "not allowed in strict mode.",
    ));
    try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[1].code);

    var class_node: ast.NodeIndex = .null;
    var index: u32 = 0;
    while (index < tree.nodes.len) : (index += 1) {
        const node: ast.NodeIndex = @fromBackingInt(index);
        if (std.meta.activeTag(tree.data(node)) == .class) class_node = node;
    }
    try testing.expect(class_node != .null);
    const members = tree.extra(tree.data(tree.data(class_node).class.body).class_body.body);
    try testing.expectEqual(@as(usize, 1), members.len);
    const method = tree.data(members[0]).method_definition;
    try testing.expect(method.static);
    const key_span = tree.span(method.key);
    try testing.expectEqual(@as(u32, 29), key_span.start);
    try testing.expectEqual(@as(u32, 38), key_span.end);
    try testing.expectEqualStrings("prototype", tree.source[key_span.start..key_span.end]);
}

// 同一个 body 里按名字分流：字符串名字的 constructor 字段沉默（binder 的 TS18006），
// 裸标识符照报（tsc 那边是 parse 错误）——闸门确实走到了判定点，不是整体静音。
test "the with body still reports a constructor field spelled as an identifier" {
    try expectCheckedDiagnostics(
        "identifier constructor field beside a string one",
        "with ({}) { class C { static constructor = 1; \"constructor\" = 2 } }\n",
        .{ .lang = .ts },
        &.{
            .{
                .start = 29,
                .end = 40,
                .code = 0,
                .message = "Classes may not have a static field named 'constructor'",
            },
            .{
                .start = 0,
                .end = 67,
                .code = 0,
                .message = "'with' statements are not allowed in strict mode.",
            },
            .{
                .start = 0,
                .end = 67,
                .code = 2410,
                .message = with_not_supported,
            },
        },
    );
}

// 正例：同一条规则搬到 with body 之外照报——同一批判定，差别只在容器
test "the class member rules outside the with body" {
    const cases = [_]struct { label: []const u8, source: []const u8, expect: []const Diag }{
        .{
            .label = "ambient field initializer",
            .source = "declare class C { p: number = 1 }\n",
            .expect = &.{.{
                .start = 30,
                .end = 31,
                .code = 1039,
                .message = "Initializers are not allowed in ambient contexts.",
            }},
        },
        .{
            .label = "ambient const-like field",
            .source = "declare class C { readonly p = foo() }\n",
            .expect = &.{.{
                .start = 31,
                .end = 36,
                .code = 1254,
                .message = "A 'const' initializer in an ambient context must be a string or" ++
                    " numeric literal or literal enum reference.",
            }},
        },
        .{
            .label = "ambient method implementation",
            .source = "declare class C { m() {} }\n",
            .expect = &.{.{
                .start = 22,
                .end = 23,
                .code = 1183,
                .message = "An implementation cannot be declared in ambient contexts.",
            }},
        },
        .{
            .label = "ambient accessor implementation",
            .source = "declare class C { get x() { return 1 } }\n",
            .expect = &.{.{
                .start = 26,
                .end = 27,
                .code = 1183,
                .message = "An implementation cannot be declared in ambient contexts.",
            }},
        },
        .{
            .label = "ambient parameter property",
            .source = "declare class C { constructor(private x: number); }\n",
            .expect = &.{.{
                .start = 30,
                .end = 47,
                .code = 0,
                .message = "A parameter property is only allowed in a constructor implementation.",
            }},
        },
        .{
            .label = "abstract method implementation",
            .source = "abstract class C { abstract m() {} }\n",
            .expect = &.{.{
                .start = 32,
                .end = 34,
                .code = 0,
                .message = "Method 'm' cannot have an implementation because it is marked abstract.",
            }},
        },
        .{
            .label = "abstract accessor implementation",
            .source = "abstract class C { abstract get x() { return 1 } }\n",
            .expect = &.{.{
                .start = 36,
                .end = 48,
                .code = 0,
                .message = "An abstract accessor cannot have an implementation.",
            }},
        },
        .{
            .label = "abstract field initializer",
            .source = "abstract class C { abstract p = 1 }\n",
            .expect = &.{.{
                .start = 32,
                .end = 33,
                .code = 0,
                .message = "Property 'p' cannot have an initializer because it is marked abstract.",
            }},
        },
        .{
            .label = "constructor type parameters",
            .source = "class C { constructor<T>() {} }\n",
            .expect = &.{.{
                .start = 21,
                .end = 24,
                .code = 0,
                .message = "Type parameters cannot appear on a constructor declaration.",
            }},
        },
        .{
            .label = "accessor modifier on a method",
            .source = "class C { accessor m() {} }\n",
            .expect = &.{.{
                .start = 20,
                .end = 21,
                .code = 0,
                .message = "'accessor' modifier can only appear on a property declaration.",
            }},
        },
        .{
            .label = "declare modifier on a method",
            .source = "class C { declare m() {} }\n",
            .expect = &.{
                .{
                    .start = 10,
                    .end = 17,
                    .code = 0,
                    .message = "'declare' modifier cannot appear on class elements of this kind.",
                },
                .{
                    .start = 22,
                    .end = 23,
                    .code = 1183,
                    .message = "An implementation cannot be declared in ambient contexts.",
                },
            },
        },
        .{
            .label = "readonly modifier on a method",
            .source = "class C { readonly m() {} }\n",
            .expect = &.{.{
                .start = 19,
                .end = 20,
                .code = 0,
                .message = "'readonly' modifier can only appear on a property declaration or" ++
                    " index signature.",
            }},
        },
        .{
            .label = "abstract modifier on a constructor",
            .source = "class C { abstract constructor() {} }\n",
            .expect = &.{.{
                .start = 19,
                .end = 30,
                .code = 0,
                .message = "'abstract' modifier cannot appear on a constructor declaration",
            }},
        },
        .{
            .label = "async modifier on a constructor",
            .source = "class C { async constructor() {} }\n",
            .expect = &.{.{
                .start = 16,
                .end = 27,
                .code = 0,
                .message = "'async' modifier cannot appear on a constructor declaration.",
            }},
        },
        .{
            .label = "generator constructor",
            .source = "class C { *constructor() {} }\n",
            .expect = &.{.{
                .start = 11,
                .end = 22,
                .code = 0,
                .message = "Class constructor may not be a generator.",
            }},
        },
        .{
            .label = "accessor constructor",
            .source = "class C { get constructor() {} }\n",
            .expect = &.{.{
                .start = 14,
                .end = 25,
                .code = 0,
                .message = "Class constructor may not be an accessor.",
            }},
        },
        .{
            .label = "static prototype field",
            .source = "class C { static prototype }\n",
            .expect = &.{.{
                .start = 17,
                .end = 26,
                .code = 0,
                .message = "Classes may not have a static property named 'prototype'",
            }},
        },
        .{
            .label = "static prototype method",
            .source = "class C { static prototype() {} }\n",
            .expect = &.{.{
                .start = 17,
                .end = 26,
                .code = 0,
                .message = "Classes may not have a static property named 'prototype'",
            }},
        },
        .{
            .label = "index signature modifiers",
            .source = "class C { declare public [x: string]: any }\n",
            .expect = &.{.{
                .start = 10,
                .end = 26,
                .code = 0,
                .message = "Index signatures only accept 'readonly', 'static', and accessibility" ++
                    " modifiers",
            }},
        },
        .{
            .label = "decorator on an index signature",
            .source = "class C { @dec [x: string]: any }\n",
            .expect = &.{.{
                .start = 10,
                .end = 14,
                .code = 0,
                .message = "Decorators cannot be applied to index signatures",
            }},
        },
        .{
            .label = "decorator on a static block",
            .source = "class C { @dec static {} }\n",
            .expect = &.{.{
                .start = 10,
                .end = 14,
                .code = 0,
                .message = "Decorators cannot be applied to static blocks",
            }},
        },
        .{
            .label = "definite assignment with an initializer",
            .source = "class C { p! = 1 }\n",
            .expect = &.{.{
                .start = 10,
                .end = 11,
                .code = 0,
                .message = "Declarations with initializers cannot also have definite assignment" ++
                    " assertions.",
            }},
        },
        .{
            .label = "definite assignment without a type annotation",
            .source = "class C { p! }\n",
            .expect = &.{.{
                .start = 10,
                .end = 11,
                .code = 0,
                .message = "Declarations with definite assignment assertions must also have type" ++
                    " annotations.",
            }},
        },
        .{
            .label = "class without a name",
            .source = "class {}\n",
            .expect = &.{.{
                .start = 0,
                .end = 5,
                .code = 1211,
                .message = "A class declaration without the 'default' modifier must have a name.",
            }},
        },
        .{
            .label = "class without a name before a heritage clause",
            .source = "class extends B {}\n",
            .expect = &.{.{
                .start = 0,
                .end = 5,
                .code = 1211,
                .message = "A class declaration without the 'default' modifier must have a name.",
            }},
        },
        .{
            .label = "string named constructor field",
            .source = "class C { \"constructor\" = 1 }\n",
            .expect = &.{.{
                .start = 10,
                .end = 23,
                .code = 0,
                .message = "Classes may not have a field named 'constructor'.",
            }},
        },
        .{
            .label = "optional string named constructor field",
            .source = "class C { \"constructor\"?: number }\n",
            .expect = &.{.{
                .start = 10,
                .end = 23,
                .code = 0,
                .message = "Classes may not have a field named 'constructor'.",
            }},
        },
        .{
            .label = "static string named constructor field",
            .source = "class C { static \"constructor\" = 1 }\n",
            .expect = &.{.{
                .start = 17,
                .end = 30,
                .code = 0,
                .message = "Classes may not have a static field named 'constructor'",
            }},
        },
        // 容器不是 with：block 与函数体里的同一写法照报（位置规则与初值规则都在）
        .{
            .label = "ambient field in a block",
            .source = "{ declare class C { p = 1 } }\n",
            .expect = &.{
                .{
                    .start = 2,
                    .end = 9,
                    .code = 1184,
                    .message = "Modifiers cannot appear here.",
                },
                .{
                    .start = 24,
                    .end = 25,
                    .code = 1039,
                    .message = "Initializers are not allowed in ambient contexts.",
                },
            },
        },
        .{
            .label = "ambient field in a function body",
            .source = "function f() { declare class C { p = 1 } }\n",
            .expect = &.{
                .{
                    .start = 15,
                    .end = 22,
                    .code = 1184,
                    .message = "Modifiers cannot appear here.",
                },
                .{
                    .start = 37,
                    .end = 38,
                    .code = 1039,
                    .message = "Initializers are not allowed in ambient contexts.",
                },
            },
        },
        // tsc 的成员检查先跑修饰符（`checkGrammarModifiers`），它一失败就不再跑字段
        // 自己那几条（`checkGrammarProperty`：字段名 TS18006、ambient 初值 TS1039）。
        // 下面两条与上面「string named constructor field」「ambient field initializer」
        // 同源，差别只在 `async`：同一份输入里同一个类还各留了一条不带 `async` 的成员，
        // 那一条照报 —— 沉默来自这条次序，不是整条规则没跑
        .{
            .label = "an async string named constructor field",
            .source = "class C { async \"constructor\"; \"constructor\" = 1 }\n",
            .expect = &.{
                .{
                    .start = 10,
                    .end = 15,
                    .code = 1042,
                    .message = "'async' modifier cannot be used here.",
                },
                .{
                    .start = 31,
                    .end = 44,
                    .code = 0,
                    .message = "Classes may not have a field named 'constructor'.",
                },
            },
        },
        .{
            .label = "an async field initializer in an ambient module",
            .source = "declare module 'm' { class C { async f = 0; g = 1; } }\n",
            .expect = &.{.{
                .start = 48,
                .end = 49,
                .code = 1039,
                .message = "Initializers are not allowed in ambient contexts.",
            }},
        },
        .{
            .label = "an async field initializer in a declared class",
            .source = "declare class C { async f = 0; g = 1 }\n",
            .expect = &.{.{
                .start = 35,
                .end = 36,
                .code = 1039,
                .message = "Initializers are not allowed in ambient contexts.",
            }},
        },
        // heritage 子句的 checker 语法检查：尾逗号锚在逗号上、空子句锚在关键字之后
        .{
            .label = "trailing comma in an implements clause",
            .source = "class C implements I, {}\n",
            .expect = &.{.{
                .start = 20,
                .end = 21,
                .code = 1009,
                .message = "Trailing comma not allowed.",
            }},
        },
        .{
            .label = "empty implements clause",
            .source = "class C implements extends B {}\n",
            .expect = &.{
                .{
                    .start = 18,
                    .end = 18,
                    .code = 1097,
                    .message = "'implements' list cannot be empty.",
                },
                .{
                    .start = 19,
                    .end = 26,
                    .code = 1173,
                    .message = "'extends' clause must precede 'implements' clause.",
                },
            },
        },
        .{
            .label = "trailing comma in an interface heritage clause",
            .source = "interface I extends A, {}\n",
            .expect = &.{.{
                .start = 21,
                .end = 22,
                .code = 1009,
                .message = "Trailing comma not allowed.",
            }},
        },
        // 负例：`with` 的 body 里 checker 不跑，同一条尾逗号一条都不报（上面几条是同一道
        // 闸门的正向一侧）
        .{
            .label = "trailing comma in a with body",
            .source = "with ({}) { class C implements I, {} }\n",
            .expect = &.{},
        },
        // 负例：文件里有解析期错误时 tsc 的语法检查整批让位，尾逗号也跟着沉默
        .{
            .label = "trailing comma after a broken statement",
            .source = "class D { m(;) {} } class E implements I, {}\n",
            .expect = &.{.{
                .start = 12,
                .end = 13,
                .code = 0,
                .message = "Expected an identifier or a destructuring pattern, but found ';'",
            }},
        },
        // 空 extends 列表：tsc 照样建一条空子句报 TS1097，`{}` 留给类体
        .{
            .label = "empty extends list",
            .source = "class D extends {}\n",
            .expect = &.{.{
                .start = 15,
                .end = 15,
                .code = 1097,
                .message = "'extends' list cannot be empty.",
            }},
        },
        // 负例：`{}` 后面就是类体时它是尾逗号，不是第二个父类（上面那条判据的另一侧）
        .{
            .label = "trailing comma instead of a second super class",
            .source = "class C extends A, {}\n",
            .expect = &.{.{
                .start = 17,
                .end = 18,
                .code = 1009,
                .message = "Trailing comma not allowed.",
            }},
        },
        // 正例：`{}` 后面还跟着子句项时它是列表项，TS1174 锚在它上面
        .{
            .label = "object literal as a second super class",
            .source = "class C extends A, {}, B {}\n",
            .expect = &.{.{
                .start = 19,
                .end = 20,
                .code = 1174,
                .message = "Classes can only extend a single class.",
            }},
        },
        // 负例：子句顺序错之后 tsc 返回，后面子句的尾逗号不再报
        .{
            .label = "trailing comma after a repeated extends clause",
            .source = "class C extends A extends B implements I, {}\n",
            .expect = &.{.{
                .start = 18,
                .end = 25,
                .code = 1172,
                .message = "'extends' clause already seen.",
            }},
        },
        // `extends` 的元素位是表达式：`/` 与 `/=` 从运算符标记直接起正则（tsc 的
        // syntactic 为空，只在 checker 里报 TS2507）。负例的节点证据见循环之后
        .{
            .label = "a regular expression super class",
            .source = "class C extends /x/ {}\n",
            .expect = &.{},
        },
        .{
            .label = "a slash assign regular expression super class",
            .source = "class C extends /=/ {}\n",
            .expect = &.{},
        },
        // `async x;` 是 checker 的 grammar 规则，不是解析错误：同一条 heritage 规则照报
        .{
            .label = "an async modifier on a field",
            .source = "class C extends A, B { async x; }\n",
            .expect = &.{
                .{
                    .start = 19,
                    .end = 20,
                    .code = 1174,
                    .message = "Classes can only extend a single class.",
                },
                .{
                    .start = 23,
                    .end = 28,
                    .code = 1042,
                    .message = "'async' modifier cannot be used here.",
                },
            },
        },
        // 负例：文件里有解析错误时 tsc 让位，上面那两条都不报 —— 证明 1042 走到了判定
        // 而不是碰巧沉默（成对的两条）
        .{
            .label = "an async modifier on a field yields to a parse error",
            .source = "class C extends A, B { async x; }\nconst malformed = ;\n",
            .expect = &.{.{
                .start = 52,
                .end = 53,
                .code = 0,
                .message = "Expected an expression, but found ';'",
            }},
        },
        // `*x;` 不是同一回事：tsc 读到名字后要 `(`（parse 级 TS1005），这里照旧报解析错误
        .{
            .label = "a generator modifier without parameters",
            .source = "class C { *x; }\n",
            .expect = &.{.{
                .start = 12,
                .end = 13,
                .code = 0,
                .message = "Expected '(' to start the method parameters, but found ';'",
            }},
        },
    };
    for (cases) |case| {
        try expectDiagnostics(case.label, case.source, .{ .lang = .ts }, case.expect);
    }

    // 正则进的是表达式位：`.regexp_literal` 成为类的 super class，没有留在标记流里
    // （否则下面这份输入会多出「Expected '{' to start the class body」那一条）。
    // `.js` 与 `.ts` 同形：tsc 的 parser 不看文件语言
    for ([_]ast.Lang{ .ts, .js }) |lang| {
        var tree = try parser.parse(testing.allocator, "class C extends /x/ {}\n", .{ .lang = lang });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .regexp_literal));
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .class));
    }

    // 正则那个类不再打开让位闸门：前面那个类合法的 TS1174 照报（`.js` 侧同一条）
    try expectDiagnostics(
        "a regular expression super class keeps an earlier heritage rule",
        "class A extends B, C {}\nclass D extends /x/ {}\n",
        .{ .lang = .js },
        &.{.{
            .start = 19,
            .end = 20,
            .code = 1174,
            .message = "Classes can only extend a single class.",
        }},
    );
}

// parse 级的那几条在 with body 里照报：tsc 的 parser 照样解析整个 body
test "the with body keeps the class parse errors" {
    try expectCheckedDiagnostics(
        "private constructor name",
        "with ({}) { class C { #constructor } }\n",
        .{ .lang = .ts },
        &.{
            .{
                .start = 22,
                .end = 34,
                .code = 0,
                .message = "Classes may not have a private member named '#constructor'",
            },
            .{
                .start = 0,
                .end = 38,
                .code = 0,
                .message = "'with' statements are not allowed in strict mode.",
            },
            .{
                .start = 0,
                .end = 38,
                .code = 2410,
                .message = with_not_supported,
            },
        },
    );
    try expectCheckedDiagnostics(
        "definite assignment assertion on a method",
        "with ({}) { class C { m!() {} } }\n",
        .{ .lang = .ts },
        &.{
            .{
                .start = 22,
                .end = 23,
                .code = 0,
                .message = "A method cannot have a definite assignment assertion",
            },
            .{
                .start = 0,
                .end = 33,
                .code = 0,
                .message = "'with' statements are not allowed in strict mode.",
            },
            .{
                .start = 0,
                .end = 33,
                .code = 2410,
                .message = with_not_supported,
            },
        },
    );
    try expectCheckedDiagnostics(
        "static constructor field",
        "with ({}) { class C { static constructor = 1 } }\n",
        .{ .lang = .ts },
        &.{
            .{
                .start = 29,
                .end = 40,
                .code = 0,
                .message = "Classes may not have a static field named 'constructor'",
            },
            .{
                .start = 0,
                .end = 48,
                .code = 0,
                .message = "'with' statements are not allowed in strict mode.",
            },
            .{
                .start = 0,
                .end = 48,
                .code = 2410,
                .message = with_not_supported,
            },
        },
    );
}

// JS 文件里同一套判定，只有 parse 级的 TS8009 / TS8010 留在 body 里
test "the with body drops the class member rules in a javascript file" {
    const cases = [_][]const u8{
        "with ({}) { class C { *constructor() {} } }\n",
        "with ({}) { class C { get constructor() { return 1 } } }\n",
        "with ({}) { class C { async constructor() {} } }\n",
    };
    for (cases) |source| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .js });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        try testing.expect(std.mem.endsWith(
            u8,
            tree.diagnostics.items[0].message,
            "not allowed in strict mode.",
        ));
    }
    try expectDiagnostics(
        "generator constructor outside the with body",
        "class C { *constructor() {} }\n",
        .{ .lang = .js },
        &.{.{
            .start = 11,
            .end = 22,
            .code = 0,
            .message = "Class constructor may not be a generator.",
        }},
    );
    try expectCheckedDiagnostics(
        "js declaration in the with body",
        "with ({}) { declare class C { p: number = 1 } }\n",
        .{ .lang = .js },
        &.{
            .{
                .start = 12,
                .end = 19,
                .code = 8009,
                .message = "The 'declare' modifier can only be used in TypeScript files.",
            },
            .{
                .start = 33,
                .end = 39,
                .code = 8010,
                .message = "Type annotations can only be used in TypeScript files.",
            },
            .{
                .start = 0,
                .end = 47,
                .code = 0,
                .message = "'with' statements are not allowed in strict mode.",
            },
        },
    );
}

// 确定赋值断言住在 class 字段与变量声明共用的 helper 里：`with` 的 body 里 tsc 的
// binder 不跑，两处一起沉默，只剩 with 自己那条。
test "the with body drops the definite assignment rules" {
    const cases = [_][]const u8{
        "with ({}) { class C { p!: number } }\n",
        "with ({}) { class C { p! = 1 } }\n",
        "with ({}) { class C { p! } }\n",
        "with ({}) { let x!: number; }\n",
        "with ({}) { let y! = 1; }\n",
        "with ({}) { let z!; }\n",
        // 一条声明里的多个 declarator 各报各的，闸门对整条都生效
        "with ({}) { let a!: number, b! = 1, c!; }\n",
        // namespace 在 body 里也是同一个语境
        "with ({}) { namespace N { class C { p! = 1 } let x!; } }\n",
    };
    for (cases) |source| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
        // `with` 自己那两条：TS1101 与 TS2410，body 里的规则一条都没进来
        try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
        try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);
        try testing.expect(std.mem.endsWith(
            u8,
            tree.diagnostics.items[0].message,
            "not allowed in strict mode.",
        ));
        try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[1].code);
        try testing.expectEqualStrings(with_not_supported, tree.diagnostics.items[1].message);
    }

    // 嵌套 with：里层也是同一个 body 语境
    var nested = try parser.parse(
        testing.allocator,
        "with (a) { with (b) { class C { p! = 1 } let x!; } }\n",
        .{ .lang = .ts },
    );
    defer nested.deinit();
    _ = try parser.semantic.analyze(&nested, .{ .check = true });
    // 外层 with 两条（TS1101 + TS2410），内层在自己的 body 里只剩 TS1101
    try testing.expectEqual(@as(usize, 3), nested.diagnostics.items.len);
    for (nested.diagnostics.items, [_]u16{ 0, 2410, 0 }) |diagnostic, expected| {
        try testing.expectEqual(expected, diagnostic.code);
        if (expected != 0) continue;
        try testing.expect(std.mem.endsWith(u8, diagnostic.message, "not allowed in strict mode."));
    }
}

// 沉默来自 helper 里的闸门：body 里的字段与 declarator 照常建树，definite、注解与
// 初值都在，说明解析走到了 helper 里的报告点之后，而不是中途放弃或提前返回。
test "the with body still builds the declarators it silences" {
    var tree = try parser.parse(
        testing.allocator,
        "with ({}) { class C { p!: number; q! = 1 } let x!: number; let y! = 1; }\n",
        .{ .lang = .ts },
    );
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expect(std.mem.endsWith(
        u8,
        tree.diagnostics.items[0].message,
        "not allowed in strict mode.",
    ));
    try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[1].code);

    var class_members: usize = 0;
    var definite_declarators: usize = 0;
    var annotated_declarators: usize = 0;
    var initialized_declarators: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const node: ast.NodeIndex = @fromBackingInt(i);
        switch (tree.data(node)) {
            .class => |class| {
                const members = tree.extra(tree.data(class.body).class_body.body);
                try testing.expectEqual(@as(usize, 2), members.len);
                const annotated = tree.data(members[0]).property_definition;
                try testing.expect(annotated.definite);
                try testing.expect(annotated.type_annotation != .null);
                try testing.expect(annotated.value == .null);
                const initialized = tree.data(members[1]).property_definition;
                try testing.expect(initialized.definite);
                try testing.expect(initialized.type_annotation == .null);
                try testing.expect(initialized.value != .null);
                class_members += members.len;
            },
            .variable_declarator => |declarator| {
                if (!declarator.definite) continue;
                definite_declarators += 1;
                if (tree.data(declarator.id).binding_identifier.type_annotation != .null) {
                    annotated_declarators += 1;
                }
                if (declarator.init != .null) initialized_declarators += 1;
            },
            else => {},
        }
    }
    try testing.expectEqual(@as(usize, 2), class_members);
    try testing.expectEqual(@as(usize, 2), definite_declarators);
    try testing.expectEqual(@as(usize, 1), annotated_declarators);
    try testing.expectEqual(@as(usize, 1), initialized_declarators);
}

// 正例：同一条 helper 在 with body 之外照报，class 字段与变量走的是同一条判定
test "the definite assignment rules outside the with body" {
    try expectDiagnostics(
        "field with an initializer",
        "class C { p! = 1 }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 10,
            .end = 11,
            .code = 0,
            .message = "Declarations with initializers cannot also have definite assignment" ++
                " assertions.",
        }},
    );
    try expectDiagnostics(
        "field without a type annotation",
        "class C { p! }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 10,
            .end = 11,
            .code = 0,
            .message = "Declarations with definite assignment assertions must also have type" ++
                " annotations.",
        }},
    );
    try expectDiagnostics(
        "variable with an initializer",
        "let y! = 1;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 4,
            .end = 5,
            .code = 0,
            .message = "Declarations with initializers cannot also have definite assignment" ++
                " assertions.",
        }},
    );
    try expectDiagnostics(
        "variable without a type annotation",
        "let z!;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 4,
            .end = 5,
            .code = 0,
            .message = "Declarations with definite assignment assertions must also have type" ++
                " annotations.",
        }},
    );
    // 函数体与 block 不是 with：容器换了，判定不变
    try expectDiagnostics(
        "field in a function body",
        "function f() { class C { p! = 1 } }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 25,
            .end = 26,
            .code = 0,
            .message = "Declarations with initializers cannot also have definite assignment" ++
                " assertions.",
        }},
    );
}

// 访问器的参数个数也住在 class 与对象字面量共用的 helper 里：`with` 的 body 里
// 一侧沉默，另一侧不再连带掉成员，两边行为一致。
test "the with body drops the accessor arity rules" {
    const cases = [_][]const u8{
        "with ({}) { class C { get a(x: number) { return 1 } } }\n",
        "with ({}) { class C { set b() {} } }\n",
        "with ({}) { class C { set c(x: number, y: number) {} } }\n",
        "with ({}) { const o = { get a(x: number) { return 1 } }; }\n",
        "with ({}) { const o = { set b() {} }; }\n",
        "with ({}) { const o = { set c(x: number, y: number) {} }; }\n",
    };
    for (cases) |source| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
        // `with` 自己那两条：TS1101 与 TS2410，body 里的规则一条都没进来
        try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
        try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);
        try testing.expect(std.mem.endsWith(
            u8,
            tree.diagnostics.items[0].message,
            "not allowed in strict mode.",
        ));
        try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[1].code);
        try testing.expectEqualStrings(with_not_supported, tree.diagnostics.items[1].message);
    }
}

// 沉默来自 helper 里的闸门：对象字面量的成员照常建树（否则解析会连成员一起丢掉并
// 补一条 parse 错误），class 侧的形参、返回类型与函数体也都在。
test "the with body still builds the accessors it silences" {
    var tree = try parser.parse(
        testing.allocator,
        "with ({}) { class C { get a(v: number): number { return v } }" ++
            " const o = { get b(v: number) { return v }, set c() {} }; }\n",
        .{ .lang = .ts },
    );
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expect(std.mem.endsWith(
        u8,
        tree.diagnostics.items[0].message,
        "not allowed in strict mode.",
    ));
    try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[1].code);

    var class_accessors: usize = 0;
    var object_accessors: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const node: ast.NodeIndex = @fromBackingInt(i);
        switch (tree.data(node)) {
            .class => |class| {
                const members = tree.extra(tree.data(class.body).class_body.body);
                try testing.expectEqual(@as(usize, 1), members.len);
                const member = tree.data(members[0]).method_definition;
                try testing.expectEqual(ast.MethodDefinitionKind.get, member.kind);
                const function = tree.data(member.value).function;
                try testing.expect(function.return_type != .null);
                try testing.expect(function.body != .null);
                try testing.expectEqual(
                    @as(usize, 1),
                    tree.data(function.params).formal_parameters.items.len,
                );
                class_accessors += 1;
            },
            .object_property => |property| {
                const function = tree.data(property.value).function;
                try testing.expect(function.body != .null);
                const params = tree.data(function.params).formal_parameters;
                if (property.kind == .get) {
                    try testing.expectEqual(@as(usize, 1), params.items.len);
                } else {
                    try testing.expectEqual(@as(usize, 0), params.items.len);
                }
                object_accessors += 1;
            },
            else => {},
        }
    }
    try testing.expectEqual(@as(usize, 1), class_accessors);
    try testing.expectEqual(@as(usize, 2), object_accessors);
}

// 正例：同一条 helper 在 with body 之外照报，class 与对象字面量一致
test "the accessor arity rules outside the with body" {
    try expectDiagnostics(
        "class get accessor with a parameter",
        "class C { get a(x: number) { return 1 } }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 15,
            .end = 26,
            .code = 0,
            .message = "A 'get' accessor cannot have parameters.",
        }},
    );
    try expectDiagnostics(
        "class set accessor without a parameter",
        "class C { set b() {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 15,
            .end = 17,
            .code = 0,
            .message = "A 'set' accessor must have exactly one parameter.",
        }},
    );
    try expectDiagnostics(
        "class set accessor with two parameters",
        "class C { set b(x: number, y: number) {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 15,
            .end = 37,
            .code = 0,
            .message = "A 'set' accessor must have exactly one parameter.",
        }},
    );
    try expectDiagnostics(
        "object literal get accessor with a parameter",
        "const o = { get a(x: number) { return 1 } };\n",
        .{ .lang = .ts },
        &.{.{
            .start = 17,
            .end = 28,
            .code = 0,
            .message = "A 'get' accessor cannot have parameters.",
        }},
    );
    try expectDiagnostics(
        "object literal set accessor without a parameter",
        "const o = { set b() {} };\n",
        .{ .lang = .ts },
        &.{.{
            .start = 17,
            .end = 19,
            .code = 0,
            .message = "A 'set' accessor must have exactly one parameter.",
        }},
    );
    // 容器不是 with：函数体里的同一写法照报
    try expectDiagnostics(
        "class accessor in a function body",
        "function f() { class C { get a(x: number) { return 1 } } }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 30,
            .end = 41,
            .code = 0,
            .message = "A 'get' accessor cannot have parameters.",
        }},
    );
}

// JS 文件里同一条参数个数判定也只在 body 之外报（tsc 不分语言）
test "the with body drops the accessor arity rules in a javascript file" {
    const cases = [_][]const u8{
        "with ({}) { class C { get a(x) { return 1 } } }\n",
        "with ({}) { class C { set b() {} } }\n",
        "with ({}) { const o = { get a(x) { return 1 } }; }\n",
        "with ({}) { const o = { set b() {} }; }\n",
    };
    for (cases) |source| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .js });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        try testing.expect(std.mem.endsWith(
            u8,
            tree.diagnostics.items[0].message,
            "not allowed in strict mode.",
        ));
    }

    try expectDiagnostics(
        "class set accessor without a parameter in a javascript file",
        "class C { set b() {} }\n",
        .{ .lang = .js },
        &.{.{
            .start = 15,
            .end = 17,
            .code = 0,
            .message = "A 'set' accessor must have exactly one parameter.",
        }},
    );
    try expectDiagnostics(
        "object literal get accessor with a parameter in a javascript file",
        "const o = { get a(x) { return 1 } };\n",
        .{ .lang = .js },
        &.{.{
            .start = 17,
            .end = 20,
            .code = 0,
            .message = "A 'get' accessor cannot have parameters.",
        }},
    );
}

// 修饰符诊断的查重不再回扫诊断表：同一形态重复 200 次时每条声明各报一条 TS1184，
// 既不漏也不互相压制；带 `declare` 的那条由解析声明体之前的判定报，这里只数一次。
// 末尾几例是文件级闸门：整份文件有一条解析错误时，tsc 那批 checker 语法规则整批让位，
// 解析错误在前在后都一样。
test "a batch of nested declarations reports one modifier error each" {
    var tree = try parser.parse(
        testing.allocator,
        helpers.repeat("{ declare class C {} }\n", 200),
        .{ .lang = .ts },
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 200), tree.diagnostics.items.len);
    var previous: u32 = 0;
    for (tree.diagnostics.items, 0..) |diagnostic, index| {
        try testing.expectEqual(@as(u16, 1184), diagnostic.code);
        try testing.expect(diagnostic.span.start > previous or index == 0);
        previous = diagnostic.span.start;
    }
    try testing.expectEqual(@as(usize, 200), countTag(&tree, .class));

    // 负例：同一批声明去掉 `declare` 后 `export` 那条路径照报 1184（每块另有 export 位置
    // 码），说明上面那批的沉默不是位置判定整体没跑
    var exported = try parser.parse(
        testing.allocator,
        helpers.repeat("{ export class C {} }\n", 200),
        .{ .lang = .ts },
    );
    defer exported.deinit();
    // tsc 的 TS1233 只给没有声明的 export：`export class` 只剩修饰符那条
    try testing.expectEqual(@as(usize, 200), exported.diagnostics.items.len);
    var modifier_errors: usize = 0;
    for (exported.diagnostics.items) |diagnostic| {
        if (diagnostic.code == 1184) modifier_errors += 1;
    }
    try testing.expectEqual(@as(usize, 200), modifier_errors);

    // 文件级闸门：tsc 的 checker 语法规则在整份文件读完才跑，只要有一条解析/词法错误，
    // 这批规则就整批让位 —— **后面**语句的解析错误同样压掉前面已经报过的语法规则。
    // 同一份输入去掉尾部那条解析错误后规则照报，沉默确实来自闸门而不是判定没跑到。
    try expectDiagnostics(
        "a later parse error drops the modifier rules",
        "{ declare class C {} }\nconst malformed = ;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 41,
            .end = 42,
            .code = 0,
            .message = "Expected an expression, but found ';'",
        }},
    );
    try expectDiagnostics(
        "the same block without a parse error keeps the modifier rule",
        "{ declare class C {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 2,
            .end = 9,
            .code = 1184,
            .message = "Modifiers cannot appear here.",
        }},
    );
    // 解析错误在前的形态：单点让位时代已经成立，文件级闸门要照样覆盖
    try expectDiagnostics(
        "an earlier parse error drops the modifier rules too",
        "const malformed = ;\n{ declare class C {} }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 18,
            .end = 19,
            .code = 0,
            .message = "Expected an expression, but found ';'",
        }},
    );
    // 复评原例：heritage 的 TS1172 与后面语句的解析错误同文件
    try expectDiagnostics(
        "a later parse error drops the heritage rules",
        "class A {} class B extends A extends A {}\nconst malformed = ;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 60,
            .end = 61,
            .code = 0,
            .message = "Expected an expression, but found ';'",
        }},
    );
    try expectDiagnostics(
        "the same heritage without a parse error keeps the rule",
        "class A {} class B extends A extends A {}\n",
        .{ .lang = .ts },
        &.{.{
            .start = 29,
            .end = 36,
            .code = 1172,
            .message = "'extends' clause already seen.",
        }},
    );

    // `.js` 的 TS1206 是 tsc 的 jsDiagnostic：它既不让位（下面这条），也不触发闸门。
    // 同一份输入在 TS 里是 checker 的 grammar 规则，有解析错误时让位（再下一条）。
    try expectDiagnostics(
        "a javascript decorator survives a later parse error",
        "@tag function f() {}\nconst malformed = ;\n",
        .{ .lang = .js },
        &.{
            .{ .start = 0, .end = 4, .code = 1206, .message = "Decorators are not valid here." },
            .{
                .start = 39,
                .end = 40,
                .code = 0,
                .message = "Expected an expression, but found ';'",
            },
        },
    );
    try expectDiagnostics(
        "a typescript decorator yields to a later parse error",
        "@tag function f() {}\nconst malformed = ;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 39,
            .end = 40,
            .code = 0,
            .message = "Expected an expression, but found ';'",
        }},
    );

    // TS1260 是直接报的解析错误（不经 reportExpected）：它自己要触发闸门。
    // 上面那条 declare 变量没有解析错误时照报 TS1039，下面这份文件里让位。
    try expectDiagnostics(
        "an escaped keyword triggers the file gate",
        "v\\u0061r x = 1;\ndeclare var y = 1;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 0,
            .end = 8,
            .code = 0,
            .message = "Keywords cannot contain escape characters.",
        }},
    );
    try expectDiagnostics(
        "the same ambient initializer without a parse error reports",
        "declare var y = 1;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 16,
            .end = 17,
            .code = 1039,
            .message = "Initializers are not allowed in ambient contexts.",
        }},
    );

    // 空 extends 列表那条也是 checker 的 grammar 规则：有解析错误时让位，没有时照报。
    // 两条成对，证明闸门确实走到了这个发射点而不是碰巧沉默。
    try expectDiagnostics(
        "an empty extends list yields to a parse error",
        "class D extends {}\nconst malformed = ;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 37,
            .end = 38,
            .code = 0,
            .message = "Expected an expression, but found ';'",
        }},
    );
    try expectDiagnostics(
        "the same empty extends list without a parse error reports",
        "class D extends {}\n",
        .{ .lang = .ts },
        &.{.{
            .start = 15,
            .end = 15,
            .code = 1097,
            .message = "'extends' list cannot be empty.",
        }},
    );
    // 复核实测少压的三条：tsc 在文件有解析错误时让位，旧表里没有这几个码。
    try expectCheckedDiagnostics(
        "an augmentation export yields to a parse error",
        "export {};\ndeclare global { export {}; }\nconst malformed = ;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 59,
            .end = 60,
            .code = 0,
            .message = "Expected an expression, but found ';'",
        }},
    );
    try expectCheckedDiagnostics(
        "the same augmentation export without a parse error reports",
        "export {};\ndeclare global { export {}; }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 28,
            .end = 34,
            .code = 2666,
            .message = "Exports and export assignments are not permitted in module augmentations.",
        }},
    );
    try expectDiagnostics(
        "a block default export yields to a parse error",
        "{ export default 7; }\nconst malformed = ;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 40,
            .end = 41,
            .code = 0,
            .message = "Expected an expression, but found ';'",
        }},
    );
    try expectDiagnostics(
        "the same block default export without a parse error reports",
        "{ export default 7; }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 2,
            .end = 8,
            .code = 1258,
            .message = "A default export must be at the top level of a file or module declaration.",
        }},
    );
    try expectDiagnostics(
        "a block export assignment yields to a parse error",
        "{ export = X; }\nconst malformed = ;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 34,
            .end = 35,
            .code = 0,
            .message = "Expected an expression, but found ';'",
        }},
    );
    try expectDiagnostics(
        "the same block export assignment without a parse error reports",
        "{ export = X; }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 2,
            .end = 8,
            .code = 1231,
            .message = "An export assignment must be at the top level of a file or module declaration.",
        }},
    );

    // 无公开码的 grammar 规则（TS5086 / JS 的 TS17012）靠发射点标记识别：码仍是 0，
    // 闸门照样要压掉它们，且同一条规则在没有解析错误时照报。
    try expectDiagnostics(
        "a code zero tuple grammar rule yields to a parse error",
        "type T = [a: string?];\nconst malformed = ;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 41,
            .end = 42,
            .code = 0,
            .message = "Expected an expression, but found ';'",
        }},
    );
    try expectDiagnostics(
        "the same code zero tuple grammar rule without a parse error reports",
        "type T = [a: string?];\n",
        .{ .lang = .ts },
        &.{.{
            .start = 13,
            .end = 20,
            .code = 0,
            .message = "A labeled tuple element is declared as optional with a question mark after" ++
                " the name and before the colon, rather than after the type.",
        }},
    );
    try expectDiagnostics(
        "a code zero javascript meta property rule yields to a parse error",
        "import.bad;\nconst malformed = ;\n",
        .{ .lang = .js },
        &.{.{
            .start = 30,
            .end = 31,
            .code = 0,
            .message = "Expected an expression, but found ';'",
        }},
    );
    try expectDiagnostics(
        "the same code zero meta property rule without a parse error reports",
        "import.bad;\n",
        .{ .lang = .js },
        &.{.{
            .start = 7,
            .end = 10,
            .code = 0,
            .message = "'bad' is not a valid meta-property for keyword 'import'",
        }},
    );
}

// `.js` 里每条语句只留一条「只有 TypeScript 才有」的码：同一条语句上的修饰符与位置
// 规则让位。查重不随文件里的诊断总数增长。
test "a batch of js declarations keeps one ts-only code each" {
    var tree = try parser.parse(
        testing.allocator,
        helpers.repeat("{ type A = 1; }\n", 100),
        .{ .lang = .js },
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 100), tree.diagnostics.items.len);
    for (tree.diagnostics.items) |diagnostic| {
        try testing.expectEqual(@as(u16, 8008), diagnostic.code);
    }
    try testing.expectEqual(@as(usize, 100), countTag(&tree, .ts_type_alias_declaration));

    // 负例：`.js` 里没有 TypeScript 专属形态时位置规则照报，闸门确实走到了判定点
    var plain = try parser.parse(
        testing.allocator,
        helpers.repeat("{ export class C {} }\n", 100),
        .{ .lang = .js },
    );
    defer plain.deinit();
    try testing.expectEqual(@as(usize, 100), plain.diagnostics.items.len);

    // TS8005：`.js` 的 implements 子句整段一条；同一份输入在 `.ts` 里沉默（负例）。
    // 它是 tsc 的 jsDiagnostic，不进 parseDiagnostics，所以不打开文件闸门 —— 同一个
    // 文件里前一个类合法的 TS1174 照报，这一条就是「闸门没被打开」的实证。
    try expectDiagnostics(
        "an implements clause in a javascript class",
        "class D implements I {}\n",
        .{ .lang = .js },
        &.{.{
            .start = 8,
            .end = 20,
            .code = 8005,
            .message = "'implements' clauses can only be used in TypeScript files.",
        }},
    );
    try expectDiagnostics(
        "the same implements clause in a typescript class",
        "class D implements I {}\n",
        .{ .lang = .ts },
        &.{},
    );
    try expectDiagnostics(
        "a javascript implements clause leaves the file gate closed",
        "class A extends X, Y {}\nclass B implements Z {}\n",
        .{ .lang = .js },
        &.{
            .{
                .start = 19,
                .end = 20,
                .code = 1174,
                .message = "Classes can only extend a single class.",
            },
            .{
                .start = 32,
                .end = 44,
                .code = 8005,
                .message = "'implements' clauses can only be used in TypeScript files.",
            },
        },
    );

    // `.js` 里 tsc 的子句先后规则只看 `extends`：重复 `implements`（TS1175）与
    // `extends` 错位（TS1173）一条都不报，两条 `implements` 各报一条 TS8005。
    // 下面四对同源：`.js` 沉默 / `.ts` 照报，证明沉默来自文件语言而不是判定没走到
    try expectDiagnostics(
        "a repeated implements clause in a javascript class",
        "class D implements I implements J {}\n",
        .{ .lang = .js },
        &.{
            .{
                .start = 8,
                .end = 20,
                .code = 8005,
                .message = "'implements' clauses can only be used in TypeScript files.",
            },
            .{
                .start = 21,
                .end = 33,
                .code = 8005,
                .message = "'implements' clauses can only be used in TypeScript files.",
            },
        },
    );
    try expectDiagnostics(
        "the same repeated implements clause in typescript",
        "class D implements I implements J {}\n",
        .{ .lang = .ts },
        &.{.{
            .start = 21,
            .end = 31,
            .code = 1175,
            .message = "'implements' clause already seen.",
        }},
    );
    try expectDiagnostics(
        "an extends clause after implements in a javascript class",
        "class C implements I extends B {}\n",
        .{ .lang = .js },
        &.{.{
            .start = 8,
            .end = 20,
            .code = 8005,
            .message = "'implements' clauses can only be used in TypeScript files.",
        }},
    );
    try expectDiagnostics(
        "the same misplaced extends clause in typescript",
        "class C implements I extends B {}\n",
        .{ .lang = .ts },
        &.{.{
            .start = 21,
            .end = 28,
            .code = 1173,
            .message = "'extends' clause must precede 'implements' clause.",
        }},
    );
    // `.js` 里那条错位的 `extends` 不报，但 tsc 的检查照样在它那里返回：它自己与它
    // 后面的子句都不再参与类级规则（TS1172 / TS1174 / TS1009 一条都不报）。`.ts` 侧
    // 同一份输入报 TS1173 就返回 —— 两边的停止点相同，只是那条诊断在 `.js` 不面世
    const stopped_heritage = [_]struct { label: []const u8, source: []const u8 }{
        .{
            .label = "two extends clauses after implements",
            .source = "class C implements I extends B extends D {}\n",
        },
        .{
            .label = "a second super class after implements",
            .source = "class C implements I extends B, D {}\n",
        },
        .{
            .label = "a trailing comma after implements",
            .source = "class C implements I extends B, {}\n",
        },
    };
    for (stopped_heritage) |case| {
        try expectDiagnostics(case.label, case.source, .{ .lang = .js }, &.{.{
            .start = 8,
            .end = 20,
            .code = 8005,
            .message = "'implements' clauses can only be used in TypeScript files.",
        }});
        try expectDiagnostics(case.label, case.source, .{ .lang = .ts }, &.{.{
            .start = 21,
            .end = 28,
            .code = 1173,
            .message = "'extends' clause must precede 'implements' clause.",
        }});
    }
    // 停下的位置在错位那条之后：前面已经成立的类级规则照报（`.js` 侧同一条）
    try expectDiagnostics(
        "a repeated extends clause after implements in a javascript class",
        "class C extends A implements I extends B {}\n",
        .{ .lang = .js },
        &.{
            .{
                .start = 18,
                .end = 30,
                .code = 8005,
                .message = "'implements' clauses can only be used in TypeScript files.",
            },
            .{
                .start = 31,
                .end = 38,
                .code = 1172,
                .message = "'extends' clause already seen.",
            },
        },
    );
    // 正例：重复的 `extends` 在 `.js` 里照报，上面那两条的沉默不是整批关掉
    try expectDiagnostics(
        "a repeated extends clause in a javascript class still reports",
        "class C extends A extends B {}\n",
        .{ .lang = .js },
        &.{.{
            .start = 18,
            .end = 25,
            .code = 1172,
            .message = "'extends' clause already seen.",
        }},
    );

    // `.js` 的 `declare class` 按 TS 子树解析，TS8005 仍按文件语言发
    try expectDiagnostics(
        "a declared class in a javascript file keeps the implements code",
        "declare class C implements I {}\n",
        .{ .lang = .js },
        &.{
            .{
                .start = 0,
                .end = 7,
                .code = 8009,
                .message = "The 'declare' modifier can only be used in TypeScript files.",
            },
            .{
                .start = 16,
                .end = 28,
                .code = 8005,
                .message = "'implements' clauses can only be used in TypeScript files.",
            },
        },
    );
    // `implements` 后面还是子句项时它是子句头，不是类名（`.ts` 侧同一份输入沉默，负例）
    try expectDiagnostics(
        "a default export class with an implements clause in javascript",
        "export default class implements I {}\n",
        .{ .lang = .js },
        &.{.{
            .start = 21,
            .end = 33,
            .code = 8005,
            .message = "'implements' clauses can only be used in TypeScript files.",
        }},
    );
    try expectDiagnostics(
        "the same default export class in typescript",
        "export default class implements I {}\n",
        .{ .lang = .ts },
        &.{},
    );

    // 没有 body 的成员在 `.js` 里是 TS8017（tsc 的 jsDiagnostic），不是解析错误：同一
    // 文件里前面那个类合法的 TS1174 照报。成对的两条：真有解析错误时它让位（再下一条）
    try expectDiagnostics(
        "a javascript method signature yields to nothing",
        "class C extends A, B { m(); }\n",
        .{ .lang = .js },
        &.{
            .{
                .start = 19,
                .end = 20,
                .code = 1174,
                .message = "Classes can only extend a single class.",
            },
            .{
                .start = 23,
                .end = 27,
                .code = 8017,
                .message = "Signature declarations can only be used in TypeScript files.",
            },
        },
    );
    try expectDiagnostics(
        "a javascript method signature keeps the code past a parse error",
        "class C { m(); }\nconst malformed = ;\n",
        .{ .lang = .js },
        &.{
            .{
                .start = 10,
                .end = 14,
                .code = 8017,
                .message = "Signature declarations can only be used in TypeScript files.",
            },
            .{
                .start = 35,
                .end = 36,
                .code = 0,
                .message = "Expected an expression, but found ';'",
            },
        },
    );
}

// 类里没有 body 的访问器：tsc 的 `checkGrammarAccessor` 只在能省 body 的地方放行
// （ambient 与 abstract 成员），其余报缺 `{`，锚在成员的最后一个字符上。它是 checker
// 的 grammar 规则，文件里有解析错误时让位；TS8017 是 jsDiagnostic，不让位。
// 每一对同源：上面那条报、下面那条沉默，差别只在能否省 body。
test "a class accessor without a body needs a body site" {
    try expectDiagnostics(
        "a javascript get accessor without a body",
        "class C { get x(); }\n",
        .{ .lang = .js },
        &.{
            .{
                .start = 10,
                .end = 18,
                .code = 8017,
                .message = "Signature declarations can only be used in TypeScript files.",
            },
            .{
                .start = 17,
                .end = 18,
                .code = 0,
                .message = "'{' expected.",
            },
        },
    );
    try expectDiagnostics(
        "a javascript set accessor without a body",
        "class C { set x(v); }\n",
        .{ .lang = .js },
        &.{
            .{
                .start = 10,
                .end = 19,
                .code = 8017,
                .message = "Signature declarations can only be used in TypeScript files.",
            },
            .{
                .start = 18,
                .end = 19,
                .code = 0,
                .message = "'{' expected.",
            },
        },
    );
    try expectDiagnostics(
        "a typescript get accessor without a body",
        "class C { get x(); }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 17,
            .end = 18,
            .code = 0,
            .message = "'{' expected.",
        }},
    );
    // 负例：解析错误让 TS8017 留下、让 `'{' expected.` 让位
    try expectDiagnostics(
        "a javascript accessor body site yields to a parse error",
        "class C { get x(); }\nconst malformed = ;\n",
        .{ .lang = .js },
        &.{
            .{
                .start = 10,
                .end = 18,
                .code = 8017,
                .message = "Signature declarations can only be used in TypeScript files.",
            },
            .{
                .start = 39,
                .end = 40,
                .code = 0,
                .message = "Expected an expression, but found ';'",
            },
        },
    );
    // 负例：能省 body 的两处 —— 声明里的类与 abstract 成员（`.js` 的 `declare class`
    // 也算声明，tsc 的 NodeFlagsAmbient 不看文件语言）
    try expectDiagnostics(
        "a declared javascript class keeps the accessor signature",
        "declare class C { get x(); }\n",
        .{ .lang = .js },
        &.{
            .{
                .start = 0,
                .end = 7,
                .code = 8009,
                .message = "The 'declare' modifier can only be used in TypeScript files.",
            },
            .{
                .start = 18,
                .end = 26,
                .code = 8017,
                .message = "Signature declarations can only be used in TypeScript files.",
            },
        },
    );
    try expectDiagnostics(
        "a declared typescript class keeps the accessor signature",
        "declare class C { get x(); }\n",
        .{ .lang = .ts },
        &.{},
    );
    try expectDiagnostics(
        "an abstract accessor keeps the signature",
        "abstract class C { abstract get x(); }\n",
        .{ .lang = .ts },
        &.{},
    );
    // 负例：修饰符先判错，body 那条不跑（同一份输入的 `get x();` 报，见上）
    try expectDiagnostics(
        "a readonly accessor reports the modifier instead",
        "class C { readonly get x(); }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 23,
            .end = 24,
            .code = 0,
            .message = "'readonly' modifier can only appear on a property declaration or" ++
                " index signature.",
        }},
    );

    // body 该报的那条不改树：访问器仍是成员，后面的成员照读
    var tree = try parser.parse(
        testing.allocator,
        "class C { get x(); m() {} }\n",
        .{ .lang = .ts },
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .method_definition));
}

// 修饰符先判错的字段照样进树：`async "constructor"` 只留 TS1042，成员本身不丢
test "an async string named constructor field keeps the member" {
    var tree = try parser.parse(
        testing.allocator,
        "class C { async \"constructor\" = 1; m() {} }\n",
        .{ .lang = .ts },
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1042), tree.diagnostics.items[0].code);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .property_definition));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .method_definition));
}

// 块级的判定在块解析完之后才跑，诊断按语句在块里的位置插回去：TS1319 属于前面那条
// 语句，就排在后面语句早已进表的 TS1029 之前（tsc 按源码顺序报）。
test "a block diagnostic lands where its statement sits" {
    const namespace_message = "A default export can only be used in an ECMAScript-style module.";
    const order_message = "'export' modifier must precede 'declare' modifier.";

    // 正例：位置错误与块级诊断交错的两条语句
    try expectDiagnostics(
        "default export then a misplaced modifier",
        "namespace N { export default class A {} declare export default class B {} }\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 21, .end = 28, .code = 1319, .message = namespace_message },
            .{ .start = 48, .end = 54, .code = 1029, .message = order_message },
        },
    );
    // 同一段顺序再来一次，只是后面那条的错是解析错误：插入点按位置取，不是整表排序。
    // 这里用表达式形态的默认导出：声明形态的 TS1319 走 checker 的 grammar 检查，文件有
    // 解析错误时让位（`default export then a grammar error` 那条用例钉住这一点）。
    try expectDiagnostics(
        "default export then a parse error",
        "namespace N { export default 7; let bad = ; }\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 14, .end = 31, .code = 1319, .message = namespace_message },
            .{
                .start = 42,
                .end = 43,
                .code = 0,
                .message = "Expected an expression, but found ';'",
            },
        },
    );
    // 声明形态的 TS1319 与解析错误同文件时让位（tsc 的 checker grammar 语义）
    try expectDiagnostics(
        "default export then a grammar error",
        "namespace N { export default class A {} let bad = ; }\n",
        .{ .lang = .ts },
        &.{.{
            .start = 50,
            .end = 51,
            .code = 0,
            .message = "Expected an expression, but found ';'",
        }},
    );
    // 块级诊断之间的相对顺序不变：两条报在各自语句的位置上，第三条修饰符错误在后
    try expectDiagnostics(
        "two block diagnostics and a modifier error",
        "namespace N { export default class A {} export default class B {}" ++
            " declare export default class C {} }\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 21, .end = 28, .code = 1319, .message = namespace_message },
            .{ .start = 47, .end = 54, .code = 1319, .message = namespace_message },
            .{ .start = 74, .end = 80, .code = 1029, .message = order_message },
        },
    );

    // 同一条语句内部也按位置：ambient 模块的 TS2714 锚在那条语句的表达式起点上，
    // 排在表达式自己进的 TS17012 之前（追加到表尾会反过来）。
    const ambient_message =
        "The expression of an export assignment must be an identifier or qualified name" ++
        " in an ambient context.";
    try expectDiagnostics(
        "an ambient module keeps the export assignment rule first",
        "declare module \"m\" { export default import.foo; }\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 36, .end = 46, .code = 2714, .message = ambient_message },
            .{
                .start = 43,
                .end = 46,
                .code = 17012,
                .message = "'foo' is not a valid meta-property for keyword 'import'",
            },
        },
    );
    // `.js` 里同一个默认导出只报「只有 TypeScript 才有」那条：TS1319 是 TS 专属规则
    try expectDiagnostics(
        "a default export in a js namespace",
        "namespace N { export default 1; }\n",
        .{ .lang = .js },
        &.{.{
            .start = 10,
            .end = 11,
            .code = 8006,
            .message = "'namespace' declarations can only be used in TypeScript files.",
        }},
    );
}

// 模块 block 里 TS1319 让位给语句头上的修饰符诊断：块里第 K 条语句只看自己那几条，
// 前面语句的诊断再多也不影响判定。
test "a batch of default exports in a namespace keeps its modifier errors" {
    const source = "namespace N {\n" ++
        helpers.repeat("  declare export default class C {}\n", 100) ++
        "}\n";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 100), tree.diagnostics.items.len);
    for (tree.diagnostics.items) |diagnostic| {
        try testing.expectEqual(@as(u16, 1029), diagnostic.code);
    }
    // 负例：不带修饰符的 default export 在命名空间里报 TS1319，让位只发生在有修饰符时
    const plain_source = "namespace N {\n" ++
        helpers.repeat("  export default class C {}\n", 100) ++
        "}\n";
    var plain = try parser.parse(testing.allocator, plain_source, .{ .lang = .ts });
    defer plain.deinit();
    try testing.expectEqual(@as(usize, 100), plain.diagnostics.items.len);
    for (plain.diagnostics.items) |diagnostic| {
        try testing.expectEqual(@as(u16, 1319), diagnostic.code);
    }
}

test "type references use the strict reserved keyword diagnostics" {
    const class_source = "class Foo { banana(x: public) {} }";
    const script_source = "async function f(): await {}\nfunction* g(): yield {}";
    const module_source = script_source ++ "\nexport {};";
    const strict_message = "Identifier expected. 'yield' is a reserved word in strict mode.";
    try expectCheckedDiagnostics("class parameter type", class_source, .{ .lang = .ts }, &.{.{
        .start = 22,
        .end = 28,
        .code = 1213,
        .message = "Identifier expected. 'public' is a reserved word in strict mode. Class definitions are automatically in strict mode.",
    }});
    try expectCheckedDiagnostics("script return types in a module parse goal", script_source, .{
        .lang = .ts,
        .source_type = .module,
    }, &.{.{ .start = 44, .end = 49, .code = 1212, .message = strict_message }});
    try expectCheckedDiagnostics("module return types", module_source, .{ .lang = .ts, .source_type = .module }, &.{.{
        .start = 44,
        .end = 49,
        .code = 1214,
        .message = strict_message ++ " Modules are automatically in strict mode.",
    }});
}

test "ambient type names keep their references but skip strict reserved diagnostics" {
    const ambient = "declare var a: yield;\n" ++
        "declare function f(): public;\n" ++
        "declare module 'x' { export const y: static; }\n" ++
        "declare class C { p: yield; m(): public; }\n";
    const ordinary = "namespace N { export let n: yield; }\n" ++
        "interface I { m(): public; }\n" ++
        "class D { declare q: yield; p: static; }\n" ++
        "type Q = typeof yield;\n" ++
        "function h(): public;\n" ++
        "function h(): unknown {}\n";
    const cases = [_]struct { source: []const u8, lang: ast.Lang, refs: usize, reported: []const []const u8 }{
        .{
            .source = "declare var a: yield;\ndeclare function f(): public;\nexport declare const b: static;\n",
            .lang = .dts,
            .refs = 3,
            .reported = &.{},
        },
        .{
            .source = ambient ++ ordinary,
            .lang = .ts,
            .refs = 11,
            .reported = &.{ "yield", "public", "static", "yield", "public" },
        },
    };
    for (cases) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{ .lang = case.lang });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
        try testing.expectEqual(case.refs, countTag(&tree, .identifier_reference));
        try testing.expectEqual(case.reported.len, tree.diagnostics.items.len);
        for (tree.diagnostics.items, case.reported, 0..) |d, name, i| {
            try testing.expectEqual(@as(u16, if (i == 2) 1213 else 1212), d.code);
            try testing.expect(d.span.start >= ambient.len);
            try testing.expectEqualStrings(name, case.source[d.span.start..d.span.end]);
        }
    }
}

test "object property recovery resumes the list after an assertion write" {
    const source = "foo as any = 10;\n({ a: b as any = 2000 } = x);";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    try expectTreeDiagnostics("assertion before an object separator", &tree, &.{
        .{ .start = 11, .end = 12, .code = 1005, .message = "';' expected." },
        .{ .start = 32, .end = 33, .code = 1005, .message = "',' expected." },
        .{ .start = 39, .end = 40, .code = 1005, .message = "':' expected." },
    });
    const body = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 2), body.len);
    const paren = tree.data(body[1]).expression_statement.expression;
    const assignment = tree.data(tree.data(paren).parenthesized_expression.expression).assignment_expression;
    const props = tree.extra(tree.data(assignment.left).object_pattern.properties);
    try testing.expectEqual(@as(usize, 2), props.len);
    const first = tree.data(props[0]).binding_property;
    try testing.expectEqual(ast.Span{ .start = 23, .end = 31 }, tree.span(first.value));
    try testing.expect(tree.data(first.value) == .ts_as_expression);
    const second = tree.data(props[1]).binding_property;
    try testing.expectEqual(ast.Span{ .start = 34, .end = 38 }, tree.span(second.key));
    try testing.expect(tree.data(second.key) == .numeric_literal);
    try testing.expectEqual(ast.Span{ .start = 38, .end = 38 }, tree.span(second.value));
    try testing.expectEqual(@as(u32, 0), tree.data(second.value).sequence_expression.expressions.len);
}

test "object property recovery leaves legal assignments intact" {
    const source = "({ a: (b as any) = 1, c: d = 2 } = x);";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    try expectTreeDiagnostics("legal parenthesized and plain assignments", &tree, &.{});
    const statement = tree.extra(tree.data(tree.root).program.body)[0];
    const paren = tree.data(statement).expression_statement.expression;
    const assignment = tree.data(tree.data(paren).parenthesized_expression.expression).assignment_expression;
    const props = tree.extra(tree.data(assignment.left).object_pattern.properties);
    try testing.expectEqual(@as(usize, 2), props.len);
    for (props) |prop| {
        const value = tree.data(prop).binding_property.value;
        try testing.expect(tree.data(value) == .assignment_pattern);
        try testing.expect(tree.data(tree.data(value).assignment_pattern.right) == .numeric_literal);
    }
}

const rest_parameter_comma_message = "A rest parameter or binding pattern may not have a trailing comma.";

test "rest parameter comma keeps the real separator in each parameter reader" {
    const cases = [_]struct { source: []const u8, lang: ast.Lang }{
        .{ .source = "function f(...a: string[] /* gap */ ,) {}", .lang = .ts },
        .{ .source = "const f = (...a: string[] /* gap */ ,) => 0;", .lang = .ts },
        .{ .source = "const f = (...a /* gap */ ,) => 0;", .lang = .ts },
        .{ .source = "const f = (...a /* gap */ ,) => 0;", .lang = .js },
    };
    for (cases) |case| {
        const comma: u32 = @intCast(std.mem.indexOfScalar(u8, case.source, ',').?);
        try expectDiagnostics(case.source, case.source, .{ .lang = case.lang }, &.{.{
            .start = comma,
            .end = comma + 1,
            .code = 1013,
            .message = rest_parameter_comma_message,
        }});
    }

    const source = "declare function f(...a: string[] /* gap */ ,): void;";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts, .tokens = true });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    const decl = tree.extra(tree.data(tree.root).program.body)[0];
    const function = tree.data(decl).function;
    try testing.expect(function.declare);
    const rest = tree.data(function.params).formal_parameters.rest;
    try testing.expect(tree.data(rest).binding_rest_element.type_annotation != .null);
    const comma = std.mem.indexOfScalar(u8, source, ',').?;
    for (tree.tokens) |token| {
        if (token.tag != .comma) continue;
        try testing.expectEqual(@as(u32, @intCast(comma)), token.span.start);
        try testing.expect(tree.span(rest).end < token.span.start);
        try testing.expect(token.span.end < tree.span(function.params).end);
        break;
    } else return error.MissingComma;
}

// 带返回类型的箭头试解析：头部已经读成参数表加类型时，头部里的 grammar 规则（rest 的尾
// 逗号、rest 带属性名）不是「读不下去」，试解析必须留下箭头，否则声明被退回的表达式读法
// 丢掉，重名规则连第二个 `x` 都看不见。对照 tsc：`({...a: b}): number => 0` 是箭头加
// TS2566，`async (...a,): Promise<void> => {}` 是箭头加 TS1013，两份输入的声明都在。
test "a typed arrow head keeps the declaration its grammar rule reports on" {
    const source = "let x; let x = ({...a: b}): number => 0;\n" ++
        "class C extends Object, Object {}\n";
    try expectCheckedDiagnostics(
        "a rest property name in a typed arrow head",
        source,
        .{ .lang = .ts },
        &.{
            .{ .start = 4, .end = 5, .code = 2451, .message = "Cannot redeclare block-scoped variable 'x'." },
            .{ .start = 11, .end = 12, .code = 2451, .message = "Cannot redeclare block-scoped variable 'x'." },
            .{
                .start = 23,
                .end = 24,
                .code = 0,
                .message = "A rest element cannot have a property name.",
            },
            .{ .start = 65, .end = 71, .code = 1174, .message = "Classes can only extend a single class." },
        },
    );

    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .variable_declaration));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .arrow_function_expression));
    try testing.expect(tree.diagnostics.items[0].checker_grammar);

    try expectCheckedDiagnostics(
        "a rest trailing comma in a typed async arrow head",
        "let x; let x = async (...a,): Promise<void> => {};\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 4, .end = 5, .code = 2451, .message = "Cannot redeclare block-scoped variable 'x'." },
            .{ .start = 11, .end = 12, .code = 2451, .message = "Cannot redeclare block-scoped variable 'x'." },
            .{
                .start = 26,
                .end = 27,
                .code = 1013,
                .message = rest_parameter_comma_message,
            },
        },
    );

    // 负例：头部没有诊断时照旧读成箭头，只留两个重名声明位
    try expectCheckedDiagnostics(
        "a plain typed arrow keeps its declaration",
        "let x; let x = (a): number => 0;\n",
        .{ .lang = .ts },
        &.{
            .{ .start = 4, .end = 5, .code = 2451, .message = "Cannot redeclare block-scoped variable 'x'." },
            .{ .start = 11, .end = 12, .code = 2451, .message = "Cannot redeclare block-scoped variable 'x'." },
        },
    );

    // conditional 的分支里那 `:` 是不是返回类型的冒号只看位置：箭头读完后 `:` 还在，箭头
    // 就成立，头部报过 grammar 规则也不例外（tsc 在这条输入上只报 2566）
    try expectCheckedDiagnostics(
        "a typed arrow in a conditional branch keeps its declaration",
        "let q; let x = q ? ({...a: b}): T => 0 : 1;\n",
        .{ .lang = .ts },
        &.{.{
            .start = 27,
            .end = 28,
            .code = 0,
            .message = "A rest element cannot have a property name.",
        }},
    );
}

// 负例自证：`([(c)])` 里的 `(c)` 在绑定位置不被接受，yuku 报的是真解析错（括号），
// 头部没读成参数表，试解析必须退回表达式读法。退回后那个 `:` 属于外层 conditional：
// 文件零诊断、顶层一条语句、两个箭头（`(...b) => ([(c)])` 与分支 `d => e`）。判据若
// 放宽成「头部只有 grammar 规则才留下」，这条仍退回；判据若完全去掉回退，这里会多出
// 两条解析错（括号那条与 `;` 上的 `:` 期望）并丢掉整条语句。
test "a parenthesized binding in a conditional consequent is not an arrow" {
    const source = "a ? (...b) => ([(c)]) : d => e;\n";
    try expectDiagnostics(
        "an array binding with a parenthesized element in a conditional",
        source,
        .{ .lang = .ts },
        &.{},
    );

    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .expression_statement));
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .arrow_function_expression));
}
