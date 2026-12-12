const std = @import("std");
const parser = @import("parser");

const helpers = @import("../helpers.zig");

const ast = parser.ast;
const testing = std.testing;

/// Parses TS source and returns the tree even when recovery diagnostics fire, so a
/// test can assert on the nodes the parser kept.
fn parseRecovering(source: []const u8) !ast.Tree {
    return parser.parse(testing.allocator, source, .{ .lang = .ts });
}

/// The same, for source whose recovery depends on JSX being possible.
fn parseRecoveringTsx(source: []const u8) !ast.Tree {
    return parser.parse(testing.allocator, source, .{ .lang = .tsx });
}

fn countTag(tree: *const ast.Tree, comptime tag: ast.NodeTag) usize {
    var count: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        if (std.meta.activeTag(tree.data(@fromBackingInt(i))) == tag) count += 1;
    }
    return count;
}

/// The function declarations that have no body, as an ambient signature has.
fn countDeclareFunctions(tree: *const ast.Tree) usize {
    var count: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const data = tree.data(@fromBackingInt(i));
        if (std.meta.activeTag(data) == .function and data.function.type == .ts_declare_function) {
            count += 1;
        }
    }
    return count;
}

/// The named tuple members whose `?` sits before the colon, wherever they are.
fn countOptionalNamedTupleMembers(tree: *const ast.Tree) usize {
    var count: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const data = tree.data(@fromBackingInt(i));
        if (std.meta.activeTag(data) == .ts_named_tuple_member and data.ts_named_tuple_member.optional) {
            count += 1;
        }
    }
    return count;
}

fn expectDiagnosticLooksLike(tree: *const ast.Tree, needle: []const u8) !void {
    for (tree.diagnostics.items) |diagnostic| {
        if (std.mem.indexOf(u8, diagnostic.message, needle) != null) return;
    }
    std.debug.print("diagnostics:\n", .{});
    for (tree.diagnostics.items) |diagnostic| std.debug.print("  {s}\n", .{diagnostic.message});
    return error.DiagnosticNotFound;
}

// #9: a private name used as a type member / object literal key / enum member /
// declared name / parameter name is kept in the AST instead of failing the whole
// construct, and the placement is reported.
test "a private type member name is kept" {
    var tree = try parseRecovering("type A = { #foo: string; bar: number };\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .private_identifier));
    try expectDiagnosticLooksLike(&tree, "Private identifiers are not allowed outside class bodies");
    // the member after the private one, and the statement after the type alias, still parse
    try testing.expect(countTag(&tree, .binding_identifier) >= 1);
}

test "a private object literal key is kept" {
    var tree = try parseRecovering("const o = { #foo: 1, bar: 2 };\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .private_identifier));
    try expectDiagnosticLooksLike(&tree, "Private identifiers are not allowed outside class bodies");
}

test "a private enum member name is kept" {
    var tree = try parseRecovering("enum E { #x, y }\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .private_identifier));
    try expectDiagnosticLooksLike(&tree, "An enum member cannot be named with a private identifier");
}

test "a private declared name is kept" {
    var tree = try parseRecovering("const #foo = 3;\nconst after = 1;\n");
    defer tree.deinit();
    // the recovered private binding plus the `after` binding
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .binding_identifier));
    try expectDiagnosticLooksLike(&tree, "Private identifiers are not allowed in variable declarations");
}

test "a private parameter name is kept" {
    var tree = try parseRecovering("class A { setFoo(#foo: string) {} }\nconst after = 1;\n");
    defer tree.deinit();
    try expectDiagnosticLooksLike(&tree, "Private identifiers cannot be used as parameters");
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .function));
}

test "legal private names stay silent" {
    var tree = try parseRecovering(
        \\class C {
        \\    #x = 1;
        \\    #m() { return this.#x; }
        \\    static #s = 2;
        \\    has(o: object) { return #x in o; }
        \\}
        \\enum E { A, B = 2 }
        \\type T = { foo: string; bar(): number };
        \\
    );
    defer tree.deinit();
    if (tree.hasErrors()) {
        for (tree.diagnostics.items) |diagnostic| std.debug.print("  {s}\n", .{diagnostic.message});
        return error.UnexpectedParseErrors;
    }
}

// #10: a misplaced `...` or `?` in a labeled tuple element keeps the tuple, its
// element names and the following type aliases instead of failing the file.
test "a misplaced tuple rest marker keeps the tuple" {
    var tree = try parseRecovering("type T = [first: string, rest: ...string[]];\ntype After = number;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_tuple_type));
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_named_tuple_member));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_rest_type));
    try expectDiagnosticLooksLike(&tree, "declared as rest with a '...' before the name");
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_type_alias_declaration));
}

