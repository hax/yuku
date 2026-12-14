//! The TypeScript codes of the rules in `semantic/ts_rules.zig`.
//!
//! Every diagnostic that module reports must carry the code tsc 7.1.0-beta reports
//! for the same rule. A rule added without a code does not compile, and a rule that
//! emits one of these messages with the wrong code fails here.

const std = @import("std");
const parser = @import("parser");

const testing = std.testing;

const Expected = struct {
    message: []const u8,
    code: u16,
};

const Case = struct {
    name: []const u8,
    source: []const u8,
    expect: []const Expected,
};

/// One source per rule, with the diagnostics tsc reports for it.
const cases = [_]Case{
    .{
        .name = "object literal duplicate property",
        .source = "const o = { a: 1, a: 2 };\n",
        .expect = &.{
            .{
                .message = "An object literal cannot have multiple properties with the same name.",
                .code = 1117,
            },
        },
    },
    .{
        .name = "object literal duplicate accessor",
        .source = "const o = { get a() { return 1; }, get a() { return 2; } };\n",
        .expect = &.{
            .{ .message = "Duplicate identifier 'a'.", .code = 2300 },
            .{
                .message = "An object literal cannot have multiple get/set accessors with the same name.",
                .code = 1118,
            },
            .{ .message = "Duplicate identifier 'a'.", .code = 2300 },
        },
    },
    .{
        .name = "object literal property and accessor",
        .source = "const o = { a: 1, get a() { return 1; } };\n",
        .expect = &.{
            .{
                .message = "An object literal cannot have property and accessor with the same name.",
                .code = 1119,
            },
        },
    },
    .{
        .name = "object literal duplicate method",
        .source = "const o = { m() {}, m() {} };\n",
        .expect = &.{
            .{ .message = "Duplicate identifier 'm'.", .code = 2300 },
            .{ .message = "Duplicate identifier 'm'.", .code = 2300 },
        },
    },
    // 文件有一条解析错误时，上面三条 grammar 规则（TS1117/1118/1119）让位，而同一个
    // 字面量里重名方法的两条 TS2300 照报。2300 就在这份用例里自证：它和让位的那条出自
    // 同一次字面量判定，报出来说明判定跑到了，三条 grammar 规则沉默是让位不是漏跑。
    .{
        .name = "object literal duplicate property beside a parse error",
        .source = "const o = { a: 1, a: 2, m() {}, m() {} };\nconst tail = ;\n",
        .expect = &.{
            .{ .message = "Duplicate identifier 'm'.", .code = 2300 },
            .{ .message = "Duplicate identifier 'm'.", .code = 2300 },
        },
    },
    .{
        .name = "object literal duplicate accessor beside a parse error",
        .source = "const o = { get a() { return 1; }, get a() { return 2; } };\nconst tail = ;\n",
        .expect = &.{
            .{ .message = "Duplicate identifier 'a'.", .code = 2300 },
            .{ .message = "Duplicate identifier 'a'.", .code = 2300 },
        },
    },
    .{
        .name = "object literal property and accessor beside a parse error",
        .source = "const o = { a: 1, get a() { return 2; }, m() {}, m() {} };\nconst tail = ;\n",
        .expect = &.{
            .{ .message = "Duplicate identifier 'm'.", .code = 2300 },
            .{ .message = "Duplicate identifier 'm'.", .code = 2300 },
        },
    },
    // 让位看的是整份文件，不看到字面量为止的前缀：解析错误在字面量前面时同样让位。
    .{
        .name = "object literal duplicate property after an earlier parse error",
        .source = "const tail = ;\nconst o = { a: 1, a: 2, m() {}, m() {} };\n",
        .expect = &.{
            .{ .message = "Duplicate identifier 'm'.", .code = 2300 },
            .{ .message = "Duplicate identifier 'm'.", .code = 2300 },
        },
    },
    // 同一份事实由每个字面量共用：每个字面量都让位，各自的重名标识符照报。
    .{
        .name = "object literals beside a parse error share the same answer",
        .source = "const o = { a: 1, a: 2, m() {}, m() {} };\n" ++
            "const p = { b: 1, b: 2, n() {}, n() {} };\nconst tail = ;\n",
        .expect = &.{
            .{ .message = "Duplicate identifier 'm'.", .code = 2300 },
            .{ .message = "Duplicate identifier 'm'.", .code = 2300 },
            .{ .message = "Duplicate identifier 'n'.", .code = 2300 },
            .{ .message = "Duplicate identifier 'n'.", .code = 2300 },
        },
    },
    .{
        .name = "overload implementation name",
        .source = "function f(): void;\nfunction g(): void {}\n",
        .expect = &.{
            .{ .message = "Function implementation name must be 'f'.", .code = 2389 },
        },
    },
    .{
        .name = "overload implementation missing",
        .source = "function f(): void;\n",
        .expect = &.{
            .{
                .message = "Function implementation is missing or not immediately following the declaration.",
                .code = 2391,
            },
        },
    },
    // 匿名的 `export default function` 没有名字，tsc 把它的声明记在 `default` 符号上，
    // 与具名的一条同一张重载表：签名之后必须紧跟实现，报点锚这条声明的 `export`。
    .{
        .name = "anonymous default export signature",
        .source = "export default function (): void;\n",
        .expect = &.{
            .{
                .message = "Function implementation is missing or not immediately following the declaration.",
                .code = 2391,
            },
        },
    },
    .{
        .name = "anonymous default export followed by its implementation",
        .source = "export default function (): void;\nexport default function f(): void {}\n",
        .expect = &.{},
    },
    .{
        .name = "the last anonymous default export signature reports",
        .source = "export default function (): void;\nexport default function (): void;\n",
        .expect = &.{
            .{
                .message = "Function implementation is missing or not immediately following the declaration.",
                .code = 2391,
            },
        },
    },
    // 签名与实现之间隔一条语句就不算紧跟
    .{
        .name = "anonymous default export signature parted from its implementation",
        .source = "export default function (): void;\nconst foo = 0;\nexport default function () {}\n",
        .expect = &.{
            .{
                .message = "Function implementation is missing or not immediately following the declaration.",
                .code = 2391,
            },
        },
    },
    // 实现要紧跟的是它前面那条签名，报点也在那条上
    .{
        .name = "the signature an implementation has to follow",
        .source = "export default function (): void;\n" ++
            "export default function (): void;\n" ++
            "const foo = 0;\n" ++
            "export default function () {}\n",
        .expect = &.{
            .{
                .message = "Function implementation is missing or not immediately following the declaration.",
                .code = 2391,
            },
        },
    },
    // 两条签名各隔一条语句，各自都没有实现
    .{
        .name = "each anonymous default export signature parted from the next",
        .source = "export default function (): void;\nconst foo = 0;\nexport default function (): void;\n",
        .expect = &.{
            .{
                .message = "Function implementation is missing or not immediately following the declaration.",
                .code = 2391,
            },
            .{
                .message = "Function implementation is missing or not immediately following the declaration.",
                .code = 2391,
            },
        },
    },
    // 具名的默认导出实现也在 `default` 符号里，名字对不上时报 2389
    .{
        .name = "an anonymous implementation for a named default signature",
        .source = "export default function b(): void;\nexport default function () {}\n",
        .expect = &.{
            .{ .message = "Function implementation name must be 'b'.", .code = 2389 },
        },
    },
    // 匿名签名不要求实现的名字，要求名字的是最后那条具名签名
    .{
        .name = "the named default signature an anonymous implementation follows",
        .source = "export default function (): void;\n" ++
            "export default function b(): void;\n" ++
            "export default function () {}\n",
        .expect = &.{
            .{ .message = "Function implementation name must be 'b'.", .code = 2389 },
        },
    },
    // 匿名的签名没有名字，tsc 把缺失的名字印成 `(Missing)`
    .{
        .name = "the name an anonymous default export signature requires",
        .source = "export default function (): void;\nfunction g() {}\n",
        .expect = &.{
            .{ .message = "Function implementation name must be '(Missing)'.", .code = 2389 },
        },
    },
    // 非默认导出的匿名实现在别的符号里，具名签名丢的就是实现名
    .{
        .name = "a named signature an anonymous default implementation follows",
        .source = "function f(): void;\nexport default function () {}\n",
        .expect = &.{
            .{ .message = "Function implementation name must be 'f'.", .code = 2389 },
        },
    },
    // 具名默认导出同时进自己的符号与 `default`，两边判出同一处也只剩一条
    .{
        .name = "a named default signature and the implementation it lost",
        .source = "export default function b(): void;\nconst a = 0;\nexport default function b() {}\n",
        .expect = &.{
            .{
                .message = "Function implementation is missing or not immediately following the declaration.",
                .code = 2391,
            },
        },
    },
    // 静默孪生：ambient 里的签名不要实现，与上面同形却一条不报
    .{
        .name = "an ambient default export signature",
        .source = "declare module \"m\" {\n  export default function (): void;\n}\n",
        .expect = &.{},
    },
    // ambient 类字段的初值：tsc 只豁免没有类型注解的 readonly 字段（const-like），
    // 写了注解就回到 TS1039。规则在 syntax/class.zig，码与文案在这里钉住。
    .{
        .name = "an annotated readonly field in an ambient class",
        .source = "declare class C { readonly p: number = 1; }\n",
        .expect = &.{
            .{
                .message = "Initializers are not allowed in ambient contexts.",
                .code = 1039,
            },
        },
    },
    // 注解写 `any` 也一样，取消豁免的是注解本身
    .{
        .name = "an annotated readonly field of type any in an ambient class",
        .source = "declare class C { readonly p: any = 1; }\n",
        .expect = &.{
            .{
                .message = "Initializers are not allowed in ambient contexts.",
                .code = 1039,
            },
        },
    },
    .{
        .name = "an annotated static readonly field in an ambient class",
        .source = "declare class C { static readonly p: number = 1; }\n",
        .expect = &.{
            .{
                .message = "Initializers are not allowed in ambient contexts.",
                .code = 1039,
            },
        },
    },
    // 静默孪生：没有注解的 readonly 字段是 const-like，字面量初值放过
    .{
        .name = "a readonly field with a literal initializer in an ambient class",
        .source = "declare class C { readonly p = 1; }\n",
        .expect = &.{},
    },
    // 静默孪生：同一个字段不在 ambient 语境里就随便有初值
    .{
        .name = "a readonly field with an initializer in a class",
        .source = "class C { readonly p: number = 1; }\n",
        .expect = &.{},
    },
    // 没有注解的 readonly 字段仍走 const-like 的字面量判定
    .{
        .name = "a readonly field with a non-literal initializer in an ambient class",
        .source = "declare class C { readonly p = foo(); }\n",
        .expect = &.{
            .{
                .message = "A 'const' initializer in an ambient context must be a string or" ++
                    " numeric literal or literal enum reference.",
                .code = 1254,
            },
        },
    },
    // 同一个初值，注解在就换成 TS1039：报的是注解取消了豁免
    .{
        .name = "an annotated readonly field with a non-literal initializer",
        .source = "declare class C { readonly p: number = foo(); }\n",
        .expect = &.{
            .{
                .message = "Initializers are not allowed in ambient contexts.",
                .code = 1039,
            },
        },
    },
};

