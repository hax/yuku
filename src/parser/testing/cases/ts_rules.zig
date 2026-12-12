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
            .{ .message = "Duplicate identifier 'a'", .code = 2300 },
            .{
                .message = "An object literal cannot have multiple get/set accessors with the same name.",
                .code = 1118,
            },
            .{ .message = "Duplicate identifier 'a'", .code = 2300 },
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
            .{ .message = "Duplicate identifier 'm'", .code = 2300 },
            .{ .message = "Duplicate identifier 'm'", .code = 2300 },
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
    // 匿名默认导出记在 `default` 符号上：最后一条 default 函数声明还是没有 body
    // 的签名时才报，锚 `export` 关键字。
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
};

test "ts_rules diagnostics carry the tsc code of their rule" {
    for (cases) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{ .lang = .ts });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });

        if (tree.diagnostics.items.len != case.expect.len) {
            std.debug.print("{s}: {d} diagnostics, expected {d}\n", .{
                case.name, tree.diagnostics.items.len, case.expect.len,
            });
            for (tree.diagnostics.items) |d| {
                std.debug.print("  {d} {s}\n", .{ d.code, d.message });
            }
            return error.UnexpectedDiagnosticCount;
        }
        for (tree.diagnostics.items, case.expect) |diagnostic, expected| {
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
