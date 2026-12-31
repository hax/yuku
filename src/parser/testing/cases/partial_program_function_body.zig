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

fn expectExportedFunction(tree: *const ast.Tree, index: usize, kind: ast.FunctionType) !ast.Function {
    const export_data = tree.data(programBody(tree)[index]);
    try testing.expect(export_data == .export_named_declaration);
    const declaration_data = tree.data(export_data.export_named_declaration.declaration);
    try testing.expect(declaration_data == .function);
    try testing.expectEqual(kind, declaration_data.function.type);
    return declaration_data.function;
}

test "U1 clean direct program function at EOF gets its body back" {
    const Source = struct { source: []const u8, lang: ast.Lang = .ts };
    for ([_]Source{
        .{ .source = "function f<T>(a: T): T {\n  let x = 1;\n  return a;" },
        .{ .source = "function f() {\n  let x = 1;", .lang = .js },
        .{ .source = "function* f() {\n  let x = 1;" },
        .{ .source = "function f() { /*x*/" },
        .{ .source = "function eval() {\n  let x = 1;" },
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

    var async_fn = try parser.parse(testing.allocator, "async function f() {", .{ .lang = .ts });
    defer async_fn.deinit();
    try testing.expectEqual(@as(usize, 1), async_fn.diagnostics.items.len);
    try testing.expectEqual(ast.NodeIndex.null, (try expectFunctionType(&async_fn, 0, .ts_declare_function)).body);
}

test "U1 repairs literal top-level module named function exports" {
    const Source = struct { source: []const u8, generator: bool = false };
    for ([_]Source{
        .{ .source = "export function f() {" },
        .{ .source = "export function f() { const x = 1; return x;" },
        .{ .source = "export function f<T>(x: T): T { return x;" },
        .{ .source = "export function* f() { const x = 1;", .generator = true },
        .{ .source = "export function f\\u006fo() { const x = 1;" },
        .{ .source = "export function f(eval) { const x = 1;" },
        .{ .source = "export function f() { const eval = 1;" },
    }) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{ .lang = .ts });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        try testing.expect(std.mem.indexOf(u8, tree.diagnostics.items[0].message, "Expected '}' to close") != null);
        const function = try expectExportedFunction(&tree, 0, .function_declaration);
        try testing.expect(function.body != .null);
        try testing.expectEqual(case.generator, function.generator);
    }
}

test "named export U1 rejects strict names, escapes and non-program owners" {
    for ([_][]const u8{
        "export function eval() {",
        "export function arguments() {",
        "export function yield() {",
        "export function \\u0065val() {",
    }) |source| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const function = try expectExportedFunction(&tree, 0, .ts_declare_function);
        try testing.expectEqual(ast.NodeIndex.null, function.body);
    }

    for ([_][]const u8{
        "expor\\u0074 function f() {",
        "export functi\\u006fn f() {",
        "export function () {",
    }) |source| {
        var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
        const function = try expectExportedFunction(&tree, 0, .ts_declare_function);
        try testing.expectEqual(ast.NodeIndex.null, function.body);
    }

    var script = try parser.parse(testing.allocator, "export function f() {", .{
        .lang = .ts,
        .source_type = .script,
    });
    defer script.deinit();
    try testing.expectEqual(@as(usize, 2), script.diagnostics.items.len);
    try testing.expectEqual(ast.NodeIndex.null, (try expectExportedFunction(&script, 0, .ts_declare_function)).body);

    var async_fn = try parser.parse(testing.allocator, "export async function f() {", .{ .lang = .ts });
    defer async_fn.deinit();
    try testing.expectEqual(@as(usize, 1), async_fn.diagnostics.items.len);
    try testing.expectEqual(ast.NodeIndex.null, (try expectExportedFunction(&async_fn, 0, .ts_declare_function)).body);

    var default_fn = try parser.parse(testing.allocator, "export default function f() {", .{ .lang = .ts });
    defer default_fn.deinit();
    try testing.expectEqual(@as(usize, 1), default_fn.diagnostics.items.len);
    const default_data = default_fn.data(programBody(&default_fn)[0]);
    try testing.expect(default_data == .export_default_declaration);
    const default_declaration = default_fn.data(default_data.export_default_declaration.declaration);
    try testing.expect(default_declaration == .function);
    try testing.expectEqual(ast.FunctionType.ts_declare_function, default_declaration.function.type);
    try testing.expectEqual(ast.NodeIndex.null, default_declaration.function.body);

    var declare_fn = try parser.parse(testing.allocator, "export declare function f(): void;", .{ .lang = .ts });
    defer declare_fn.deinit();
    try testing.expectEqual(@as(usize, 0), declare_fn.diagnostics.items.len);
    try testing.expectEqual(ast.FunctionType.ts_declare_function, (try expectExportedFunction(&declare_fn, 0, .ts_declare_function)).type);

    var nested = try parser.parse(testing.allocator, "if (true) export function f() {", .{ .lang = .ts });
    defer nested.deinit();
    try testing.expectEqual(@as(usize, 2), nested.diagnostics.items.len);
    try testing.expect(nested.data(programBody(&nested)[0]) == .if_statement);

    var namespace = try parser.parse(testing.allocator, "namespace N { export function f() {", .{ .lang = .ts });
    defer namespace.deinit();
    try testing.expectEqual(@as(usize, 2), namespace.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 0), programBody(&namespace).len);

    var cover = try parser.parse(testing.allocator, "export function f() { ({ a = 1 });", .{ .lang = .ts });
    defer cover.deinit();
    try testing.expectEqual(@as(usize, 2), cover.diagnostics.items.len);
    try testing.expectEqual(ast.NodeIndex.null, (try expectExportedFunction(&cover, 0, .ts_declare_function)).body);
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