test "ts_rules diagnostics carry the tsc code of their rule" {
    for (cases) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{ .lang = .ts });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });

        // 解析错误是 parser 自己的诊断（码 0），不属于本模块。用例断的是这份文件上本
        // 模块还报了什么：文件有解析错误时还报什么，正是三条 grammar 规则让位要钉的。
        var reported: std.ArrayList(parser.ast.Diagnostic) = .empty;
        defer reported.deinit(testing.allocator);
        for (tree.diagnostics.items) |diagnostic| {
            if (diagnostic.parse_error) continue;
            try reported.append(testing.allocator, diagnostic);
        }

        if (reported.items.len != case.expect.len) {
            std.debug.print("{s}: {d} diagnostics, expected {d}\n", .{
                case.name, reported.items.len, case.expect.len,
            });
            for (reported.items) |d| {
                std.debug.print("  {d} {s}\n", .{ d.code, d.message });
            }
            return error.UnexpectedDiagnosticCount;
        }
        for (reported.items, case.expect) |diagnostic, expected| {
            if (diagnostic.code == 0 or diagnostic.code != expected.code or
                !std.mem.eql(u8, diagnostic.message, expected.message))
            {
                std.debug.print("{s}: {d} {s}, expected {d} {s}\n", .{
                    case.name, diagnostic.code, diagnostic.message, expected.code, expected.message,
                });
                return error.UnexpectedDiagnostic;
            }
        }
    }
}

