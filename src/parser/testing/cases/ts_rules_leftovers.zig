//! The leftovers of the TypeScript rules in `semantic/ts_rules.zig`, each pinned to the
//! code, span and message tsc 7.1.0-beta reports for the same source.
//!
//! Every case here has a silent twin: the shape that reaches the same rule and must stay
//! quiet. The twin is what proves the silent cases are silent because the rule answered,
//! not because the rule never ran.

const std = @import("std");
const parser = @import("parser");

const ast = parser.ast;
const testing = std.testing;

/// One diagnostic: its code, its byte span in the source, and the message tsc prints.
const Expected = struct { code: u16, start: u32, end: u32, message: []const u8 };

const Case = struct {
    name: []const u8,
    source: []const u8,
    expect: []const Expected,
};

fn expectDiagnostics(case: Case) !void {
    var tree = try parser.parse(testing.allocator, case.source, .{ .lang = .ts });
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    try expectTreeDiagnostics(&tree, case);
}

fn expectTreeDiagnostics(tree: *const ast.Tree, case: Case) !void {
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

/// class 与同名 namespace 在函数体 / static block 里仍合并成员表：tsc 在两条声明上各报一条
/// TS2300，namespace 另有一条 TS1235。块与 switch 子句里不合并，特例见
/// `clodule in a block is not merged`。
const clodule_in_function = Case{
    .name = "clodule in a function body",
    .source =
    \\function f() {
    \\  class D { static z = 1; }
    \\  namespace D { export var z = 2; }
    \\}
    \\
    ,
    .expect = &.{
        .{
            .code = 1235,
            .start = 45,
            .end = 54,
            .message = "A namespace declaration is only allowed at the top level of a namespace or module.",
        },
        .{ .code = 2300, .start = 34, .end = 35, .message = "Duplicate identifier 'z'." },
        .{ .code = 2300, .start = 70, .end = 71, .message = "Duplicate identifier 'z'." },
    },
};

/// namespace 里的 `export { a }`：说明符位 TS2484，`export` 声明本身由语法层报 TS1194。
const namespace_specifier = Case{
    .name = "namespace export list conflicts with an exported declaration",
    .source =
    \\namespace N {
    \\  export var a = 1;
    \\  export { a };
    \\}
    \\
    ,
    .expect = &.{
        .{
            .code = 1194,
            .start = 36,
            .end = 49,
            .message = "Export declarations are not permitted in a namespace.",
        },
        .{
            .code = 2484,
            .start = 45,
            .end = 46,
            .message = "Export declaration conflicts with exported declaration of 'a'.",
        },
    },
};

/// 字符串字面量写出的导出名：比较用解码后的名字，说明符是这个名字的第一个符号时打印它的
/// 源码写法（带引号）。
const string_export_name = Case{
    .name = "string literal export name conflicts with a declaration",
    .source =
    \\export const a = 1;
    \\export { a as "y" };
    \\export const y = 2;
    \\
    ,
    .expect = &.{
        .{
            .code = 2323,
            .start = 29,
            .end = 37,
            .message = "Cannot redeclare exported variable 'y'.",
        },
        .{ .code = 2323, .start = 54, .end = 55, .message = "Cannot redeclare exported variable 'y'." },
        .{
            .code = 2484,
            .start = 29,
            .end = 37,
            .message = "Export declaration conflicts with exported declaration of '\"y\"'.",
        },
    },
};

/// 匿名 `export default` 没有名字，2323 锚 `export` 关键字；具名时锚声明自己的名字。
const anonymous_default = Case{
    .name = "anonymous default export anchors the export keyword",
    .source =
    \\export default function () {}
    \\const Bar = 1;
    \\export { Bar as default };
    \\
    ,
    .expect = &.{
        .{
            .code = 2323,
            .start = 0,
            .end = 6,
            .message = "Cannot redeclare exported variable 'default'.",
        },
        .{
            .code = 2323,
            .start = 54,
            .end = 68,
            .message = "Cannot redeclare exported variable 'default'.",
        },
        .{
            .code = 2484,
            .start = 54,
            .end = 68,
            .message = "Export declaration conflicts with exported declaration of 'default'.",
        },
    },
};

/// const enum 不与 namespace 合并：tsc 在两条声明上各报一条 TS2567，顶掉 checker 对次声明
/// 的那条通用重声明。
const const_enum_namespace = Case{
    .name = "const enum does not merge with a namespace",
    .source =
    \\const enum Top { A }
    \\namespace Top { export var B = 1; }
    \\
    ,
    .expect = &.{
        .{
            .code = 2567,
            .start = 11,
            .end = 14,
            .message = "Enum declarations can only merge with namespace or other enum declarations.",
        },
        .{
            .code = 2567,
            .start = 31,
            .end = 34,
            .message = "Enum declarations can only merge with namespace or other enum declarations.",
        },
    },
};

/// 转义写出的标识符：文案与范围都取源码里的写法，不是解码后的名字。
const escaped_identifier = Case{
    .name = "escaped identifiers print their source spelling",
    .source =
    \\class Escaped { static \u0078 = 1; }
    \\namespace Escaped { export var x = 2; }
    \\
    ,
    .expect = &.{
        .{ .code = 2300, .start = 23, .end = 29, .message = "Duplicate identifier '\\u0078'." },
        .{ .code = 2300, .start = 68, .end = 69, .message = "Duplicate identifier 'x'." },
    },
};

/// 2481 的两处占位符都取块级声明自身的写法。
const static_block_var = Case{
    .name = "static block var prints the block scoped spelling",
    .source =
    \\class Body {
    \\  static {
    \\    let \u0061 = 1;
    \\    var a = 2;
    \\  }
    \\}
    \\
    ,
    .expect = &.{
        .{ .code = 2451, .start = 52, .end = 53, .message = "Cannot redeclare block-scoped variable 'a'." },
        .{
            .code = 2481,
            .start = 52,
            .end = 53,
            .message = "Cannot initialize outer scoped variable '\\u0061' in the same scope as" ++
                " block scoped declaration '\\u0061'.",
        },
    },
};

const overload_modifiers = [_]Case{
    .{
        .name = "overload accessibility",
        .source =
        \\class C {
        \\  private m(): void;
        \\  public m(): void {}
        \\}
        \\
        ,
        .expect = &.{
            .{
                .code = 2385,
                .start = 20,
                .end = 21,
                .message = "Overload signatures must all be public, private or protected.",
            },
        },
    },
    .{
        .name = "overload exported",
        .source =
        \\function g(): void;
        \\export function g(): void {}
        \\
        ,
        .expect = &.{
            .{
                .code = 2383,
                .start = 9,
                .end = 10,
                .message = "Overload signatures must all be exported or non-exported.",
            },
        },
    },
    .{
        .name = "overload optional",
        .source =
        \\class C {
        \\  m?(): void;
        \\  m(): void {}
        \\}
        \\
        ,
        .expect = &.{
            .{
                .code = 2386,
                .start = 12,
                .end = 13,
                .message = "Overload signatures must all be optional or required.",
            },
        },
    },
    .{
        .name = "overload ambient",
        .source =
        \\declare function h(): void;
        \\function h(): void {}
        \\
        ,
        .expect = &.{
            .{
                .code = 2384,
                .start = 17,
                .end = 18,
                .message = "Overload signatures must all be ambient or non-ambient.",
            },
        },
    },
};

/// 这些形状走到同一条规则却必须沉默：块里不合并、说明符导出的名字不是本 namespace 的导出、
/// 普通 enum 与 namespace 合并、修饰符一致。
const silent = [_]Case{
    .{
        .name = "clodule in a block is not merged",
        .source =
        \\{
        \\  class D { static z = 1; }
        \\  namespace D { export var z = 2; }
        \\}
        \\
        ,
        .expect = &.{
            .{
                .code = 1235,
                .start = 32,
                .end = 41,
                .message = "A namespace declaration is only allowed at the top level of" ++
                    " a namespace or module.",
            },
        },
    },
    .{
        .name = "namespace export list of names it does not export",
        .source =
        \\namespace N {
        \\  const local = 1;
        \\  export var a = 1;
        \\  export { local };
        \\  export { a as "y" };
        \\}
        \\
        ,
        .expect = &.{
            .{
                .code = 1194,
                .start = 55,
                .end = 72,
                .message = "Export declarations are not permitted in a namespace.",
            },
            .{
                .code = 1194,
                .start = 75,
                .end = 95,
                .message = "Export declarations are not permitted in a namespace.",
            },
        },
    },
    .{
        .name = "enum merges with a namespace",
        .source =
        \\enum Merged { A }
        \\namespace Merged { export var B = 1; }
        \\
        ,
        .expect = &.{},
    },
    .{
        .name = "overload modifiers agree",
        .source =
        \\class C {
        \\  public m(): void;
        \\  m(): void {}
        \\}
        \\
        ,
        .expect = &.{},
    },
};

test "the leftover ts_rules diagnostics carry the code, span and message of tsc" {
    try expectDiagnostics(clodule_in_function);
    try expectDiagnostics(namespace_specifier);
    try expectDiagnostics(string_export_name);
    try expectDiagnostics(anonymous_default);
    try expectDiagnostics(const_enum_namespace);
    try expectDiagnostics(escaped_identifier);
    try expectDiagnostics(static_block_var);
    for (overload_modifiers) |case| try expectDiagnostics(case);
}

test "numeric declaration recovery keeps the surrounding statements" {
    const suffix = "An identifier or keyword cannot immediately follow a numeric literal.";
    const cases = [_]struct { input: Case, shapes: []const ast.NodeTag }{
        .{
            .input = .{
                .name = "bad declaration names beside numeric suffixes",
                .source = "declare 42tail {}\nconst enum 3long {}\ntype 1_000q = 2\n" ++
                    "abstract class 5zz {}\nclass D { readonly 6more: number }\n",
                .expect = &.{
                    .{ .code = 1351, .start = 10, .end = 14, .message = suffix },
                    .{ .code = 1003, .start = 29, .end = 30, .message = "Identifier expected." },
                    .{ .code = 1005, .start = 30, .end = 34, .message = "';' expected." },
                    .{ .code = 1351, .start = 30, .end = 34, .message = suffix },
                    .{ .code = 2457, .start = 43, .end = 48, .message = "Type alias name cannot be '1000'." },
                    .{ .code = 1005, .start = 48, .end = 49, .message = "';' expected." },
                    .{ .code = 1351, .start = 48, .end = 49, .message = suffix },
                    .{ .code = 1005, .start = 69, .end = 70, .message = "'{' expected." },
                    .{ .code = 1005, .start = 70, .end = 72, .message = "';' expected." },
                    .{ .code = 1351, .start = 70, .end = 72, .message = suffix },
                    .{ .code = 1351, .start = 96, .end = 100, .message = suffix },
                },
            },
            .shapes = &.{
                .expression_statement, .expression_statement, .expression_statement, .block_statement,
                .ts_enum_declaration,  .expression_statement, .expression_statement, .block_statement,
                .expression_statement, .expression_statement, .expression_statement, .class,
                .expression_statement, .expression_statement, .block_statement,      .class,
            },
        },
        .{
            .input = .{
                .name = "valid declaration names and an uncharged number",
                .source = "declare const x: number;\nconst enum E { A }\ntype T = 2;\nabstract class A {}\n1z {}\n",
                .expect = &.{.{ .code = 1351, .start = 77, .end = 78, .message = suffix }},
            },
            .shapes = &.{
                .variable_declaration, .ts_enum_declaration,  .ts_type_alias_declaration, .class,
                .expression_statement, .expression_statement, .block_statement,
            },
        },
    };
    for (cases, 0..) |case, i| {
        var tree = try parser.parse(testing.allocator, case.input.source, .{ .lang = .ts });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
        try expectTreeDiagnostics(&tree, case.input);
        const body = tree.extra(tree.data(tree.root).program.body);
        try testing.expectEqual(case.shapes.len, body.len);
        for (body, case.shapes) |node, shape| try testing.expectEqual(shape, std.meta.activeTag(tree.data(node)));
        if (i == 0) {
            const enumeration = tree.data(body[4]).ts_enum_declaration;
            try testing.expectEqualStrings("", tree.string(tree.data(enumeration.id).binding_identifier.name));
            try testing.expectEqual(ast.Span{ .start = 28, .end = 28 }, tree.span(enumeration.id));
            try testing.expectEqual(ast.Span{ .start = 28, .end = 28 }, tree.span(enumeration.body));
            try testing.expectEqual(@as(usize, 0), tree.extra(tree.data(enumeration.body).ts_enum_body.members).len);
            const class = tree.data(body[15]).class;
            const members = tree.extra(tree.data(class.body).class_body.body);
            try testing.expectEqual(@as(usize, 2), members.len);
            try testing.expect(tree.data(members[0]).property_definition.readonly);
            try testing.expect(tree.data(members[1]).property_definition.type_annotation != .null);
        } else {
            const enumeration = tree.data(body[1]).ts_enum_declaration;
            try testing.expectEqual(@as(usize, 1), tree.extra(tree.data(enumeration.body).ts_enum_body.members).len);
            const number = tree.data(body[4]).expression_statement.expression;
            const name = tree.data(body[5]).expression_statement.expression;
            // 两段都进树且保留后缀后的块，证明没有靠丢语句吞掉分隔符诊断。
            try testing.expectEqual(ast.NodeTag.numeric_literal, std.meta.activeTag(tree.data(number)));
            try testing.expectEqualStrings("z", tree.string(tree.data(name).identifier_reference.name));
        }
    }
    // namespace 合并规则会读取 enum 的绑定标识符，即使名字缺失也不能传空节点索引。
    try expectDiagnostics(.{
        .name = "missing enum name in a namespace",
        .source = "namespace N { const enum 1xs {} }",
        .expect = &.{
            .{ .code = 1003, .start = 25, .end = 26, .message = "Identifier expected." },
            .{ .code = 1005, .start = 26, .end = 28, .message = "';' expected." },
            .{ .code = 1351, .start = 26, .end = 28, .message = suffix },
        },
    });
}

test "ambient overloads use the binder export context" {
    // 只加独立导出列表，隐式导出就关闭；两次都比较同一对重载。
    try expectDiagnostics(.{
        .name = "implicitly exported overloads",
        .source = "declare namespace N { function f(): void; export function f(x: string): void; }",
        .expect = &.{},
    });
    try expectDiagnostics(.{
        .name = "explicit overload alongside an export list",
        .source = "declare namespace N { function f(): void; export function f(x: string): void; export {}; }",
        .expect = &.{.{
            .code = 2383,
            .start = 58,
            .end = 59,
            .message = "Overload signatures must all be exported or non-exported.",
        }},
    });
}

test "static and instance overloads have independent implementations and flags" {
    // 字段隔开同名的两组；两组各自比较修饰符，但签名各自紧跟实现，所以没有 TS2391。
    try expectDiagnostics(.{
        .name = "two implemented overloads with differing flags",
        .source = "class C { private m(): void; public m() {} p = 1; protected static m(): void; static m() {} }",
        .expect = &.{
            .{ .code = 2385, .start = 18, .end = 19, .message = "Overload signatures must all be public, private or protected." },
            .{ .code = 2385, .start = 67, .end = 68, .message = "Overload signatures must all be public, private or protected." },
        },
    });
    try expectDiagnostics(.{
        .name = "a member splits an instance overload from its implementation",
        .source = "class C { m(): void; p = 1; m() {} static m(): void; static m() {} }",
        .expect = &.{.{
            .code = 2391,
            .start = 10,
            .end = 11,
            .message = "Function implementation is missing or not immediately following the declaration.",
        }},
    });
}

test "an export list disables implicit exports only in its ambient namespace body" {
    try expectDiagnostics(.{
        .name = "a specifier exports the local declaration",
        .source = "declare namespace N { const x: number; export {x}; }",
        .expect = &.{},
    });
    // 同一个说明符只改为遇上显式导出的声明，立即变成冲突。
    try expectDiagnostics(.{
        .name = "a specifier conflicts with an explicit export",
        .source = "declare namespace N { export const x: number; export {x}; }",
        .expect = &.{.{
            .code = 2484,
            .start = 54,
            .end = 55,
            .message = "Export declaration conflicts with exported declaration of 'x'.",
        }},
    });
    try expectDiagnostics(.{
        .name = "another body retains its implicit exports",
        .source = "declare namespace N { const x: number; } declare namespace N { const y: number; export {y as x}; }",
        .expect = &.{.{
            .code = 2484,
            .start = 88,
            .end = 94,
            .message = "Export declaration conflicts with exported declaration of 'x'.",
        }},
    });
}

test "merged exports use declaration spaces and resolve internal aliases" {
    const mixed = "Individual declarations in merged declaration 'I' must be all exported or all local.";
    const redeclared = "Cannot redeclare exported variable 'x'.";
    const conflict = "Import declaration conflicts with local declaration of 'x'.";
    const cases = [_]Case{
        .{
            .name = "split interface visibility",
            .source = "export {}; interface I {} export interface I {}",
            .expect = &.{
                .{ .code = 2395, .start = 21, .end = 22, .message = mixed },
                .{ .code = 2395, .start = 43, .end = 44, .message = mixed },
            },
        },
        .{
            .name = "shared interface visibility",
            .source = "export interface I {} export interface I {}",
            .expect = &.{},
        },
        .{
            .name = "separate type and value spaces",
            .source = "export {}; interface I {} export const I = 1;",
            .expect = &.{},
        },
        .{
            .name = "local alias resolves to a value",
            .source = "namespace N { export const a = 1; }\nexport const x = 2; export import x = N.a;",
            .expect = &.{
                .{ .code = 2323, .start = 49, .end = 50, .message = redeclared },
                .{ .code = 2323, .start = 56, .end = 78, .message = redeclared },
                .{ .code = 2440, .start = 56, .end = 78, .message = conflict },
            },
        },
        .{
            .name = "local alias resolves to a type, not a value",
            .source = "namespace N { export type a = number; }\nexport const x = 2; export import x = N.a;",
            .expect = &.{
                .{ .code = 2323, .start = 53, .end = 54, .message = redeclared },
                .{ .code = 2323, .start = 60, .end = 82, .message = redeclared },
            },
        },
    };
    for (cases) |case| try expectDiagnostics(case);
}

test "export table reports every conflicting declaration" {
    const default = "A module cannot have multiple default exports.";
    const aliases = "Duplicate identifier 'x'.";
    const cases = [_]Case{
        .{
            .name = "a third alias conflicts with the same retained symbol",
            .source = "export { A as x } from \"./a\"; export type { B as x } from \"./b\"; export * as x from \"./c\";",
            .expect = &.{
                .{ .code = 2300, .start = 14, .end = 15, .message = aliases },
                .{ .code = 2300, .start = 49, .end = 50, .message = aliases },
                .{ .code = 2300, .start = 77, .end = 78, .message = aliases },
            },
        },
        .{
            .name = "default assignment cannot merge with an interface already in the export table",
            .source = "export default interface I {}\nexport default 1;",
            .expect = &.{
                .{ .code = 2528, .start = 25, .end = 26, .message = default },
                .{ .code = 2528, .start = 30, .end = 47, .message = default },
            },
        },
        .{
            .name = "an interface can merge into a preceding default assignment's symbol",
            .source = "export default 1;\nexport default interface I {}",
            .expect = &.{},
        },
    };
    for (cases) |case| try expectDiagnostics(case);
}

test "the shapes a leftover rule answers stay silent" {
    for (silent) |case| try expectDiagnostics(case);
}