test "a misplaced tuple optional marker keeps the tuple" {
    var tree = try parseRecovering("type T = [element: string?];\ntype After = number;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_tuple_type));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_named_tuple_member));
    try expectDiagnosticLooksLike(&tree, "declared as optional with a question mark after the name");
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_type_alias_declaration));
}

test "legal named tuples stay silent" {
    var tree = try parseRecovering(
        \\type A = [length: number, size: number];
        \\type B = [number, string];
        \\type C = [...rest: string[]];
        \\type D = [first: string, second?: number];
        \\
    );
    defer tree.deinit();
    if (tree.hasErrors()) {
        for (tree.diagnostics.items) |diagnostic| std.debug.print("  {s}\n", .{diagnostic.message});
        return error.UnexpectedParseErrors;
    }
    // `C` is the rest member the check reads: its label carries no `?` before the
    // colon, so the check runs and declines. `D` is the other half, an optional
    // member with no rest prefix, and it reports nothing either.
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_rest_type));
    try testing.expectEqual(@as(usize, 5), countTag(&tree, .ts_named_tuple_member));
    try testing.expectEqual(@as(usize, 1), countOptionalNamedTupleMembers(&tree));
}

// #24: `namedTupleMembersErrors.ts`'s OptRest is both rest and optional, and tsc
// reports it over the whole member (TS5085) instead of keeping the tuple silent.
test "a rest optional tuple member is reported" {
    var tree = try parseRecovering(
        "type T = [first: string, ...rest?: string[]];\ntype After = number;\n",
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const diagnostic = tree.diagnostics.items[0];
    try testing.expectEqual(@as(u32, 25), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 43), diagnostic.span.end);
    try testing.expectEqualStrings(
        "A tuple member cannot be both optional and rest",
        diagnostic.message,
    );
    // the member stays a rest over a named member, and the alias after it survives
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_rest_type));
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_named_tuple_member));
    try testing.expectEqual(@as(usize, 1), countOptionalNamedTupleMembers(&tree));
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_type_alias_declaration));
}

// #24: the `?` after the type is the misplaced-marker face (TS5086), not the
// optional-and-rest one, so the element keeps only the marker diagnostic.
test "a postfix tuple optional marker is not both" {
    var tree = try parseRecovering("type T = [...rest: string[]?];\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqualStrings(
        "A labeled tuple element is declared as optional with a question mark after the name" ++
            " and before the colon, rather than after the type",
        tree.diagnostics.items[0].message,
    );
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_named_tuple_member));
}

test "legal rest and optional tuple members stay silent" {
    var tree = try parseRecovering(
        \\type C = [...rest: string[]];
        \\type D = [first: string, ...second: string[]];
        \\type E = [first: string, second?: number];
        \\
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    // same two constructs, each reached and declined: two rest members over a
    // name without a marker, and one optional member with no rest prefix
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_rest_type));
    try testing.expectEqual(@as(usize, 5), countTag(&tree, .ts_named_tuple_member));
    try testing.expectEqual(@as(usize, 1), countOptionalNamedTupleMembers(&tree));
}

// #26: a reserved word as an interface name. tsc parses the declaration and reports
// the name from its checker (TS2427), so the interface has to reach the tree for the
// name to be reported at all — and the rest of the file stays parseable.
test "a reserved interface name keeps the interface" {
    var tree = try parseRecovering("interface void {}\ninterface After {}\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_interface_declaration));
    // 名字位置留给类型检查：解析器只报 yuku 自己的保留字规则，锚在名字上
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const diagnostic = tree.diagnostics.items[0];
    try testing.expectEqual(@as(u32, 10), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 14), diagnostic.span.end);
    try testing.expectEqualStrings(
        "'void' is a reserved word and cannot be used as a binding identifier",
        diagnostic.message,
    );
}

// `in` / `instanceof` 是运算符，tsc 不把 `interface in {}` 恢复成声明，这里同样不。
test "a reserved operator is not an interface name" {
    var tree = try parseRecovering("interface in {}\ninterface After {}\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    // `interface in {}` 是表达式语句（`in` 是运算符），只有后面的 `After` 是声明
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_interface_declaration));
}

