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

/// 一条诊断的位置。
const Span = struct { start: u32, end: u32 };

/// 每条码一条，`expect` 是这条码在本文件上的位置列表；同组的正例证明判定确实走到了，
/// 反例沉默才是规则不成立而不是没跑。
fn expectCoded(
    labels: []const []const u8,
    sources: []const []const u8,
    diagnostic_code: u16,
    expect: []const []const Span,
) !void {
    for (sources, labels, expect) |source, label, spans| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
        var found: usize = 0;
        for (tree.diagnostics.items) |diagnostic| {
            if (diagnostic.code != diagnostic_code) continue;
            if (found >= spans.len) {
                std.debug.print("{s}: extra {d} at {d}\n", .{ label, diagnostic_code, diagnostic.span.start });
                return error.UnexpectedDiagnostic;
            }
            try testing.expectEqual(spans[found].start, diagnostic.span.start);
            try testing.expectEqual(spans[found].end, diagnostic.span.end);
            found += 1;
        }
        if (found != spans.len) {
            std.debug.print("{s}: {d} reports, expected {d}\n", .{ label, found, spans.len });
            for (tree.diagnostics.items) |d| {
                std.debug.print("  {d} {d}..{d} {s}\n", .{ d.code, d.span.start, d.span.end, d.message });
            }
            return error.UnexpectedDiagnostic;
        }
    }
}

// TS2387/2388：重载集合里相邻两条声明的 static 不一致。报在后一条上，锚它的名字；
// 实现位之后不再比（tsc 走到实现位就停），ambient 里一条都不报。
test "a class compares the static modifier of adjacent overload declarations" {
    const spans = [_]Span{.{ .start = 28, .end = 29 }};
    try expectCoded(
        &.{ "static 签名 + 实例实现", "实例签名 + static 实现" },
        &.{
            "class C { static m(): void; m(): void {} }\n",
            "class C { m(): void; static m(): void {} }\n",
        },
        2387,
        &.{&spans, &.{}},
    );
    const not_static = [_]Span{.{ .start = 28, .end = 29 }};
    try expectCoded(
        &.{ "实例签名 + static 实现" },
        &.{"class C { m(): void; static m(): void {} }\n"},
        2388,
        &.{&not_static},
    );
    // 反例：全 static 的合法重载集合（同一组声明进同一个符号，判定跑到了但没有可比的差异）、
    // 实现位之后的声明、以及 ambient 里的同形声明都不报
    try expectCoded(
        &.{ "合法重载集合", "实现位之后的声明", "ambient 里的重载集合" },
        &.{
            "class C { static m(): void; static m(): void {} }\n",
            "class C { static m(): void { return; }\n  m(): void; }\n",
            "declare class C { static m(): void; m(): void }\n",
        },
        2387,
        &.{ &.{}, &.{}, &.{} },
    );
}

// TS2813/2814：同名函数与 class 并进一个符号，class 不是 ambient 时两条都报。
test "a class and a function of one name answer as one symbol" {
    const merged = [_]Span{.{ .start = 35, .end = 41 }};
    try expectCoded(
        &.{"默认导出的签名与匿名 class"},
        &.{"export default function f(): void;\nexport default class {}\n"},
        2813,
        &.{&merged},
    );
    const function_side = [_]Span{.{ .start = 24, .end = 25 }};
    try expectCoded(
        &.{"默认导出的签名与匿名 class"},
        &.{"export default function f(): void;\nexport default class {}\n"},
        2814,
        &.{&function_side},
    );
    // 反例：两边都 ambient 的 .d.ts 形态（同一条判定，只在 ambient 处沉默）、
    // 以及 class 在本地而函数导出了这个名字的形态（tsc 只报导出混用）
    try expectCoded(
        &.{ "两边都 ambient", "class 本地、函数导出" },
        &.{
            "declare function f(): void;\ndeclare class f {}\n",
            "class x {}\nexport function x() {}\n",
        },
        2813,
        &.{ &.{}, &.{} },
    );
    try expectCoded(
        &.{ "两边都 ambient", "class 本地、函数导出" },
        &.{
            "declare function f(): void;\ndeclare class f {}\n",
            "class x {}\nexport function x() {}\n",
        },
        2814,
        &.{ &.{}, &.{} },
    );
}

