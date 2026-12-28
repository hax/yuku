const std = @import("std");
const parser = @import("parser");
const testing = std.testing;

test "generator computed-key recovery shares the ordinary key depth threshold" {
    const oracle_source = "class C { *[x]() {} }";
    const annotated_sources = [_][]const u8{
        "class C { *[x: string]() {} }",
        "class C { *[x: Array<Array<string>>]() {} }",
    };
    for (annotated_sources) |source| {
        for (0..16) |depth| {
            var oracle = try parser.parse(testing.allocator, oracle_source, .{
                .lang = .ts,
                .max_depth = @intCast(depth),
            });
            defer oracle.deinit();
            var annotated = try parser.parse(testing.allocator, source, .{
                .lang = .ts,
                .max_depth = @intCast(depth),
            });
            defer annotated.deinit();

            const oracle_ok = !oracle.hasErrors();
            const recovered = annotated.diagnostics.items.len == 1 and std.mem.startsWith(
                u8,
                annotated.diagnostics.items[0].message,
                "A computed property name cannot have a type annotation",
            );
            // A direct leaf from the failed index-signature path must never
            // succeed below the depth where ordinary `*[x]` parsing can run.
            if (recovered) try testing.expect(oracle_ok);
        }
    }
}

test "a low max_depth stops before recovery at the type's depth boundary" {
    const oracle_source = "class C { *[x]() {} }";
    const annotated_source = "class C { *[x: string]() {} }";
    for (0..2) |depth| {
        var oracle = try parser.parse(testing.allocator, oracle_source, .{ .lang = .ts, .max_depth = @intCast(depth) });
        defer oracle.deinit();
        var annotated = try parser.parse(testing.allocator, annotated_source, .{ .lang = .ts, .max_depth = @intCast(depth) });
        defer annotated.deinit();
        try testing.expectEqual(@as(usize, 1), oracle.diagnostics.items.len);
        try testing.expectEqualStrings("Code is nested too deeply to parse", oracle.diagnostics.items[0].message);
        try testing.expectEqual(@as(usize, 1), annotated.diagnostics.items.len);
        try testing.expectEqualStrings("Code is nested too deeply to parse", annotated.diagnostics.items[0].message);
    }
    var annotated = try parser.parse(testing.allocator, annotated_source, .{ .lang = .ts, .max_depth = 2 });
    defer annotated.deinit();
    try testing.expectEqual(@as(usize, 1), annotated.diagnostics.items.len);
    try testing.expect(std.mem.startsWith(u8, annotated.diagnostics.items[0].message, "A computed property name cannot have a type annotation"));
    try testing.expectEqual(@as(usize, 1), annotated.extra(annotated.data(annotated.root).program.body).len);
}