// #11: named imports after `defer` keep their declaration in the tree so the file
// stays parseable.
test "named imports after defer keep the import" {
    var tree = try parseRecovering("import defer { foo } from \"./a\";\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .import_declaration));
    try expectDiagnosticLooksLike(&tree, "Named imports are not allowed in a deferred import");
    try testing.expect(countTag(&tree, .binding_identifier) >= 1);
}

/// 整段 `defer <clause>` 的相位，也证明语句真的走了 defer 分支。
fn deferPhaseOf(tree: *const ast.Tree) ast.ImportPhase {
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const data = tree.data(@fromBackingInt(i));
        if (std.meta.activeTag(data) == .import_declaration) {
            return data.import_declaration.phase orelse unreachable;
        }
    }
    unreachable;
}

// tsc 圈整段 `defer <clause>`（TS18059 / TS18058），从 `defer` 起到 clause 末尾。
test "a deferred import reports the clause span" {
    const cases = [_]struct { source: []const u8, end: u32, code: u16 }{
        .{ .source = "import defer { foo } from \"m\";\n", .end = 20, .code = 18059 },
        .{ .source = "import defer foo from \"m\";\n", .end = 16, .code = 18058 },
        .{ .source = "import defer foo, { a } from \"m\";\n", .end = 23, .code = 18058 },
    };
    for (cases) |case| {
        var tree = try parseRecovering(case.source);
        defer tree.deinit();
        // 语句确实带着 defer 相位，诊断是同一条判定给的
        try testing.expectEqual(ast.ImportPhase.@"defer", deferPhaseOf(&tree));
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const diagnostic = tree.diagnostics.items[0];
        try testing.expectEqual(@as(u32, 7), diagnostic.span.start);
        try testing.expectEqual(case.end, diagnostic.span.end);
        try testing.expectEqual(case.code, diagnostic.code);
    }

    // 负例：同一分支里的 namespace 形态，因 clause 是 `*` 而沉默
    var silent = try parseRecovering("import defer * as ns from \"m\";\n");
    defer silent.deinit();
    try testing.expectEqual(ast.ImportPhase.@"defer", deferPhaseOf(&silent));
    try testing.expectEqual(@as(usize, 0), silent.diagnostics.items.len);
}

test "legal heritage and imports stay silent" {
    var tree = try parseRecovering(
        \\interface Foo {}
        \\class C extends Object {}
        \\import defer * as ns from "./a";
        \\import { named } from "./b";
        \\
    );
    defer tree.deinit();
    if (tree.hasErrors()) {
        for (tree.diagnostics.items) |diagnostic| std.debug.print("  {s}\n", .{diagnostic.message});
        return error.UnexpectedParseErrors;
    }
}

// tsc 把整条 postfix 链读进 heritage 表达式，再整段报一次 TS2499 / TS2500：下标
// 表达式里可以有逗号，链上还可以接 `.X`、调用与可选链。span 覆盖整段表达式。
test "a heritage postfix chain reports once over the whole expression" {
    const cases = [_]struct { source: []const u8, start: u32, end: u32, code: u16 }{
        .{ .source = "interface I extends ns.A[0].X {}\n", .start = 20, .end = 29, .code = 2499 },
        .{ .source = "class C implements ns.A[0].X {}\n", .start = 19, .end = 28, .code = 2500 },
        .{ .source = "interface I extends ns.A?.[0] {}\n", .start = 20, .end = 29, .code = 2499 },
        .{ .source = "interface I extends ns.A[0, 1] {}\n", .start = 20, .end = 30, .code = 2499 },
        .{ .source = "interface I extends ns.A[0][1] {}\n", .start = 20, .end = 30, .code = 2499 },
        .{ .source = "interface I extends ns.A[0] {}\n", .start = 20, .end = 27, .code = 2499 },
        .{ .source = "interface I extends A?.B {}\n", .start = 20, .end = 24, .code = 2499 },
    };
    for (cases) |case| {
        var tree = try parseRecovering(case.source);
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const diagnostic = tree.diagnostics.items[0];
        try testing.expectEqual(case.start, diagnostic.span.start);
        try testing.expectEqual(case.end, diagnostic.span.end);
        try testing.expectEqual(case.code, diagnostic.code);
        // 链读完，接口体还在树上
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_interface_body) +
            countTag(&tree, .class_body));
    }
}

