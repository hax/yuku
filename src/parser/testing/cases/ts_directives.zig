//! `@ts-ignore` / `@ts-expect-error` 的抑制口径，对着 tsc 7.1.1-rc 的实测结果钉。
//!
//! 每个「不抑制」的用例都配一条同形态的对照，证明沉默来自判定答了「这一行没被覆盖」，
//! 而不是指令根本没被认出来：把对照里的那行挪掉或改一处形态，诊断就消失。

const std = @import("std");
const parser = @import("parser");

const ast = parser.ast;
const testing = std.testing;

const Options = parser.Options;

fn expectCodes(source: []const u8, options: Options, expected: []const u16) !void {
    var tree = try parser.parse(testing.allocator, source, options);
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    if (tree.diagnostics.items.len != expected.len) {
        std.debug.print("{d} diagnostics, expected {d}:\n", .{
            tree.diagnostics.items.len, expected.len,
        });
        for (tree.diagnostics.items) |d| {
            std.debug.print("  [{d}..{d}] {d} {s}\n", .{ d.span.start, d.span.end, d.code, d.message });
        }
        return error.UnexpectedDiagnosticCount;
    }
    for (tree.diagnostics.items, expected) |d, code| try testing.expectEqual(code, d.code);
}

const script: Options = .{ .lang = .ts, .source_type = .script };

// tsc：`@ts-ignore` 压下一行的语义诊断（这是语料里 with 假阳性的原形态）
test "a directive suppresses the next line's diagnostic" {
    try expectCodes(
        "declare var x: any;\n// @ts-ignore\nwith (x) {}\n",
        script,
        &.{},
    );
    try expectCodes("declare var x: any;\nwith (x) {}\n", script, &.{2410});
}

// 行尾的 `//` 指令压的是下一行，不是它自己所在的那一行
test "a trailing line directive covers the following line only" {
    try expectCodes(
        "declare var x: any;\nwith (x) {} // @ts-ignore\nwith (x) {}\n",
        script,
        &.{2410},
    );
}

// 空行和别的 `//` 注释都不打断，块注释行（哪怕只有 `*/`）打断
test "blank and line comment gaps keep the directive in force" {
    try expectCodes(
        "declare var x: any;\n// @ts-ignore\n\n// note\nwith (x) {}\n",
        script,
        &.{},
    );
    try expectCodes(
        "declare var x: any;\n// @ts-ignore\n/* note */\nwith (x) {}\n",
        script,
        &.{2410},
    );
    // 同一条指令，注释与代码同行的形态仍然压得住
    try expectCodes(
        "declare var x: any;\n// @ts-ignore\n/* note */ with (x) {}\n",
        script,
        &.{},
    );
}

// 块注释只看最后一行：指令在最后一行才算，独占一行的 `*/` 收尾不算
test "a block directive is read from its last line" {
    try expectCodes(
        "declare var x: any;\n/*\n @ts-ignore */\nwith (x) {}\n",
        script,
        &.{},
    );
    try expectCodes(
        "declare var x: any;\n/*\n @ts-ignore\n*/\nwith (x) {}\n",
        script,
        &.{2410},
    );
    try expectCodes("declare var x: any;\n/* note @ts-ignore */\nwith (x) {}\n", script, &.{2410});
}

// 指令和代码同行时，覆盖的是下一行；自己那一行的诊断照报
test "a block directive before code covers the following line only" {
    try expectCodes("declare var x: any;\n/* @ts-ignore */ with (x) {}\n", script, &.{2410});
    try expectCodes(
        "declare var x: any;\n/* @ts-ignore */ declare var z: number;\nwith (x) {}\n",
        script,
        &.{},
    );
}

// `///` 与 `//` 一样认，`//` 后面不留空格也认
test "line directive forms" {
    try expectCodes("declare var x: any;\n// @ts-ignore\nwith (x) {}\n", script, &.{});
    try expectCodes("declare var x: any;\n//@ts-ignore\nwith (x) {}\n", script, &.{});
    try expectCodes("declare var x: any;\n/// @ts-ignore\nwith (x) {}\n", script, &.{});
    // 注释之外的同样文本不是指令
    try expectCodes("declare var x: any;\nvar s = \"// @ts-ignore\";\nwith (x) {}\n", script, &.{2410});
}