// 匿名默认导出没有名字可锚，TS2391 锚它的 `export` 关键字；具名签名仍锚名字。
test "an anonymous default export signature anchors the export keyword" {
    const shapes = [_]struct { source: []const u8, start: u32, end: u32 }{
        .{ .source = "export default function (): void;\n", .start = 0, .end = 6 },
        .{ .source = "if (true) export default function (): void;\n", .start = 10, .end = 16 },
        .{ .source = "{ export default function (): void; }\n", .start = 2, .end = 8 },
        .{ .source = "export default function f(): void;\n", .start = 24, .end = 25 },
        // 隔一条语句时报点仍在签名上，不跟着实现走
        .{
            .source = "export default function (): void;\nconst a = 0;\nexport default function () {}\n",
            .start = 0,
            .end = 6,
        },
    };
    for (shapes) |shape| {
        var tree = try parser.parse(testing.allocator, shape.source, .{ .lang = .ts });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
        var found = false;
        for (tree.diagnostics.items) |diagnostic| {
            if (diagnostic.code != 2391) continue;
            try testing.expectEqual(shape.start, diagnostic.span.start);
            try testing.expectEqual(shape.end, diagnostic.span.end);
            found = true;
        }
        try testing.expect(found);
    }
}

// 负例自证：三条只差实现这一段的源码共用一个容器，静默的那条走到的是同一条判定——
// 后两条只要把实现挪开或换成签名就会报，说明它沉默是因为实现跟上了，不是判定没跑。
test "a default signature answers by the declaration that follows it" {
    const shapes = [_]struct { source: []const u8, reports: usize }{
        .{
            .source = "export default function (): void;\nexport default function f(): void {}\n",
            .reports = 0,
        },
        .{
            .source = "export default function (): void;\nconst a = 0;\nexport default function f(): void {}\n",
            .reports = 1,
        },
        .{
            .source = "export default function (): void;\nexport default function f(): void;\n",
            .reports = 1,
        },
    };
    for (shapes) |shape| {
        var tree = try parser.parse(testing.allocator, shape.source, .{ .lang = .ts });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
        var reports: usize = 0;
        for (tree.diagnostics.items) |diagnostic| {
            if (diagnostic.code == 2391) reports += 1;
        }
        try testing.expectEqual(shape.reports, reports);
    }
}

