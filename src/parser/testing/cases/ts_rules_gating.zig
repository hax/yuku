//! fork 侧选项相关规则：TS2434 只把有发射值成员的 namespace 算实例化，
//! 只含 `const enum` 的体默认不发射值，不算实例化。
//!
//! 每条负例都配一条同形正例：正例走到同一个判定并报错，负例才是在判定里因预期原因沉默。

const std = @import("std");
const parser = @import("parser");

const ast = parser.ast;
const testing = std.testing;

const Expected = struct { code: u16, start: u32, end: u32, message: []const u8 };

const Case = struct {
    name: []const u8,
    source: []const u8,
    lang: ast.Lang = .ts,
    expect: []const Expected,
};

fn expectDiagnostics(case: Case) !void {
    var tree = try parser.parse(testing.allocator, case.source, .{ .lang = case.lang });
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    if (tree.diagnostics.items.len != case.expect.len) {
        std.debug.print("{s}: {d} diagnostics, expected {d}\n", .{
            case.name, tree.diagnostics.items.len, case.expect.len,
        });
        for (tree.diagnostics.items) |d| {
            std.debug.print("  [{d}..{d}] {d} {s}\n", .{ d.span.start, d.span.end, d.code, d.message });
        }
        return error.UnexpectedDiagnosticCount;
    }
    for (tree.diagnostics.items, case.expect) |diagnostic, expected| {
        if (diagnostic.code != expected.code or
            diagnostic.span.start != expected.start or
            diagnostic.span.end != expected.end or
            !std.mem.eql(u8, diagnostic.message, expected.message))
        {
            std.debug.print("{s}: [{d}..{d}] {d} {s}, expected [{d}..{d}] {d} {s}\n", .{
                case.name,
                diagnostic.span.start,
                diagnostic.span.end,
                diagnostic.code,
                diagnostic.message,
                expected.start,
                expected.end,
                expected.code,
                expected.message,
            });
            return error.UnexpectedDiagnostic;
        }
    }
}

// ts 7.1.1-rc 默认（preserveConstEnums=false）：只含 const enum 的 namespace 不发射值，
// 不算 TS2434 的实例化；有其它值成员时照报。
test "a const enum only namespace is not instantiated for TS2434" {
    const before = "A namespace declaration cannot be located prior to a class or function with which it is merged.";
    try expectDiagnostics(.{
        .name = "namespace before class with a value member",
        .source = "namespace N { export const x = 1; }\nclass N {}\n",
        .expect = &.{.{ .code = 2434, .start = 10, .end = 11, .message = before }},
    });
    try expectDiagnostics(.{
        .name = "const enum beside a value member still instantiates",
        .source = "namespace N { export const enum E { A } export const x = 1; }\nclass N {}\n",
        .expect = &.{.{ .code = 2434, .start = 10, .end = 11, .message = before }},
    });
    try expectDiagnostics(.{
        .name = "regular enum instantiates",
        .source = "namespace N { export enum E { A } }\nclass N {}\n",
        .expect = &.{.{ .code = 2434, .start = 10, .end = 11, .message = before }},
    });
    try expectDiagnostics(.{
        .name = "export import equals instantiates",
        .source = "namespace A { export namespace B {} }\nnamespace N { export import X = A.B; }\nclass N {}\n",
        .expect = &.{.{ .code = 2434, .start = 48, .end = 49, .message = before }},
    });

    const silent = [_]Case{
        .{
            .name = "const enum only before class",
            .source = "namespace N { export const enum E { A } }\nclass N {}\n",
            .expect = &.{},
        },
        .{
            .name = "const enum only before function",
            .source = "namespace N { export const enum E { A } }\nfunction N() {}\n",
            .expect = &.{},
        },
        .{
            .name = "ambient namespace with const enum",
            .source = "declare namespace N { const enum E { A } }\nclass N {}\n",
            .expect = &.{},
        },
        .{
            .name = "class before const enum namespace",
            .source = "class N {}\nnamespace N { export const enum E { A } }\n",
            .expect = &.{},
        },
        .{
            .name = "interface only",
            .source = "namespace N { export interface I {} }\nclass N {}\n",
            .expect = &.{},
        },
        .{
            .name = "const enum beside an interface",
            .source = "namespace N { export const enum E { A } export interface I {} }\nclass N {}\n",
            .expect = &.{},
        },
        .{
            .name = "nested namespace with const enum only",
            .source = "namespace N { export namespace M { export const enum E { A } } }\nclass N {}\n",
            .expect = &.{},
        },
        .{
            // 说明符确实被读到（TS1194 来自语法层），但导出的 const enum 不算实例化
            .name = "export list of a const enum",
            .source = "namespace N { const enum E { A } export { E }; }\nclass N {}\n",
            .expect = &.{.{
                .code = 1194,
                .start = 33,
                .end = 46,
                .message = "Export declarations are not permitted in a namespace.",
            }},
        },
    };
    for (silent) |case| try expectDiagnostics(case);

    // 只有 const enum 的 namespace 仍占值空间：与 `var` 同名照报 TS2300
    try expectDiagnostics(.{
        .name = "const enum namespace still occupies value space",
        .source = "namespace N { export const enum E { A } }\nvar N;\n",
        .expect = &.{
            .{ .code = 2300, .start = 10, .end = 11, .message = "Duplicate identifier 'N'." },
            .{ .code = 2300, .start = 46, .end = 47, .message = "Duplicate identifier 'N'." },
        },
    });
}
