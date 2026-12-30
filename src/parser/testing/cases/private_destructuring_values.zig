const std = @import("std");
const parser = @import("parser");

const ast = parser.ast;
const testing = std.testing;
const private_message = "Private identifiers are not allowed outside class bodies";

fn countBindings(tree: *const ast.Tree, name: []const u8) usize {
    var count: usize = 0;
    for (tree.nodes.items(.data)) |data| switch (data) {
        .binding_identifier => |binding| if (std.mem.eql(u8, tree.string(binding.name), name)) {
            count += 1;
        },
        else => {},
    };
    return count;
}

fn count18016(tree: *const ast.Tree) usize {
    var count: usize = 0;
    for (tree.diagnostics.items) |diagnostic| {
        if (diagnostic.code == 18016) count += 1;
    }
    return count;
}

test "direct const destructuring private values normalize once" {
    for ([_][]const u8{
        "const [#x] = arr;",
        "const {p: #x = 1} = obj;",
        "const [[#x=1]=[]]=[];",
        "const [...#x] = arr;",
        "const {p: [#x]} = arr;",
    }) |source| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
        defer tree.deinit();

        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const diagnostic = tree.diagnostics.items[0];
        try testing.expectEqual(@as(u16, 18016), diagnostic.code);
        try testing.expectEqual(ast.Layer.syntax, diagnostic.layer);
        try testing.expectEqualStrings(private_message, diagnostic.message);
        try testing.expectEqual(@as(?[]const u8, null), diagnostic.help);
        try testing.expectEqual(@as(usize, 1), countBindings(&tree, "#x"));
    }
}

test "same-leaf repeated assignable reports leave one TS18016 and RHS/key stay parent" {
    var nested = try parser.parse(
        testing.allocator,
        "const [[#x=1]=[]]=[];\nconst tail=1;",
        .{ .lang = .ts },
    );
    defer nested.deinit();
    try testing.expectEqual(@as(usize, 1), count18016(&nested));
    try testing.expectEqual(@as(usize, 1), countBindings(&nested, "#x"));
    try testing.expectEqual(@as(usize, 1), countBindings(&nested, "tail"));

    var rhs = try parser.parse(
        testing.allocator,
        "const [#x=(#z=2),#y]=arr;",
        .{ .lang = .ts },
    );
    defer rhs.deinit();
    try testing.expectEqual(@as(usize, 2), count18016(&rhs));
    try testing.expectEqual(@as(usize, 1), countBindings(&rhs, "#x"));
    try testing.expectEqual(@as(usize, 1), countBindings(&rhs, "#y"));
    try testing.expectEqual(@as(usize, 0), countBindings(&rhs, "#z"));
    try testing.expectEqualStrings(
        "The left-hand side of an assignment expression must be a variable or a property access",
        rhs.diagnostics.items[2].message,
    );

    var key = try parser.parse(
        testing.allocator,
        "const { [#k]: #z } = arr;",
        .{ .lang = .ts },
    );
    defer key.deinit();
    try testing.expectEqual(@as(usize, 1), count18016(&key));
    try testing.expectEqual(@as(usize, 1), countBindings(&key, "#z"));
    try testing.expectEqual(@as(usize, 0), countBindings(&key, "#k"));
    try testing.expect(key.diagnostics.items[0].code != 18016);
}

test "scope negatives and escapes leave the parent diagnostics and private leaves" {
    const Source = struct { source: []const u8, lang: ast.Lang = .ts };
    for ([_]Source{
        .{ .source = "let [#x] = arr;" },
        .{ .source = "var [#x] = arr;" },
        .{ .source = "for (const [#x] of xs) {}" },
        .{ .source = "([#x] = arr);" },
        .{ .source = "#x += 1;" },
        .{ .source = "const [#\\u0078] = arr;" },
        .{ .source = "declare namespace N { const [#x]=arr; }" },
        .{ .source = "declare const [#x]: any;" },
        .{ .source = "const [#x]=arr;", .lang = .dts },
    }) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{ .lang = case.lang });
        defer tree.deinit();
        try testing.expect(tree.hasErrors());
        try testing.expectEqual(@as(usize, 0), count18016(&tree));
        try testing.expectEqual(@as(usize, 0), countBindings(&tree, "#x"));
    }
}

test "successful rewind trials do not leave stale origins" {
    for ([_][]const u8{
        "const z=async(x=()=>{const [#x=1]=arr; return 1;}); const after=1;",
        "type T = ([a=()=>{const [#x=1]=arr;return 0;}]: any)=>void; const untouched=1;",
    }) |source| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), count18016(&tree));
    }
}

test "typed annotation and failed owner keep their existing tree boundary" {
    var loop_body = try parser.parse(
        testing.allocator,
        "for (let i = 0; i < 1; i++) { const [#x] = arr; }\nconst tail = 1;",
        .{ .lang = .ts },
    );
    defer loop_body.deinit();
    try testing.expectEqual(@as(usize, 1), count18016(&loop_body));
    try testing.expectEqual(@as(usize, 1), countBindings(&loop_body, "#x"));
    try testing.expectEqual(@as(usize, 1), countBindings(&loop_body, "tail"));

    var typed = try parser.parse(
        testing.allocator,
        "const [#x]: number = arr;\nconst tail = 1;",
        .{ .lang = .ts },
    );
    defer typed.deinit();
    try testing.expectEqual(@as(usize, 1), count18016(&typed));
    try testing.expectEqual(@as(usize, 1), countBindings(&typed, "#x"));
    try testing.expectEqual(@as(usize, 1), countBindings(&typed, "tail"));

    var bad = try parser.parse(
        testing.allocator,
        "const [#x]: ;\nconst tail = 1;",
        .{ .lang = .ts },
    );
    defer bad.deinit();
    try testing.expectEqual(@as(usize, 0), count18016(&bad));
    try testing.expectEqual(@as(usize, 0), countBindings(&bad, "#x"));
    try testing.expectEqual(@as(usize, 1), countBindings(&bad, "tail"));

    var sep = try parser.parse(
        testing.allocator,
        "const [#x] = arr, ;\nconst after=1;",
        .{ .lang = .ts },
    );
    defer sep.deinit();
    try testing.expectEqual(@as(usize, 0), count18016(&sep));
    try testing.expectEqual(@as(usize, 0), countBindings(&sep, "#x"));
    try testing.expectEqual(@as(usize, 1), countBindings(&sep, "after"));
}