// TS2300：同一个导出名由两条以上 `export { … }` 说明符写出。锚说明符写出的导出名。
test "a namespace export table reports duplicate specifier names" {
    const duplicated = [_]Span{
        .{ .start = 36, .end = 37 },
        .{ .start = 39, .end = 40 },
    };
    try expectCoded(
        &.{"同一个名字导出两次"},
        &.{"namespace N { const a = 1; export { a, a }; }\n"},
        2300,
        &.{&duplicated},
    );
    // 反例：两个不同的导出名；以及 body 已经导出这个名字（由 TS2484 接管，不是导出表重名）
    try expectCoded(
        &.{ "两个导出名", "body 已导出这个名字" },
        &.{
            "namespace N { const a = 1; const b = 2; export { a, b }; }\n",
            "namespace N { export const a = 1; export { a, a }; }\n",
        },
        2300,
        &.{ &.{}, &.{} },
    );
}

// TS2410：`with` 的 body 里符号都是 any。与严格的 TS1101 各一条，body 里的 `with` 不再报。
test "the with statement reports its type rule beside the strict mode one" {
    const shapes = [_]struct { source: []const u8, lang: parser.ast.Lang, reports: usize }{
        .{ .source = "with ({}) {}\n", .lang = .ts, .reports = 1 },
        .{ .source = "with (a) { with (b) {} }\n", .lang = .ts, .reports = 1 },
        // .js 里 `with` 是运行时支持的东西，tsc 不报这条
        .{ .source = "with ({}) {}\n", .lang = .js, .reports = 0 },
        .{ .source = "const o = 1;\n", .lang = .ts, .reports = 0 },
    };
    for (shapes) |shape| {
        var tree = try parser.parse(testing.allocator, shape.source, .{ .lang = shape.lang });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
        var reports: usize = 0;
        for (tree.diagnostics.items) |diagnostic| {
            if (diagnostic.code != 2410) continue;
            reports += 1;
            try testing.expectEqual(@as(u32, 0), diagnostic.span.start);
            try testing.expect(std.mem.endsWith(
                u8,
                diagnostic.message,
                "will have type 'any'.",
            ));
        }
        try testing.expectEqual(shape.reports, reports);
    }
}

// TS2702：`import x = A.B` 的 head 只表示类型。tsc 在 head 的类型里找得到 `B` 时报的是
// TS2713，所以这条只在成员表读得全、且确实没有那个名字时才发。
test "an import alias whose head is a type answers for its target members" {
    const shape = [_]Span{.{ .start = 24, .end = 25 }};
    try expectCoded(
        &.{ "空对象类型", "独立的一条 import x = A" },
        &.{
            "type A = {};\nimport x = A.B;\n",
            "type A = {};\nimport x = A;\n",
        },
        2702,
        &.{ &shape, &shape },
    );
    // 反例：类型里有这个名字（tsc 报 TS2713）；以及名字来自别的形态（interface / class /
    // 不是对象字面量的别名），成员表在本文件里读不全，一律沉默
    try expectCoded(
        &.{ "成员在", "interface", "class", "别名不是对象字面量" },
        &.{
            "type A = { B: number };\nimport x = A.B;\n",
            "interface A {}\nimport x = A.B;\n",
            "class A {}\nimport x = A.B;\n",
            "type A = number;\nimport x = A.B;\n",
        },
        2702,
        &.{ &.{}, &.{}, &.{}, &.{} },
    );
}

// TS2784：`get` / `set` 访问器不能声明 `this` 参数。class 与对象字面量同一条判定，锚那个
// `this` 参数；普通函数与方法的 `this` 参数是合法的。
test "an accessor cannot declare a this parameter" {
    const class_get = [_]Span{.{ .start = 16, .end = 23 }};
    try expectCoded(
        &.{ "class getter", "class setter" },
        &.{
            "class C { get a(this: C): number { return 1 } }\n",
            "class C { set d(this: C, v: number) {} }\n",
        },
        2784,
        &.{ &class_get, &class_get },
    );
    const object_set = [_]Span{.{ .start = 18, .end = 27 }};
    try expectCoded(
        &.{ "对象字面量 setter", "对象字面量 getter" },
        &.{
            "const o = { set d(this: any, v: number) {} };\n",
            "const o = { get a(this: any): number { return 1 } };\n",
        },
        2784,
        &.{ &object_set, &object_set },
    );
    // 反例：函数与方法的 `this` 参数是合法的
    try expectCoded(
        &.{ "普通函数", "方法" },
        &.{
            "function f(this: number) {}\n",
            "class C { m(this: C) {} }\n",
        },
        2784,
        &.{ &.{}, &.{} },
    );
}
