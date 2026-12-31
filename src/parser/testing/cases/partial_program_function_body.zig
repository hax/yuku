const std = @import("std");
const parser = @import("parser");
const ast = parser.ast;
const testing = std.testing;

fn programBody(tree: *const ast.Tree) []const ast.NodeIndex {
    return tree.extra(tree.data(tree.root).program.body);
}

fn expectFunctionType(tree: *const ast.Tree, index: usize, kind: ast.FunctionType) !ast.Function {
    const data = tree.data(programBody(tree)[index]);
    try testing.expect(data == .function);
    try testing.expectEqual(kind, data.function.type);
    return data.function;
}

test "U1 clean direct program function at EOF gets its body back" {
    const Source = struct { source: []const u8, lang: ast.Lang = .ts };
    for ([_]Source{
        .{ .source = "function f<T>(a: T): T {\n  let x = 1;\n  return a;" },
        .{ .source = "function f() {\n  let x = 1;", .lang = .js },
        .{ .source = "function* f() {\n  let x = 1;" },
        .{ .source = "function f() { /*x*/" },
    }) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{ .lang = case.lang });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        try testing.expect(std.mem.indexOf(u8, tree.diagnostics.items[0].message, "Expected '}' to close") != null);
        const function = try expectFunctionType(&tree, 0, .function_declaration);
        try testing.expect(function.body != .null);
        try testing.expectEqual(ast.NodeTag.function_body, std.meta.activeTag(tree.data(function.body)));
    }
}

test "U1 keeps pending names and rejects deferred/header/nested/invalid EOF" {
    var pending = try parser.parse(
        testing.allocator,
        "({ a = 1 });\nfunction f() {\n  let x = 1;",
        .{ .lang = .ts },
    );
    defer pending.deinit();
    try testing.expectEqual(@as(usize, 2), pending.diagnostics.items.len);
    _ = try expectFunctionType(&pending, 1, .function_declaration);

    var deferred = try parser.parse(
        testing.allocator,
        "function f() {\n  const x = 1;\n  ({ a = 1 });",
        .{ .lang = .ts },
    );
    defer deferred.deinit();
    try testing.expectEqual(@as(usize, 2), deferred.diagnostics.items.len);
    const deferred_function = try expectFunctionType(&deferred, 0, .ts_declare_function);
    try testing.expectEqual(ast.NodeIndex.null, deferred_function.body);

    var header_js = try parser.parse(testing.allocator, "function f()", .{ .lang = .js });
    defer header_js.deinit();
    try testing.expectEqual(@as(usize, 1), header_js.diagnostics.items.len);
    _ = try expectFunctionType(&header_js, 0, .ts_declare_function);

    var header_ts = try parser.parse(testing.allocator, "function f()", .{ .lang = .ts });
    defer header_ts.deinit();
    try testing.expectEqual(@as(usize, 0), header_ts.diagnostics.items.len);
    _ = try expectFunctionType(&header_ts, 0, .ts_declare_function);

    var nested_invalid = try parser.parse(
        testing.allocator,
        "function f() { function g() {",
        .{ .lang = .ts },
    );
    defer nested_invalid.deinit();
    try testing.expectEqual(@as(usize, 2), nested_invalid.diagnostics.items.len);
    try testing.expectEqual(ast.NodeIndex.null, (try expectFunctionType(&nested_invalid, 0, .ts_declare_function)).body);

    var invalid_token = try parser.parse(testing.allocator, "function f() { ]", .{ .lang = .ts });
    defer invalid_token.deinit();
    try testing.expectEqual(@as(usize, 2), invalid_token.diagnostics.items.len);
    try testing.expectEqual(ast.NodeIndex.null, (try expectFunctionType(&invalid_token, 0, .ts_declare_function)).body);
}

test "U1 repairs only the direct program function and keeps successors" {
    var second = try parser.parse(
        testing.allocator,
        "function f() {}\nfunction g() {",
        .{ .lang = .ts },
    );
    defer second.deinit();
    try testing.expectEqual(@as(usize, 1), second.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 2), programBody(&second).len);
    _ = try expectFunctionType(&second, 0, .function_declaration);
    _ = try expectFunctionType(&second, 1, .function_declaration);

    var nested_valid = try parser.parse(
        testing.allocator,
        "function f() { function g() {}",
        .{ .lang = .ts },
    );
    defer nested_valid.deinit();
    try testing.expectEqual(@as(usize, 1), nested_valid.diagnostics.items.len);
    const outer = try expectFunctionType(&nested_valid, 0, .function_declaration);
    try testing.expectEqual(@as(usize, 1), nested_valid.extra(nested_valid.data(outer.body).function_body.body).len);
    const inner = nested_valid.data(nested_valid.extra(nested_valid.data(outer.body).function_body.body)[0]);
    try testing.expect(inner == .function and inner.function.type == .function_declaration);
}

test "U1 lexical error after a brace and excluded owners keep parent behavior" {
    // `}` is a real current token at expect time; the unrelated lexer error must
    // not be mistaken for a missing-close EOF event.
    var lexical = try parser.parse(testing.allocator, "function f() {} \"", .{ .lang = .ts });
    defer lexical.deinit();
    try testing.expectEqual(@as(usize, 2), lexical.diagnostics.items.len);
    try testing.expectEqual(ast.NodeIndex.null, (try expectFunctionType(&lexical, 0, .ts_declare_function)).body);

    var exported = try parser.parse(testing.allocator, "export function f() {", .{ .lang = .ts });
    defer exported.deinit();
    try testing.expectEqual(@as(usize, 1), exported.diagnostics.items.len);
    const exported_data = exported.data(programBody(&exported)[0]);
    try testing.expect(exported_data == .export_named_declaration);
    const exported_declaration = exported.data(exported_data.export_named_declaration.declaration);
    try testing.expect(exported_declaration == .function);
    try testing.expectEqual(ast.FunctionType.ts_declare_function, exported_declaration.function.type);

    var async_fn = try parser.parse(testing.allocator, "async function f() {", .{ .lang = .ts });
    defer async_fn.deinit();
    try testing.expectEqual(@as(usize, 1), async_fn.diagnostics.items.len);
    try testing.expectEqual(ast.NodeIndex.null, (try expectFunctionType(&async_fn, 0, .ts_declare_function)).body);
}

test "U1 allocation failures return OutOfMemory" {
    for ([_][]const u8{
        "function f() {",
        "function f() { const x = 1;",
        "export function f() {",
        "const f = function() {",
    }) |source| {
        var index: usize = 0;
        while (true) : (index += 1) {
            var failing: std.testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = index });
            var tree = parser.parse(failing.allocator(), source, .{ .lang = .ts }) catch |err| {
                try testing.expectEqual(error.OutOfMemory, err);
                continue;
            };
            defer tree.deinit();
            try testing.expect(!failing.has_induced_failure);
            break;
        }
    }
}