// 覆盖范围只有一行
test "a directive covers one line" {
    try expectCodes(
        "declare var x: any;\n// @ts-ignore\nwith (x) {}\nwith (x) {}\n",
        script,
        &.{2410},
    );
}

// 被覆盖行上的每一条语义诊断都压
test "a directive suppresses every diagnostic of the covered line" {
    try expectCodes("declare var x: any;\nwith (x) {} with (x) {}\n", script, &.{ 2410, 2410 });
    try expectCodes("declare var x: any;\n// @ts-ignore\nwith (x) {} with (x) {}\n", script, &.{});
}

// 同一行的解析诊断不受影响：同一条指令压掉语义诊断，解析诊断留着
test "a directive leaves parse diagnostics alone" {
    var tree = try parser.parse(
        testing.allocator,
        "declare var x: any;\n// @ts-ignore\nwith (x) {} let y: = 1;\n",
        script,
    );
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    // `with` 的 TS2410 被压掉，同行 `let y: = 1` 的解析诊断留着
    try testing.expect(tree.diagnostics.items[0].parse_error);

    var string = try parser.parse(testing.allocator, "// @ts-ignore\nlet s = \"abc;\n", script);
    defer string.deinit();
    _ = try parser.semantic.analyze(&string, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), string.diagnostics.items.len);
    try testing.expect(string.diagnostics.items[0].parse_error);
}

// 严格模式下的数字字面量早期错误由检查层判、却落在 tsc 的解析诊断里，抑制不了
test "strict mode numeric early errors stay" {
    const module: Options = .{ .lang = .ts, .source_type = .module };
    try expectCodes("export {};\n// @ts-ignore\nlet a = 010;\n", module, &.{0});
    try expectCodes("export {};\n// @ts-ignore\nlet s = \"\\01\";\n", module, &.{0});
    // 对照：同一条指令压得掉同文件里的语义诊断
    try expectCodes("export {};\n// @ts-ignore\nwith (globalThis) {}\n", module, &.{});
}

test "comment directives keep JavaScript decorator diagnostics only" {
    const js_module: Options = .{ .lang = .js, .source_type = .module };
    const js_body = "@dec() function f() {} with (globalThis) {}\n";
    const ts_head = "declare const d: any;\n";
    const ts_body = "@d let x = 0;\n";
    inline for (.{ "", "// @ts-ignore\n", "// @ts-expect-error\n" }) |directive| {
        var tree = try parser.parse(testing.allocator, directive ++ js_body, js_module);
        defer tree.deinit();
        try parser.semantic.check(&tree);
        const diagnostics = tree.diagnostics.items;
        // 同行的严格模式 `with` 诊断消失，证明指令确实覆盖了 TS1206 所在行。
        try testing.expectEqual(@as(usize, if (directive.len == 0) 2 else 1), diagnostics.len);
        const decorator = diagnostics[0];
        try testing.expectEqual(@as(u16, 1206), decorator.code);
        try testing.expectEqual(ast.Span{ .start = directive.len, .end = directive.len + 6 }, decorator.span);
        try testing.expectEqualStrings("Decorators are not valid here.", decorator.message);
        try testing.expect(!decorator.parse_error);
        if (directive.len == 0) {
            try testing.expectEqualStrings("'with' statements are not allowed in strict mode.", diagnostics[1].message);
        }
        try expectCodes(ts_head ++ directive ++ ts_body, script, if (directive.len == 0) &.{1206} else &.{});
    }
}

// `@ts-expect-error` 的抑制面与 `@ts-ignore` 相同
test "expect error suppresses the same way" {
    try expectCodes("declare var x: any;\n// @ts-expect-error\nwith (x) {}\n", script, &.{});
    try expectCodes("declare var x: any;\n// @ts-expect-error reason text\nwith (x) {}\n", script, &.{});
}

// 语言不参与判定：脚本与模块、ts 与 js 都按同一条规则压
test "directives apply to every language" {
    const js_module: Options = .{ .lang = .js, .source_type = .module };
    try expectCodes("export {};\nwith (globalThis) {}\n", js_module, &.{0});
    try expectCodes("export {};\n// @ts-ignore\nwith (globalThis) {}\n", js_module, &.{});
    try expectCodes(
        "declare var x: any;\r\n// @ts-ignore\r\nwith (x) {}\r\n",
        script,
        &.{},
    );
    try expectCodes("declare var x: any;\n// @ts-ignore\n", script, &.{});
}
