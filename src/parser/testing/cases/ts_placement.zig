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

const Diag = struct {
    start: u32,
    end: u32,
    code: u16,
    message: []const u8,
};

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

    if (tree.diagnostics.items.len != expect.len) {
        std.debug.print("{s}: {d} diagnostics, expected {d}\n", .{
            label, tree.diagnostics.items.len, expect.len,
        });
        printDiagnostics(&tree);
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

// tsc parses a declaration whose `export` sits after `declare` or `abstract`, and
// reports TS1029 on the `export` keyword, naming the modifier it must precede.
test "a misplaced export keeps the declaration" {
    const Case = struct {
        source: []const u8,
        export_at: u32,
        named: []const u8,
        /// 只对 class 有意义：树里那个 class 的修饰符
        class: ?struct { declare: bool, abstract: bool } = null,
    };
    const cases = [_]Case{
        .{
            .source = "abstract export class A {}\n",
            .export_at = 9,
            .named = "abstract",
            .class = .{ .declare = false, .abstract = true },
        },
        .{
            .source = "declare export class A {}\n",
            .export_at = 8,
            .named = "declare",
            .class = .{ .declare = true, .abstract = false },
        },
        .{
            .source = "declare abstract export class A {}\n",
            .export_at = 17,
            .named = "declare",
            .class = .{ .declare = true, .abstract = true },
        },
        .{
            .source = "abstract declare export class A {}\n",
            .export_at = 17,
            .named = "declare",
            .class = .{ .declare = true, .abstract = true },
        },
        .{
            .source = "abstract export declare class A {}\n",
            .export_at = 9,
            .named = "abstract",
            .class = .{ .declare = true, .abstract = true },
        },
        .{ .source = "declare export interface I {}\n", .export_at = 8, .named = "declare" },
        .{ .source = "declare export type T = number;\n", .export_at = 8, .named = "declare" },
        .{ .source = "declare export function f(): void;\n", .export_at = 8, .named = "declare" },
        .{ .source = "declare export const enum E { A }\n", .export_at = 8, .named = "declare" },
        .{ .source = "declare export var v: number;\n", .export_at = 8, .named = "declare" },
        .{ .source = "declare export namespace N {}\n", .export_at = 8, .named = "declare" },
        // `export` 后换行是正常的 export 写法
        .{
            .source = "declare export\nclass A {}\n",
            .export_at = 8,
            .named = "declare",
            .class = .{ .declare = true, .abstract = false },
        },
    };
    for (cases) |case| {
        const message = try std.fmt.allocPrint(
            testing.allocator,
            "'export' modifier must precede '{s}' modifier.",
            .{case.named},
        );
        defer testing.allocator.free(message);

        var tree = try parser.parse(testing.allocator, case.source, .{ .lang = .ts });
        defer tree.deinit();

        try expectDiagnostics(case.source, case.source, .{ .lang = .ts }, &.{.{
            .start = case.export_at,
            .end = case.export_at + @as(u32, "export".len),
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
            .code = 0,
            .message = "An implementation cannot be declared in ambient contexts",
        },
    });
}

test "the legal modifier orders stay silent" {
    const source =
        \\export declare class A {}
        \\export abstract class B { abstract m(): void; }
        \\export declare abstract class C { abstract m(): void; }
        \\declare abstract class D { abstract m(): void; }
        \\abstract declare class E { abstract m(): void; }
        \\declare class F {}
        \\abstract class G { abstract m(): void; }
        \\
    ;
    try expectDiagnostics("legal modifier orders", source, .{ .lang = .ts }, &.{});
}
// TS2714 在 ambient 文件顶层与 ambient 模块里是同一条规则，只是走不同的入口。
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
