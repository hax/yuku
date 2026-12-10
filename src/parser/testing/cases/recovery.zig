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

fn countTag(tree: *const ast.Tree, comptime tag: ast.NodeTag) usize {
    var count: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        if (std.meta.activeTag(tree.data(@fromBackingInt(i))) == tag) count += 1;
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

// #11: named imports after `defer` keep their declaration in the tree so the file
// stays parseable.
test "named imports after defer keep the import" {
    var tree = try parseRecovering("import defer { foo } from \"./a\";\nconst after = 1;\n");
    defer tree.deinit();
    try testing.expectEqual(@as(usize, 1), countTag(&tree, .import_declaration));
    try expectDiagnosticLooksLike(&tree, "Named imports are not allowed in a deferred import");
    try testing.expect(countTag(&tree, .binding_identifier) >= 1);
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
