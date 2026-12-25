const std = @import("std");
const parser = @import("parser");

const ast = parser.ast;
const testing = std.testing;
const private_message = "Private identifiers are not allowed outside class bodies";

test "interface private property and method keys report TS18016 without bindings" {
    var tree = try parser.parse(
        testing.allocator,
        "interface I { #p: number; #m<T>(x: T): T; x: number; }",
        .{ .lang = .ts },
    );
    defer tree.deinit();

    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    for (tree.diagnostics.items) |diagnostic| {
        try testing.expectEqual(@as(u16, 18016), diagnostic.code);
        try testing.expectEqual(ast.Layer.syntax, diagnostic.layer);
        try testing.expectEqualStrings(private_message, diagnostic.message);
    }
    try testing.expectEqual(@as(u32, 14), tree.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 16), tree.diagnostics.items[0].span.end);
    try testing.expectEqual(@as(u32, 26), tree.diagnostics.items[1].span.start);
    try testing.expectEqual(@as(u32, 41), tree.diagnostics.items[1].span.end);

    var saw_property = false;
    var saw_method = false;
    for (tree.nodes.items(.data)) |data| switch (data) {
        .ts_property_signature => |signature| {
            if (tree.data(signature.key) == .private_identifier) {
                try testing.expectEqualStrings("p", tree.string(tree.data(signature.key).private_identifier.name));
                saw_property = true;
            }
        },
        .ts_method_signature => |signature| {
            if (tree.data(signature.key) == .private_identifier) {
                try testing.expectEqualStrings("m", tree.string(tree.data(signature.key).private_identifier.name));
                saw_method = true;
            }
        },
        else => {},
    };
    try testing.expect(saw_property);
    try testing.expect(saw_method);
}

test "interface private key boundaries keep type literals and accessors on the parent path" {
    var type_tree = try parser.parse(
        testing.allocator,
        "type T = { #p: number; x: number };",
        .{ .lang = .ts },
    );
    defer type_tree.deinit();
    try testing.expect(type_tree.hasErrors());
    try testing.expectEqualStrings("Expected a type member name, but found '#p'", type_tree.diagnostics.items[0].message);

    var accessor_tree = try parser.parse(
        testing.allocator,
        "interface I { get #g(): number; }",
        .{ .lang = .ts },
    );
    defer accessor_tree.deinit();
    try testing.expect(accessor_tree.hasErrors());
    for (accessor_tree.diagnostics.items) |diagnostic| {
        try testing.expect(diagnostic.code != 18016);
    }

    for ([_][]const u8{
        "interface I { readonly #p: number; }",
        "interface I { readonly #m(): void; }",
        "interface I { readonly #\\u0070: number; }",
    }) |source| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
        defer tree.deinit();
        try testing.expect(tree.hasErrors());
        for (tree.diagnostics.items) |diagnostic| {
            try testing.expect(diagnostic.code != 18016);
        }
    }
}