// 下标的参数缺了 tsc 也把 `]` 读进整段 heritage 表达式：空下标是零宽的 TS1011，
// 逗号两侧缺参数是 TS1109，2499 / 2500 的 span 因此盖住 `]`，接口体照常解析。
test "an empty heritage index recovers as tsc reads it" {
    const Case = struct {
        source: []const u8,
        diags: []const [3]u32,
        heritage: [3]u32,
    };
    const cases = [_]Case{
        .{
            .source = "interface I extends ns.A[] {}\n",
            .diags = &.{.{ 25, 25, 1011 }},
            .heritage = .{ 20, 26, 2499 },
        },
        .{
            .source = "class C implements ns.A[] {}\n",
            .diags = &.{.{ 24, 24, 1011 }},
            .heritage = .{ 19, 25, 2500 },
        },
        .{
            .source = "interface I extends ns.A[1,] {}\n",
            .diags = &.{.{ 27, 28, 1109 }},
            .heritage = .{ 20, 28, 2499 },
        },
        .{
            .source = "interface I extends ns.A[,] {}\n",
            .diags = &.{ .{ 25, 26, 1109 }, .{ 26, 27, 1109 } },
            .heritage = .{ 20, 27, 2499 },
        },
        .{
            .source = "interface I extends ns.A[0 +] {}\n",
            .diags = &.{.{ 28, 29, 1109 }},
            .heritage = .{ 20, 29, 2499 },
        },
    };
    for (cases) |case| {
        var tree = try parseRecovering(case.source);
        defer tree.deinit();
        try testing.expectEqual(@as(usize, case.diags.len + 1), tree.diagnostics.items.len);
        for (case.diags, tree.diagnostics.items[0..case.diags.len]) |expect, diagnostic| {
            try testing.expectEqual(expect[0], diagnostic.span.start);
            try testing.expectEqual(expect[1], diagnostic.span.end);
            try testing.expectEqual(@as(u16, @intCast(expect[2])), diagnostic.code);
        }
        const heritage = tree.diagnostics.items[case.diags.len];
        try testing.expectEqual(case.heritage[0], heritage.span.start);
        try testing.expectEqual(case.heritage[1], heritage.span.end);
        try testing.expectEqual(@as(u16, @intCast(case.heritage[2])), heritage.code);
        // 段读完了，body 留在树上
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_interface_body) +
            countTag(&tree, .class_body));
    }

    // 负例：下标里有参数时同一条判定沉默，唯一那条仍是 2499
    var tree = try parseRecovering("interface I extends ns.A[0] { x: number }\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2499), tree.diagnostics.items[0].code);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_interface_body));
}

// #11: a heritage expression, an object rest property name and a statement-level
// destructuring assignment keep their declarations and the statements after them.
test "a heritage call or optional chain keeps the declaration" {
    var tree = try parseRecovering(
        \\interface A extends color() {}
        \\class C implements ns?.B {}
        \\interface D extends (typeof C) {}
        \\interface After {}
        \\
    );
    defer tree.deinit();
    try testing.expect(countTag(&tree, .ts_interface_declaration) >= 3);
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .class));
    try testing.expect(countTag(&tree, .member_expression) >= 1); // `ns?.B` kept
    try expectDiagnosticLooksLike(&tree, "An interface can only extend an identifier/qualified-name");
}

test "an object rest property name keeps the object" {
    var tree = try parseRecovering("const { ...a: b } = {};\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .object_pattern));
    try expectDiagnosticLooksLike(&tree, "A rest element cannot have a property name");
    try testing.expect(countTag(&tree, .binding_identifier) >= 1);
}

test "a statement-level destructuring assignment keeps the statements after it" {
    var tree = try parseRecovering("let a: number, b: number;\n{ a, b } = fn();\nconst after = 1;\n");
    defer tree.deinit();
    try expectDiagnosticLooksLike(&tree, "This '=' follows a block of statements");
    try testing.expect(countTag(&tree, .variable_declaration) >= 2);
}

test "legal heritage and destructuring stay silent" {
    var tree = try parseRecovering(
        \\namespace ns { export class B {} }
        \\interface I extends ns.B {}
        \\class C extends ns.B implements I {}
        \\const { a, ...rest } = { a: 1 };
        \\({ a } = { a: 1 });
        \\
    );
    defer tree.deinit();
    if (tree.hasErrors()) {
        for (tree.diagnostics.items) |diagnostic| std.debug.print("  {s}\n", .{diagnostic.message});
        return error.UnexpectedParseErrors;
    }
}

// #19: an implementation that is not allowed inside an ambient body is still that
// function's body, so it is consumed rather than left to close the ambient block.
test "an ambient function implementation keeps its braces" {
    const shapes = [_]struct { source: []const u8, at: u32 }{
        .{
            .source = "declare module \"x\" {\n  function f(): void {}\n}\nconst after: number = 1;\n",
            .at = 42,
        },
        .{
            .source = "declare namespace N { function f(): void {} }\nconst after: number = 1;\n",
            .at = 41,
        },
        .{
            .source = "export {};\ndeclare global { function f(): void {} }\nconst after: number = 1;\n",
            .at = 47,
        },
    };
    for (shapes) |shape| {
        var tree = try parseRecovering(shape.source);
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const diagnostic = tree.diagnostics.items[0];
        try testing.expectEqual(shape.at, diagnostic.span.start);
        try testing.expectEqual(shape.at + 1, diagnostic.span.end);
        try testing.expectEqual(@as(u16, 1183), diagnostic.code);
        try testing.expectEqualStrings(
            "An implementation cannot be declared in ambient contexts",
            diagnostic.message,
        );
        // the body closes itself, so the ambient block and the statement after it
        // stay whole instead of the block's `}` being taken for the body's
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .function_body));
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .ts_module_block));
        try testing.expectEqual(@as(usize, 1), countTag(&tree, .variable_declaration));
    }
}