// ambient 类字段的初值报告同一段源码：`= foo()` 没有注解时是 TS1254，有注解时是
// TS1039，只有字面量加没有注解才沉默。三条走的是同一次判定，注解就是那个分岔，
// 所以沉默的那条不是漏跑。
test "an ambient field initializer answers by its type annotation" {
    const shapes = [_]struct {
        source: []const u8,
        code: u16,
        start: u32,
        end: u32,
    }{
        .{
            .source = "declare class C { readonly p = foo(); }\n",
            .code = 1254,
            .start = 31,
            .end = 36,
        },
        .{
            .source = "declare class C { readonly p: number = foo(); }\n",
            .code = 1039,
            .start = 39,
            .end = 44,
        },
        .{
            .source = "declare class C { readonly p = 1; }\n",
            .code = 0,
            .start = 0,
            .end = 0,
        },
        .{
            .source = "declare class C { readonly p: number = 1; }\n",
            .code = 1039,
            .start = 39,
            .end = 40,
        },
    };
    for (shapes) |shape| {
        var tree = try parser.parse(testing.allocator, shape.source, .{ .lang = .ts });
        defer tree.deinit();
        var found: ?u16 = null;
        for (tree.diagnostics.items) |diagnostic| {
            if (diagnostic.code != 1039 and diagnostic.code != 1254) continue;
            try testing.expectEqual(shape.start, diagnostic.span.start);
            try testing.expectEqual(shape.end, diagnostic.span.end);
            found = diagnostic.code;
        }
        try testing.expectEqual(shape.code, found orelse 0);
    }
}
