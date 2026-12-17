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
    ts_rules: parser.semantic.TsRules = .auto,
    expect: []const Expected,
};

fn expectDiagnostics(case: Case) !void {
    var tree = try parser.parse(testing.allocator, case.source, .{ .lang = case.lang });
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true, .ts_rules = case.ts_rules });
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

test "decorator placement uses semantic options and the file parse gate" {
    const message = "Decorators are not valid here.";
    const source = "@dec() @d let x = 0;\nexport @d function f() {}\nclass C { @ok m(@d @e x: number, @f ...rest: string[]) {} }";
    inline for (.{ .auto, .on, .off }) |mode| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
        try testing.expectEqual(@as(usize, 4), tree.decorator_sites.items.len);
        try parser.semantic.checkWith(&tree, .{ .ts_rules = mode });
        const diagnostics = tree.diagnostics.items;
        if (mode == .off) {
            try testing.expectEqual(@as(usize, 0), diagnostics.len);
        } else {
            const anchors = [_]u32{ 0, 28, 63, 80 };
            try testing.expectEqual(anchors.len, diagnostics.len);
            for (diagnostics, anchors) |d, start| {
                try testing.expectEqual(@as(u16, 1206), d.code);
                try testing.expectEqual(ast.Span{ .start = start, .end = start + 1 }, d.span);
                try testing.expectEqualStrings(message, d.message);
                try testing.expectEqual(ast.Layer.semantic, d.layer);
                try testing.expect(d.checker_grammar and !d.parse_error);
            }
        }
    }

    const broken = "@dec() function f() {}\nconst broken = ;";
    try expectDiagnostics(.{
        .name = "file parse error gates TS checker grammar",
        .source = broken,
        .expect = &.{.{ .code = 0, .start = 38, .end = 39, .message = "Expected an expression, but found ';'" }},
    });
    try expectDiagnostics(.{
        .name = "JavaScript checks decorator placement outside checker grammar",
        .source = broken,
        .lang = .js,
        .expect = &.{
            .{ .code = 1206, .start = 0, .end = 6, .message = message },
            .{ .code = 0, .start = 38, .end = 39, .message = "Expected an expression, but found ';'" },
        },
    });
    try expectDiagnostics(.{
        .name = "off also disables the JavaScript decorator rule",
        .source = "@dec() function f() {}",
        .lang = .js,
        .ts_rules = .off,
        .expect = &.{},
    });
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

// JS 里块级 function/class 与穿透该块的 `var` 重名是 ECMAScript early error，
// tsRules 三档都报同样的两条；TS 文件按 tsc 的表模型在 auto/on 保持沉默。
test "js block lexical and var early error is not suppressed by ts rules" {
    const duplicate = "Duplicate identifier 'f'.";
    const shapes = [_]struct { name: []const u8, source: []const u8, starts: [2]u32 }{
        .{ .name = "function then var", .source = "{ function f() {} var f; }", .starts = .{ 11, 22 } },
        .{ .name = "async function then var", .source = "{ async function f() {} var f }", .starts = .{ 17, 28 } },
        .{ .name = "async generator then var", .source = "{ async function* f() {} var f }", .starts = .{ 18, 29 } },
        .{ .name = "function then nested var", .source = "{ function f() {} { var f; } }", .starts = .{ 11, 24 } },
        .{ .name = "var then function", .source = "{ var f; function f() {} }", .starts = .{ 6, 18 } },
        .{ .name = "nested var then function", .source = "{ { var f; } function f() {} }", .starts = .{ 8, 22 } },
        .{ .name = "class then var", .source = "{ class f {} var f; }", .starts = .{ 8, 17 } },
        .{ .name = "var then class", .source = "{ var f; class f {} }", .starts = .{ 6, 15 } },
    };
    const modes = [_]parser.semantic.TsRules{ .auto, .off, .on };
    for (shapes) |shape| {
        for (modes) |mode| {
            try expectDiagnostics(.{
                .name = shape.name,
                .source = shape.source,
                .lang = .js,
                .ts_rules = mode,
                .expect = &.{
                    .{ .code = 2300, .start = shape.starts[0], .end = shape.starts[0] + 1, .message = duplicate },
                    .{ .code = 2300, .start = shape.starts[1], .end = shape.starts[1] + 1, .message = duplicate },
                },
            });
        }
        // TS 文件保持 tsc 的跨表模型：auto 与 on 沉默
        for ([_]parser.semantic.TsRules{ .auto, .on }) |mode| {
            try expectDiagnostics(.{
                .name = shape.name,
                .source = shape.source,
                .lang = .ts,
                .ts_rules = mode,
                .expect = &.{},
            });
        }
    }

    // 块外 `var` 不与块内 function 构成该早错误，三档沉默
    const legal = [_][]const u8{
        "{ function f() {} } var f;",
        "var f; { function f() {} }",
        "{ let f; } var f;",
    };
    for (legal) |source| {
        for (modes) |mode| {
            try expectDiagnostics(.{
                .name = "legal outer var",
                .source = source,
                .lang = .js,
                .ts_rules = mode,
                .expect = &.{},
            });
        }
    }
}
