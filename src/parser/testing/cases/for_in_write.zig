//! `for...in` 的 TS 解构图案头只报 TS2491：由头转成图案产生的写位诊断在 TS 语言下
//! 一律不报，JS/JSX 保留；显式默认值、`for...of`、非图案头与声明位都不受这张闸门影响。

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

const for_in_destructuring =
    "The left-hand side of a 'for...in' statement cannot be a destructuring pattern.";
const assignment_target =
    "The left-hand side of an assignment expression must be a variable or a property access.";
const optional_write =
    "The left-hand side of an assignment expression may not be an optional property access.";
const only_assign_default =
    "Only '=' can assign a default value in a destructuring pattern";
const paren_target =
    "A parenthesized assignment target must be a variable or a property access";
const binding_pattern =
    "Binding patterns can only contain identifiers and nested patterns";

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

const cases = [_]Case{
    // 负例：TS 下 `[a + b]`、`{...1}`、`[a += 1]` 与括号包裹的元素都由图案转换报过写位，
    // 这里只剩 TS2491；同形状的 JS 正例在下面证明这些写位确实被判定到了。
    .{
        .name = "ts pattern head writes are silent",
        .source =
        \\declare const a: any, b: any;
        \\for ([a + b] in a) {}
        \\for ({...1} in a) {}
        \\for ([a += 1] in a) {}
        \\for ([(a + b)] in a) {}
        \\
        ,
        .expect = &.{
            .{ .code = 2491, .start = 35, .end = 42, .message = for_in_destructuring },
            .{ .code = 2491, .start = 57, .end = 63, .message = for_in_destructuring },
            .{ .code = 2491, .start = 78, .end = 86, .message = for_in_destructuring },
            .{ .code = 2491, .start = 101, .end = 110, .message = for_in_destructuring },
        },
    },
    .{
        .name = "tsx pattern head writes are silent",
        .source =
        \\var a = {}, b = 1;
        \\for ([a + b] in a) {}
        \\for ({...1} in a) {}
        \\
        ,
        .lang = .tsx,
        .expect = &.{
            .{ .code = 2491, .start = 24, .end = 31, .message = for_in_destructuring },
            .{ .code = 2491, .start = 46, .end = 52, .message = for_in_destructuring },
        },
    },
    .{
        // 正例：JS 语言下同一批写位都保留，闸门只按 TS 语言分档
        .name = "js pattern head writes are kept",
        .source =
        \\var a = {}, b = 1;
        \\for ([a + b] in a) {}
        \\for ({...1} in a) {}
        \\for ([a += 1] in a) {}
        \\
        ,
        .lang = .js,
        .expect = &.{
            .{ .code = 0, .start = 25, .end = 30, .message = assignment_target },
            .{ .code = 0, .start = 50, .end = 51, .message = assignment_target },
            .{ .code = 0, .start = 68, .end = 74, .message = only_assign_default },
        },
    },
    .{
        .name = "jsx pattern head writes are kept",
        .source =
        \\var a = {}, b = 1;
        \\for ([a + b] in a) {}
        \\for ({...1} in a) {}
        \\
        ,
        .lang = .jsx,
        .expect = &.{
            .{ .code = 0, .start = 25, .end = 30, .message = assignment_target },
            .{ .code = 0, .start = 50, .end = 51, .message = assignment_target },
        },
    },
    .{
        // 正例：显式 `=` 默认值的 2779 来自表达式那一遍，转换时不再压掉
        .name = "ts explicit default write is kept",
        .source =
        \\declare const a: any;
        \\for ([a?.b = 1] in a) {}
        \\for ([a = 1] in a) {}
        \\
        ,
        .expect = &.{
            .{ .code = 2779, .start = 28, .end = 32, .message = optional_write },
            .{ .code = 2491, .start = 27, .end = 37, .message = for_in_destructuring },
            .{ .code = 2491, .start = 52, .end = 59, .message = for_in_destructuring },
        },
    },
    .{
        // 正例：`for...of` 头仍按赋值目标报写位
        .name = "ts for-of writes are kept",
        .source =
        \\declare const a: any, b: any;
        \\for ([a + b] of a) {}
        \\for ({...1} of a) {}
        \\
        ,
        .expect = &.{
            .{ .code = 0, .start = 36, .end = 41, .message = assignment_target },
            .{ .code = 0, .start = 61, .end = 62, .message = assignment_target },
        },
    },
    .{
        // 正例：非图案头（括号头与断言包住的数组）照旧报写位，不被解构头的闸门波及
        .name = "ts non-pattern heads keep their writes",
        .source =
        \\declare const a: any, b: any;
        \\for (a + b in a) {}
        \\for ((a + b) in a) {}
        \\for ([a] as any in a) {}
        \\
        ,
        .expect = &.{
            .{ .code = 0, .start = 35, .end = 40, .message = assignment_target },
            .{ .code = 0, .start = 55, .end = 62, .message = paren_target },
            .{ .code = 0, .start = 77, .end = 87, .message = assignment_target },
        },
    },
    .{
        // 正例：声明位仍是绑定图案的解析错，不跟行为目标闸门
        .name = "ts binding head keeps its parse error",
        .source =
        \\declare const a: any, b: any;
        \\for (const [a + b] in a) {}
        \\
        ,
        .expect = &.{
            .{ .code = 0, .start = 42, .end = 47, .message = binding_pattern },
        },
    },
};

test "for-in pattern heads silence write positions only in TypeScript" {
    for (cases) |case| try expectDiagnostics(case);
}

fn expectNodeTag(tree: *const ast.Tree, index: ast.NodeIndex, comptime tag: ast.NodeTag) !void {
    switch (tree.data(index)) {
        tag => {},
        else => return error.UnexpectedNodeTag,
    }
}

// 负例自证：TS 与 JS 跑的是同一份源码与同一个转换入口，图案节点都已建出来；TS 侧沉默到
// 只剩 TS2491，而 JS 侧对同样的元素报了写位，说明判定确实走到了写位报告并被语言闸门放过。
test "the for-in write gate is reached and only its language half silences it" {
    const source = "var a = {}, b = 1;\nfor ([a + b] in a) {}\nfor ({...1} in a) {}\n";

    var ts = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer ts.deinit();
    _ = try parser.semantic.analyze(&ts, .{ .check = true });
    try testing.expectEqual(@as(usize, 2), ts.diagnostics.items.len);
    for (ts.diagnostics.items) |d| try testing.expectEqual(@as(u16, 2491), d.code);
    const ts_body = ts.extra(ts.data(ts.root).program.body);
    try expectNodeTag(&ts, ts.data(ts_body[1]).for_in_statement.left, .array_pattern);
    try expectNodeTag(&ts, ts.data(ts_body[2]).for_in_statement.left, .object_pattern);

    var js = try parser.parse(testing.allocator, source, .{ .lang = .js });
    defer js.deinit();
    _ = try parser.semantic.analyze(&js, .{ .check = true });
    try testing.expectEqual(@as(usize, 2), js.diagnostics.items.len);
    try testing.expectEqualStrings(assignment_target, js.diagnostics.items[0].message);
    try testing.expectEqualStrings(assignment_target, js.diagnostics.items[1].message);
    const js_body = js.extra(js.data(js.root).program.body);
    try expectNodeTag(&js, js.data(js_body[1]).for_in_statement.left, .array_pattern);
    try expectNodeTag(&js, js.data(js_body[2]).for_in_statement.left, .object_pattern);
}