// 顶层的 `declare function` 自己就开了 ambient，不用包在 block 里：TS1183 锚在 `{`。
test "a top-level declare function reports TS1183" {
    var tree = try parseRecovering("declare function f(): void {}\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    const diagnostic = tree.diagnostics.items[0];
    try testing.expectEqual(@as(u32, 27), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 28), diagnostic.span.end);
    try testing.expectEqual(@as(u16, 1183), diagnostic.code);
    try testing.expectEqualStrings(
        "An implementation cannot be declared in ambient contexts",
        diagnostic.message,
    );
}

// #19: two ambient implementations both stay declarations, the input maat's
// duplicate-implementation rule needs (two TS2393 on tsc's side).
test "two ambient implementations both stay in the tree" {
    var tree = try parseRecovering(
        "declare module \"x\" {\n  function f(): void {}\n  function f(): void {}\n}\n",
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u32, 42), tree.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 66), tree.diagnostics.items[1].span.start);
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .function));
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .function_body));
}

test "an ambient body without an implementation stays silent" {
    var tree = try parseRecovering(
        \\declare module "x" {
        \\  const q: number;
        \\  function f(): void;
        \\}
        \\export {};
        \\declare global { const g: number; }
        \\
    );
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    // both bodies are ambient, and the bodiless declaration inside one reached the
    // check with no `{` to report and no implementation to consume
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .ts_module_block));
    try testing.expectEqual(@as(usize, 1), countDeclareFunctions(&tree));
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .variable_declaration));
}

test "an implementation outside ambient contexts stays silent" {
    var tree = try parseRecovering("function f(): void {}\nfunction g(): void {}\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    try testing.expectEqual(@as(usize, 2), countTag(&tree, .function_body));
}

// #22: a tagged template whose placeholder fails leaves the expression at the `<`,
// not at a binary operator read from the token before it. The pre-#335 loop kept
// the stale `<` and aborted in `BinaryOperator.fromToken`.
test "a failed tagged template after type arguments ends the expression" {
    var tree = try parseRecoveringTsx("coc<>`${}`onst o = ");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u32, 4), tree.diagnostics.items[0].span.start);
    try testing.expectEqualStrings("Type argument list cannot be empty", tree.diagnostics.items[0].message);
    try testing.expectEqual(@as(u32, 8), tree.diagnostics.items[1].span.start);
    try testing.expectEqualStrings("Expected an expression, but found '}'", tree.diagnostics.items[1].message);
    // the type arguments were read and the template failed, so no tagged template
    // survives; the file still parses to a program
    try testing.expectEqual(@as(usize, 0), countTag(&tree, .tagged_template_expression));
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .program));
}

test "a tagged template with type arguments stays silent" {
    var tree = try parseRecoveringTsx("const s = f<number>`${x}`;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
    // the same type-argument-then-template path, this time parsed through: one
    // tagged template carrying its type arguments
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .tagged_template_expression));
    var with_type_arguments: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        const data = tree.data(@fromBackingInt(i));
        if (std.meta.activeTag(data) == .tagged_template_expression and
            data.tagged_template_expression.type_arguments != .null) with_type_arguments += 1;
    }
    try testing.expectEqual(@as(usize, 1), with_type_arguments);
}
