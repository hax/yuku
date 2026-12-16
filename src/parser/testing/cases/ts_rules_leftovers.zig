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
    lang: ast.Lang = .ts,
    expect: []const Expected,
};

fn expectDiagnostics(case: Case) !void {
    var tree = try parser.parse(testing.allocator, case.source, .{ .lang = case.lang });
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
        .{ .code = 2451, .start = 32, .end = 38, .message = "Cannot redeclare block-scoped variable '\\u0061'." },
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

// TS2323 / TS2528：tsc 的 binder 先绑函数声明；函数与 class 并进同一个符号，只有
// 非 ambient class 才由 TS2813/TS2814 报合并失败，不再报普通重名。正负例成对：class
// 配函数时 2528 沉默，class 配 class 时同一分支照报 2528；两个 body 的 class×function
// 照报两条 2323，只有签名时申报数不到 2。两条 2323 与 2813/2814 的发射证明判定走到了。
test "export table counts merged class and function declarations by binder order" {
    const function_merge = "Function with bodies can only merge with classes that are ambient.";
    const default_merge = "Class declaration cannot implement overload list for 'default'.";
    const default_export = "A module cannot have multiple default exports.";
    const redeclared = "Cannot redeclare exported variable 'x'.";
    const default_redeclared = "Cannot redeclare exported variable 'default'.";
    const cases = [_]Case{
        .{
            .name = "function then class share one export symbol",
            .source = "export function x(){}\nexport class x {}\n",
            .expect = &.{
                .{ .code = 2814, .start = 16, .end = 17, .message = function_merge },
                .{
                    .code = 2813,
                    .start = 35,
                    .end = 36,
                    .message = "Class declaration cannot implement overload list for 'x'.",
                },
                .{ .code = 2323, .start = 16, .end = 17, .message = redeclared },
                .{ .code = 2323, .start = 35, .end = 36, .message = redeclared },
            },
        },
        .{
            .name = "class then function share one export symbol",
            .source = "export class x {}\nexport function x() {}\n",
            .expect = &.{
                .{
                    .code = 2813,
                    .start = 13,
                    .end = 14,
                    .message = "Class declaration cannot implement overload list for 'x'.",
                },
                .{ .code = 2814, .start = 34, .end = 35, .message = function_merge },
                .{ .code = 2323, .start = 13, .end = 14, .message = redeclared },
                .{ .code = 2323, .start = 34, .end = 35, .message = redeclared },
            },
        },
        .{
            .name = "a default signature and class merge without 2528 or 2323",
            .source = "export default function f(): void;\nexport default class {}\n",
            .expect = &.{
                .{
                    .code = 2391,
                    .start = 24,
                    .end = 25,
                    .message = "Function implementation is missing or not immediately following the declaration.",
                },
                .{ .code = 2814, .start = 24, .end = 25, .message = function_merge },
                .{ .code = 2813, .start = 35, .end = 41, .message = default_merge },
            },
        },
        .{
            .name = "two default bodies merge into 2323 instead of 2528",
            .source = "export default class {}\nexport default function f() {}\n",
            .expect = &.{
                .{ .code = 2813, .start = 0, .end = 6, .message = default_merge },
                .{ .code = 2814, .start = 48, .end = 49, .message = function_merge },
                .{ .code = 2323, .start = 0, .end = 6, .message = default_redeclared },
                .{ .code = 2323, .start = 48, .end = 49, .message = default_redeclared },
            },
        },
        // 负例自证：同一个默认导出冲突判据在 class × class 上仍然发 2528
        .{
            .name = "two default classes keep reporting 2528",
            .source = "export default class {}\nexport default class {}\n",
            .expect = &.{
                .{ .code = 2528, .start = 0, .end = 6, .message = default_export },
                .{ .code = 2528, .start = 24, .end = 30, .message = default_export },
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
// 严格模式保留字在绑定、引用、标签三处只有一个判据，tsc 的 binder 用同一个消息族把它们
// 全报了：类体 1213、外部模块 1214，其余 1212。整份文件有解析错误时这条让位。
test "strict mode reserved identifiers carry the tsc code of their context" {
    const strict = "Identifier expected. 'yield' is a reserved word in strict mode.";
    const module_tail = " Modules are automatically in strict mode.";
    const parse_tail = "Expected an expression, but found ';'";
    const cases = [_]Case{
        .{
            .name = "a strict script's var binding",
            .source = "\"use strict\"; var yield;",
            .expect = &.{.{ .code = 1212, .start = 18, .end = 23, .message = strict }},
        },
        .{
            .name = "an external module says why it is strict",
            .source = "export {}; var yield;",
            .expect = &.{.{ .code = 1214, .start = 15, .end = 20, .message = strict ++ module_tail }},
        },
        // 引用位与标签位走同一条判据，tsc 报同一个码
        .{
            .name = "a strict script's bare reference",
            .source = "\"use strict\"; yield;",
            .expect = &.{.{ .code = 1212, .start = 14, .end = 19, .message = strict }},
        },
        // 导入名的本地绑定也是绑定位
        .{
            .name = "an import specifier binds in a module",
            .source = "import { yield } from \"./m\";",
            .expect = &.{.{ .code = 1214, .start = 9, .end = 14, .message = strict ++ module_tail }},
        },
        // 静默孪生：ambient 里的同名参数 tsc 的 binder 不判
        .{
            .name = "an ambient parameter is exempt",
            .source = "declare function f(yield: any): void;",
            .expect = &.{},
        },
        // 静默孪生：属性名不是标识符位
        .{
            .name = "a property name is not an identifier",
            .source = "export {}; const o = { yield: 1 };",
            .expect = &.{},
        },
        // 静默孪生：让位判据看整份文件，后面的解析错误压掉前面这条
        .{
            .name = "a later parse error drops the reserved word rule",
            .source = "\"use strict\"; var yield;\nconst tail = ;",
            .expect = &.{.{ .code = 0, .start = 38, .end = 39, .message = parse_tail }},
        },
    };
    for (cases) |case| try expectDiagnostics(case);
}

// TS2395 在 namespace 体里成立：体里的导出与本地声明并进同一个符号。跨体是两张表，
// `declare namespace` 的成员一律导出，两条都不报。
test "a namespace body merges its exported and local declarations" {
    const mixed = "Individual declarations in merged declaration 'I' must be all exported or all local.";
    const cases = [_]Case{
        .{
            .name = "a local interface beside an exported one",
            .source = "namespace N { interface I {} export interface I {} }",
            .expect = &.{
                .{ .code = 2395, .start = 24, .end = 25, .message = mixed },
                .{ .code = 2395, .start = 46, .end = 47, .message = mixed },
            },
        },
        // 静默孪生：同名的两条都本地
        .{
            .name = "two local interfaces agree",
            .source = "namespace N { interface I {} interface I {} }",
            .expect = &.{},
        },
        // 静默孪生：ambient 体里的成员一律导出，`export` 是多余的
        .{
            .name = "an ambient namespace exports every member",
            .source = "declare namespace N { interface I {} export interface I {} }",
            .expect = &.{},
        },
        // 静默孪生：跨体不并表
        .{
            .name = "two bodies of one namespace keep separate local tables",
            .source = "namespace N { interface I {} }\nnamespace N { export interface I {} }",
            .expect = &.{},
        },
    };
    for (cases) |case| try expectDiagnostics(case);
}

// 接口与类型字面量的方法签名与类方法进同一套重载修饰符判定（TS2386）。
test "interface signatures answer the overload optional rule" {
    const optional = "Overload signatures must all be optional or required.";
    const cases = [_]Case{
        .{
            .name = "an interface pairs an optional signature with a required one",
            .source = "interface I { foo?(): void; foo(s: string): void; }",
            .expect = &.{.{ .code = 2386, .start = 28, .end = 31, .message = optional }},
        },
        .{
            .name = "a type literal pairs the same way",
            .source = "type T = { foo?(): void; foo(s: string): void };",
            .expect = &.{.{ .code = 2386, .start = 25, .end = 28, .message = optional }},
        },
        // 静默孪生：签名全是可选的
        .{
            .name = "two optional signatures agree",
            .source = "interface I { foo?(): void; bar?(): void; }",
            .expect = &.{},
        },
    };
    for (cases) |case| try expectDiagnostics(case);
}

// TS2652：具名的默认导出声明与非默认声明占同一个声明面。两条都是函数声明时 tsc 只报
// 重载与重复实现那一批，空 namespace 不占值面，两者都不报。
test "a default export declaration cannot merge into another declaration" {
    const merged = "Merged declaration 'Foo' cannot include a default export declaration." ++
        " Consider adding a separate 'export default Foo' declaration instead.";
    const cases = [_]Case{
        .{
            .name = "a default function beside a namespace holding a value",
            .source = "export default function Foo() {}\nnamespace Foo { export var x; }",
            .expect = &.{
                .{ .code = 2652, .start = 24, .end = 27, .message = merged },
                .{ .code = 2652, .start = 43, .end = 46, .message = merged },
            },
        },
        .{
            .name = "a default class beside an interface",
            .source = "export default class Foo {}\ninterface Foo {}",
            .expect = &.{
                .{ .code = 2652, .start = 21, .end = 24, .message = merged },
                .{ .code = 2652, .start = 38, .end = 41, .message = merged },
            },
        },
        // 静默孪生：空 namespace 不实例化，没有值面可占
        .{
            .name = "an empty namespace shares no declaration space",
            .source = "export default function Foo() {}\nnamespace Foo {}",
            .expect = &.{},
        },
        // 静默孪生：两条都是函数声明时重载规则接手
        .{
            .name = "a lone default function merges with nothing",
            .source = "export default function Foo() {}",
            .expect = &.{},
        },
    };
    for (cases) |case| try expectDiagnostics(case);
}

// TS2371：参数初始化器只允许出现在有实现的函数或构造器里。
test "a parameter initializer needs an implementation" {
    const initializer = "A parameter initializer is only allowed in a function or constructor implementation.";
    const cases = [_]Case{
        .{
            .name = "an overload signature carries a default value",
            .source = "function f(a = 1): void;\nfunction f(): void {}",
            .expect = &.{.{ .code = 2371, .start = 11, .end = 16, .message = initializer }},
        },
        .{
            .name = "an interface method carries a default value",
            .source = "interface I { m(a = 1): void; }",
            .expect = &.{.{ .code = 2371, .start = 16, .end = 21, .message = initializer }},
        },
        // 静默孪生：实现位的初始化器合法
        .{
            .name = "an implementation may default a parameter",
            .source = "function f(a = 1): void {}",
            .expect = &.{},
        },
        // 参数整体连同类型标注是 tsc 的 Parameter 范围
        .{
            .name = "a signature keeps the type annotation of the parameter",
            .source = "function g(a: any = 1): void;\nfunction g(x?: any): void {}\n",
            .expect = &.{.{ .code = 2371, .start = 11, .end = 21, .message = initializer }},
        },
        // 解构里的绑定元素：tsc 逐个元素报在名字上，不报在 `{` 上
        .{
            .name = "a function type destructures with a default",
            .source = "type Foo = ({ first = 0 }: { first?: number }) => unknown;\n",
            .expect = &.{.{ .code = 2371, .start = 14, .end = 19, .message = initializer }},
        },
        .{
            .name = "a nested pattern destructures with a default",
            .source = "type F = ({ a: { b = 0 } }: any) => unknown;\n",
            .expect = &.{.{ .code = 2371, .start = 17, .end = 18, .message = initializer }},
        },
        .{
            .name = "an array pattern destructures with a default",
            .source = "type F = ([x = 0]: any) => unknown;\n",
            .expect = &.{.{ .code = 2371, .start = 11, .end = 12, .message = initializer }},
        },
        .{
            .name = "a rest parameter destructures with a default",
            .source = "type F = (...[c = 0]: any) => void;\n",
            .expect = &.{.{ .code = 2371, .start = 14, .end = 15, .message = initializer }},
        },
        .{
            .name = "an interface method destructures with a default",
            .source = "interface I { m({ a = 0 }: any): void; }\n",
            .expect = &.{.{ .code = 2371, .start = 18, .end = 19, .message = initializer }},
        },
        .{
            .name = "a call signature destructures with a default",
            .source = "type CT = { ({ b = 0 }: any): void };\n",
            .expect = &.{.{ .code = 2371, .start = 15, .end = 16, .message = initializer }},
        },
        .{
            .name = "a construct signature destructures with a default",
            .source = "type NT = { new ({ c = 0 }: any): any };\n",
            .expect = &.{.{ .code = 2371, .start = 19, .end = 20, .message = initializer }},
        },
        .{
            .name = "a constructor type destructures with a default",
            .source = "type FT = new ({ d = 0 }: any) => any;\n",
            .expect = &.{.{ .code = 2371, .start = 17, .end = 18, .message = initializer }},
        },
        .{
            .name = "a declare function destructures with a default",
            .source = "declare function df({ e = 0 }: any): void;\n",
            .expect = &.{.{ .code = 2371, .start = 22, .end = 23, .message = initializer }},
        },
        .{
            .name = "an overload signature destructures with a default",
            .source = "function ov({ b = 0 }: any): void;\nfunction ov(x?: any): void {}\n",
            .expect = &.{.{ .code = 2371, .start = 14, .end = 15, .message = initializer }},
        },
        .{
            .name = "an abstract method destructures with a default",
            .source = "abstract class AC { abstract m({ h = 0 }: any): void; }\n",
            .expect = &.{.{ .code = 2371, .start = 33, .end = 34, .message = initializer }},
        },
        // 参数自己的 `= {}` 与元素自己的 `= 1` 是两条，参数那条在前
        .{
            .name = "a signature may not default the whole pattern",
            .source = "interface IM { m({ c } = {}): void }\n",
            .expect = &.{.{ .code = 2371, .start = 17, .end = 27, .message = initializer }},
        },
        .{
            .name = "a signature reports the pattern and its elements",
            .source = "function h({ a = 1 } = {}): void;\nfunction h(x?: any): void {}\n",
            .expect = &.{
                .{ .code = 2371, .start = 11, .end = 25, .message = initializer },
                .{ .code = 2371, .start = 13, .end = 14, .message = initializer },
            },
        },
        // 元素的名字是解构模式时，名字整体是锚点，里面的元素另外再报
        .{
            .name = "a defaulted element name reports its own elements",
            .source = "type X = ({ a: { b = 0 } = {} }: any) => void;\n",
            .expect = &.{
                .{ .code = 2371, .start = 15, .end = 24, .message = initializer },
                .{ .code = 2371, .start = 17, .end = 18, .message = initializer },
            },
        },
        .{
            .name = "an array name defaults under a renamed property",
            .source = "type Y = ({ a: [b] = [] }: any) => void;\n",
            .expect = &.{.{ .code = 2371, .start = 15, .end = 18, .message = initializer }},
        },
        // 参数属性整体（含修饰符）是 tsc 的 Parameter 范围
        .{
            .name = "an ambient constructor defaults a parameter property",
            .source = "declare class DC { constructor(public g = 0); }\n",
            .expect = &.{
                .{
                    .code = 0,
                    .start = 31,
                    .end = 43,
                    .message = "A parameter property is only allowed in a constructor implementation.",
                },
                .{ .code = 2371, .start = 31, .end = 43, .message = initializer },
            },
        },
        // 签名里重命名绑定到标识符的元素由 tsc 的 2842（`unused renaming`）早退接管，
        // 2371 让位；同一个模式里的另一个元素照报，证明这条元素确实走到了判定
        .{
            .name = "a renamed identifier element leaves its initializer to the naming rule",
            .source = "type R = ({ a: b = 0, c = 1 }: any) => void;\n",
            .expect = &.{.{ .code = 2371, .start = 22, .end = 23, .message = initializer }},
        },
        // 嵌套函数里的函数类型有自己的签名位，实现位的外层不影响它
        .{
            .name = "a function type keeps its own signature inside an implementation",
            .source = "function outer(cb: ({ g = 0 }: any) => void) {}\n",
            .expect = &.{.{ .code = 2371, .start = 22, .end = 23, .message = initializer }},
        },
        // 顺序：参数表自己的元素在前，rest 在源码里靠后，也排在后面
        .{
            .name = "a rest pattern follows the defaulted parameter before it",
            .source = "function f(a = 1, ...[b = 0]): void;\nfunction f(x?: any, ...y: any[]): void {}\n",
            .expect = &.{
                .{ .code = 2371, .start = 11, .end = 16, .message = initializer },
                .{ .code = 2371, .start = 22, .end = 23, .message = initializer },
            },
        },
        // 同一个形状：实现位静默，签名位照报。一次差分证明沉默来自 body 在不在，
        // 而不是没走到解构
        .{
            .name = "the same pattern is quiet in an implementation and reported in a signature",
            .source = "function impl({ a = 0 }) { return a; }\n" ++
                "declare function sig({ a = 0 }: any): void;\n",
            .expect = &.{.{ .code = 2371, .start = 62, .end = 63, .message = initializer }},
        },
        // 静默孪生：四种实现位的解构初始化器都合法
        .{
            .name = "implementations may destructure with defaults",
            .source = "const f = ({ a = 0 }) => a;\nfunction g({ a = 0 }) { return a; }\n" ++
                "function h({ a = 0 } = {}) { return a; }\nfunction i({ a: { b = 0 } }) { return b; }\n" ++
                "function j(...[c = 0]) { return c; }\n",
            .expect = &.{},
        },
        // `with` 的 body 里 tsc 一条 2371 都不报（checker 不进 body）；body 之外的同一个
        // 形状照报。前两条 with 诊断属于 with 语句自己的规则，与这条规则无关。
        .{
            .name = "a with body is out of the checker's reach",
            .source = "declare const o: any;\nwith (o) { type F = ({ a = 0 }: any) => void; }\n" ++
                "type G = ({ b = 0 }: any) => void;\n",
            .expect = &.{
                .{
                    .code = 0,
                    .start = 22,
                    .end = 69,
                    .message = "'with' statements are not allowed in strict mode.",
                },
                .{
                    .code = 2410,
                    .start = 22,
                    .end = 69,
                    .message = "The 'with' statement is not supported. All symbols in a 'with' block will have type 'any'.",
                },
                .{ .code = 2371, .start = 82, .end = 83, .message = initializer },
            },
        },
    };
    for (cases) |case| try expectDiagnostics(case);
}

// TS2378：getter 必须返回值。tsc 判的是末尾可达且整段没有 `return`，所以 `throw` 与常真
// 死循环里的 getter 保持沉默。
test "a get accessor must return a value" {
    const missing = "A 'get' accessor must return a value.";
    const cases = [_]Case{
        .{
            .name = "a class getter falls off the end",
            .source = "class C { get m() {} }",
            .expect = &.{.{ .code = 2378, .start = 14, .end = 15, .message = missing }},
        },
        .{
            .name = "an object literal getter falls off the end",
            .source = "const g = { get m() {} };",
            .expect = &.{.{ .code = 2378, .start = 16, .end = 17, .message = missing }},
        },
        // 静默孪生：有 return
        .{
            .name = "a getter that returns",
            .source = "class C { get m() { return 1; } }",
            .expect = &.{},
        },
        // 静默孪生：末尾不可达
        .{
            .name = "a getter that always throws",
            .source = "class C { get m() { throw 1; } }",
            .expect = &.{},
        },
        // 静默孪生：常真循环没有出口
        .{
            .name = "a getter that never falls through",
            .source = "class C { get m() { for (;;) {} } }",
            .expect = &.{},
        },
        // 静默孪生：空的 case 是贯穿，出口由接住它的那条决定
        .{
            .name = "a switch whose clauses all throw",
            .source = "class C { get m() { switch (1) { case 1: case 2: throw 1; default: throw 2; } } }",
            .expect = &.{},
        },
        // 静默孪生：只有 default 且它抛
        .{
            .name = "a switch with only a throwing default",
            .source = "class C { get m() { switch (1) { default: throw 2; } } }",
            .expect = &.{},
        },
        // 没有 default 的 switch 会漏到末尾
        .{
            .name = "a switch without a default falls through to the end",
            .source = "class C { get m() { switch (1) { case 1: throw 1; } } }",
            .expect = &.{.{ .code = 2378, .start = 14, .end = 15, .message = missing }},
        },
        // 标签体里的 break 跳出去以后照样接着走
        .{
            .name = "a labelled break lands after the label",
            .source = "class C { get m() { lab: { break lab; } } }",
            .expect = &.{.{ .code = 2378, .start = 14, .end = 15, .message = missing }},
        },
        // tsc 锚在 `node.name` 上：计算键是整个 `[expr]`，括号与中间的空格、注释都在范围内
        .{
            .name = "a class getter on a computed name",
            .source = "var e = \"k\";\nclass C {\n    get [e]() { }\n}\n",
            .expect = &.{.{ .code = 2378, .start = 31, .end = 34, .message = missing }},
        },
        .{
            .name = "an object literal getter on a computed name",
            .source = "var e = \"k\";\nvar v = { get [e]() { } };\n",
            .expect = &.{.{ .code = 2378, .start = 27, .end = 30, .message = missing }},
        },
        .{
            .name = "a computed name keeps the whitespace in its brackets",
            .source = "var e = \"k\";\nvar v = { get [ e ]() { } };\n",
            .expect = &.{.{ .code = 2378, .start = 27, .end = 32, .message = missing }},
        },
        .{
            .name = "a computed name keeps the comment in its brackets",
            .source = "var e = \"k\";\nvar v = { get [/*c*/ e]() { } };\n",
            .expect = &.{.{ .code = 2378, .start = 27, .end = 36, .message = missing }},
        },
        // 键里的括号与注释不影响外层方括号的定位
        .{
            .name = "a computed name that holds brackets and a trailing comment",
            .source = "declare var a: any, b: any, e: any;\n" ++
                "var v = { get [a[b]]() { } };\nvar w = { get [e /*c*/]() { } };\n",
            .expect = &.{
                .{ .code = 2378, .start = 50, .end = 56, .message = missing },
                .{ .code = 2378, .start = 80, .end = 89, .message = missing },
            },
        },
        // 非计算键仍是名字本身，数字与字符串名字连同引号
        .{
            .name = "a plain name is the name alone",
            .source = "var v = { get foo() { }, get 0() { }, get \"b\"() { } };\n",
            .expect = &.{
                .{ .code = 2378, .start = 14, .end = 17, .message = missing },
                .{ .code = 2378, .start = 29, .end = 30, .message = missing },
                .{ .code = 2378, .start = 42, .end = 45, .message = missing },
            },
        },
        .{
            .name = "a private name is the name alone",
            .source = "class C { get #p() { } }\n",
            .expect = &.{.{ .code = 2378, .start = 14, .end = 16, .message = missing }},
        },
        // 静默孪生：计算键上的 return 与 throw 照旧让末尾不可达；同一份源码里掉出末尾的
        // 那条照报，证明沉默来自 CFA 而不是没走到计算键
        .{
            .name = "a computed getter that returns or throws",
            .source = "var e = \"k\";\nvar v = { get [e]() { return 1; } };\n" ++
                "var w = { get [e]() { throw 1; } };\nvar x = { get [e]() { } };\n",
            .expect = &.{.{ .code = 2378, .start = 100, .end = 103, .message = missing }},
        },
        // `with` 的 body 里 tsc 不报 2378；body 之外的同一个形状照报。前两条 with 诊断属于
        // with 语句自己的规则，与这条规则无关。
        .{
            .name = "a computed getter inside a with body is out of reach",
            .source = "declare const o: any;\nvar e = \"k\";\n" ++
                "with (o) { var v = { get [e]() { } }; }\nvar w = { get [e]() { } };\n",
            .expect = &.{
                .{
                    .code = 0,
                    .start = 35,
                    .end = 74,
                    .message = "'with' statements are not allowed in strict mode.",
                },
                .{
                    .code = 2410,
                    .start = 35,
                    .end = 74,
                    .message = "The 'with' statement is not supported. All symbols in a 'with' block will have type 'any'.",
                },
                .{ .code = 2378, .start = 89, .end = 92, .message = missing },
            },
        },
    };
    for (cases) |case| try expectDiagnostics(case);
}

// 无 body 的 class 访问器是签名，不是可以「掉出末尾」的实现：2378 只对带 body 的访问器
// 成立，缺 body 的那条报错归 parser 的 `checkGrammarAccessor`。缺失节点没有 span，问它
// `with` 范围会越界，所以这条判据必须先问 body 在不在。tsc 在自引用那条另有 TS2502、
// 在没写返回类型的那条另有 TS7033，两者本仓都不建模，这里钉的是不崩、不发 2378、
// 也不与 parser 的 grammar 规则重复报。
test "a class getter without a body is a signature" {
    const cases = [_]Case{
        .{
            .name = "an ambient getter whose return type refers to itself",
            .source = "declare class C {\n    get foo(): typeof this.foo;\n}",
            .expect = &.{},
        },
        .{
            .name = "an ambient getter without a return type",
            .source = "declare class C {\n    get foo();\n}",
            .expect = &.{},
        },
        // ambient 的 `declare class` 之外，缺 body 只在 abstract 成员上合法
        .{
            .name = "an abstract getter keeps the signature",
            .source = "abstract class C { abstract get foo(): number; }",
            .expect = &.{},
        },
        // 非 ambient 的类没有省 body 的地方：tsc 报缺 `{`，锚在成员的最后一个字符上
        .{
            .name = "a getter without a body in a plain class",
            .source = "class C {\n    get foo();\n}",
            .expect = &.{.{ .code = 0, .start = 23, .end = 24, .message = "'{' expected." }},
        },
        .{
            .name = "a getter without a body after a return type",
            .source = "class C { get foo(): number; }",
            .expect = &.{.{ .code = 0, .start = 27, .end = 28, .message = "'{' expected." }},
        },
    };
    for (cases) |case| try expectDiagnostics(case);
}

// 长点分 namespace 没有段数上限：名字链与父容器成员都按源码段数解析，tsc 的合并诊断照常报。
test "long dotted namespaces keep their merge diagnostics" {
    const duplicate = "Duplicate identifier 'p'.";
    const member = "Duplicate identifier 'A'.";
    const enum_merge = "Enum declarations can only merge with namespace or other enum declarations.";
    const cases = [_]Case{
        .{
            .name = "two dotted segments merge an exported class with its namespace",
            .source =
            \\namespace a.b { export class X { static p = 1; } }
            \\namespace a.b.X { export const p = 2; }
            \\
            ,
            .expect = &.{
                .{ .code = 2300, .start = 40, .end = 41, .message = duplicate },
                .{ .code = 2300, .start = 82, .end = 83, .message = duplicate },
            },
        },
        .{
            .name = "ten dotted segments merge an exported class with its namespace",
            .source =
            \\namespace A.B.C.D.E.F.G.H.I.J { export class X { static p = 1; } }
            \\namespace A.B.C.D.E.F.G.H.I.J.X { export const p = 2; }
            \\
            ,
            .expect = &.{
                .{ .code = 2300, .start = 56, .end = 57, .message = duplicate },
                .{ .code = 2300, .start = 114, .end = 115, .message = duplicate },
            },
        },
        // 静默孪生：本地的 class 不与导出的点分 namespace 合并，导出状态不同才是沉默的原因
        .{
            .name = "a local class stays apart from the exported dotted namespace",
            .source =
            \\namespace a.b { class X { static p = 1; } }
            \\namespace a.b.X { export const p = 2; }
            \\
            ,
            .expect = &.{},
        },
        .{
            .name = "a long dotted namespace member occupies its head name in the parent",
            .source =
            \\class P { static A = 1; }
            \\namespace P { export namespace A.B.C.D.E.F.G.H.I { export const x = 1; } }
            \\
            ,
            .expect = &.{
                .{ .code = 2300, .start = 17, .end = 18, .message = member },
                .{ .code = 2300, .start = 57, .end = 58, .message = member },
            },
        },
        // 静默孪生：父容器成员名取名字链头段 A，不是末段 I
        .{
            .name = "a later segment is not the parent member name",
            .source =
            \\class P { static B = 1; }
            \\namespace P { export namespace A.B.C.D.E.F.G.H.I { export const x = 1; } }
            \\
            ,
            .expect = &.{},
        },
        .{
            .name = "a long dotted const enum merge reports on both declarations",
            .source =
            \\namespace A.B.C.D.E.F.G.H.I.J { export const enum E { X } }
            \\namespace A.B.C.D.E.F.G.H.I.J { export namespace E { export const x = 1; } }
            \\
            ,
            .expect = &.{
                .{ .code = 2567, .start = 50, .end = 51, .message = enum_merge },
                .{ .code = 2567, .start = 109, .end = 110, .message = enum_merge },
            },
        },
    };
    for (cases) |case| try expectDiagnostics(case);
}

// 深解构在调高 parser max_depth 后仍一路检查到最深处，不再被语义层自己的 256 截断。
test "a deep binding pattern keeps its initializer diagnostic at a raised parser budget" {
    const initializer = "A parameter initializer is only allowed in a function or constructor implementation.";
    const alloc = testing.allocator;
    const depth: usize = 300;
    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(alloc);

    try source.appendSlice(alloc, "declare function f(");
    for (0..depth) |_| try source.append(alloc, '[');
    try source.appendSlice(alloc, "x = 1");
    for (0..depth) |_| try source.append(alloc, ']');
    try source.appendSlice(alloc, ": any): void;\n");

    var tree = try parser.parse(alloc, source.items, .{ .lang = .ts, .max_depth = 1000 });
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    const name_start: u32 = @intCast("declare function f(".len + depth);
    try expectTreeDiagnostics(&tree, .{
        .name = "deep signature pattern",
        .source = source.items,
        .expect = &.{.{
            .code = 2371,
            .start = name_start,
            .end = name_start + 1,
            .message = initializer,
        }},
    });

    // 同一深度换成实现位就合法，证明上面的命中来自签名判定而不是半路受限
    source.clearRetainingCapacity();
    try source.appendSlice(alloc, "function f(");
    for (0..depth) |_| try source.append(alloc, '[');
    try source.appendSlice(alloc, "x = 1");
    for (0..depth) |_| try source.append(alloc, ']');
    try source.appendSlice(alloc, "): void {}\n");
    var implementation = try parser.parse(alloc, source.items, .{ .lang = .ts, .max_depth = 1000 });
    defer implementation.deinit();
    _ = try parser.semantic.analyze(&implementation, .{ .check = true });
    try expectTreeDiagnostics(&implementation, .{
        .name = "deep implementation pattern",
        .source = source.items,
        .expect = &.{},
    });
}

// 非 parser 产出的树（transfer / reanalyze 只带默认预算）超过语义安全网时留一条码 0 的
// 受限诊断；用调高 parser 预算解析出的深树模拟预算与树深脱节的情况。
test "a binding pattern past the semantic depth budget reports analysis limited" {
    const alloc = testing.allocator;
    const depth: usize = 1030;
    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(alloc);
    try source.appendSlice(alloc, "declare function f(");
    for (0..depth) |_| try source.append(alloc, '[');
    try source.appendSlice(alloc, "x = 1");
    for (0..depth) |_| try source.append(alloc, ']');
    try source.appendSlice(alloc, ": any): void;\n");

    var tree = try parser.parse(alloc, source.items, .{ .lang = .ts, .max_depth = 2000 });
    defer tree.deinit();
    // transfer / reanalyze 的树只带参数里的默认预算 256；按校准后的 4×256=1024 在第 1025 层截断
    tree.max_depth = 256;
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    try expectTreeDiagnostics(&tree, .{
        .name = "binding pattern depth budget",
        .source = source.items,
        .expect = &.{.{
            .code = 0,
            .start = 1044,
            .end = 1059,
            .message = "Semantic analysis is limited: the binding pattern at nesting depth 1025 exceeds the maximum depth of 1024.",
        }},
    });
}

// 深 getter 语句树在调高 parser max_depth 后仍能正常判完，且预算跟同一个值走。
test "a deep getter is still checked at a raised parser budget" {
    const missing = "A 'get' accessor must return a value.";
    const alloc = testing.allocator;
    const depth: usize = 300;
    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(alloc);
    try source.appendSlice(alloc, "const o = { get x() { ");
    for (0..depth) |_| try source.appendSlice(alloc, "switch (c) { case 0: ");
    try source.appendSlice(alloc, "break;");
    for (0..depth) |_| try source.appendSlice(alloc, " }");
    try source.appendSlice(alloc, " } };\n");

    var tree = try parser.parse(alloc, source.items, .{ .lang = .ts, .max_depth = 1000 });
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    try expectTreeDiagnostics(&tree, .{
        .name = "deep getter falls off the end",
        .source = source.items,
        .expect = &.{.{ .code = 2378, .start = 16, .end = 17, .message = missing }},
    });

    // 同一深度最内层改成 throw，所有分支都走不完，证明整棵树确实被扫到了
    source.clearRetainingCapacity();
    try source.appendSlice(alloc, "const o = { get x() { ");
    for (0..depth) |_| try source.appendSlice(alloc, "switch (c) { default: ");
    try source.appendSlice(alloc, "throw 1;");
    for (0..depth) |_| try source.appendSlice(alloc, " }");
    try source.appendSlice(alloc, " } };\n");
    var silent_tree = try parser.parse(alloc, source.items, .{ .lang = .ts, .max_depth = 1000 });
    defer silent_tree.deinit();
    _ = try parser.semantic.analyze(&silent_tree, .{ .check = true });
    try expectTreeDiagnostics(&silent_tree, .{
        .name = "deep getter always throws",
        .source = source.items,
        .expect = &.{},
    });
}

// 默认预算下 parser 放行的深 try getter 不应触发语义受限：128 层曾因语义层按 AST 包装层
// 计数、parser 按递归层数计数而误报；252 层是默认 256 预算下仍能解析的最深边界附近。
test "a getter within the parser budget stays silent at default depth" {
    const alloc = testing.allocator;
    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(alloc);

    const build = struct {
        fn make(allocator: std.mem.Allocator, out: *std.ArrayList(u8), depth: usize) !void {
            try out.appendSlice(allocator, "const o = { get x() { ");
            for (0..depth) |_| try out.appendSlice(allocator, "try { ");
            try out.appendSlice(allocator, "throw 1;");
            for (0..depth) |_| try out.appendSlice(allocator, " } catch (e) { throw 2; }");
            try out.appendSlice(allocator, " } };\n");
        }
    };

    for ([_]usize{ 127, 128, 252 }) |depth| {
        source.clearRetainingCapacity();
        try build.make(alloc, &source, depth);
        var tree = try parser.parse(alloc, source.items, .{ .lang = .ts });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });
        try expectTreeDiagnostics(&tree, .{
            .name = "getter within parser budget",
            .source = source.items,
            .expect = &.{},
        });
    }
}

// getter 扫描超过语义安全网时发一条码 0 诊断，不把没扫完的分支当成「没有 return」或「能走完」。
test "a getter past the semantic depth budget reports analysis limited" {
    const alloc = testing.allocator;
    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(alloc);

    const build = struct {
        fn make(allocator: std.mem.Allocator, out: *std.ArrayList(u8), depth: usize) !void {
            try out.appendSlice(allocator, "const o = { get x() { ");
            for (0..depth) |_| try out.appendSlice(allocator, "try { ");
            try out.appendSlice(allocator, "throw 1;");
            for (0..depth) |_| try out.appendSlice(allocator, " } catch (e) { throw 2; }");
            try out.appendSlice(allocator, " } };\n");
        }
    };

    // 520 层 try 在调高预算下解析；重置为 transfer / reanalyze 带的默认预算 256 后，
    // 校准预算 1024 在第 1025 层（try 语句）截断并发诊断。
    try build.make(alloc, &source, 520);
    var tree = try parser.parse(alloc, source.items, .{ .lang = .ts, .max_depth = 1000 });
    defer tree.deinit();
    tree.max_depth = 256;
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    try expectTreeDiagnostics(&tree, .{
        .name = "getter past depth budget",
        .source = source.items,
        .expect = &.{.{
            .code = 0,
            .start = 16,
            .end = 17,
            .message = "Semantic analysis is limited: the getter body at nesting depth 1025 exceeds the maximum depth of 1024.",
        }},
    });
}

// TS2481 与含 `var` 的名字表：四个缺陷与邻近形态逐条按 tsc 7.1.1-rc 钉住。
// 每对静默形态都和会报的孪生放进同一份源码，证明沉默来自判定边界而不是没走到规则。
test "static block var rules match tsc" {
    const cases = [_]Case{
        .{
            .name = "a function group is TS2300 while its var-less twin still reports TS2481",
            .source = "class C { static { let x; var x; function x() {} } }\n" ++
                "class D { static { let y; var y; } }\n",
            .expect = &.{
                .{ .code = 2300, .start = 23, .end = 24, .message = "Duplicate identifier 'x'." },
                .{ .code = 2300, .start = 30, .end = 31, .message = "Duplicate identifier 'x'." },
                .{ .code = 2300, .start = 42, .end = 43, .message = "Duplicate identifier 'x'." },
                .{
                    .code = 2451,
                    .start = 76,
                    .end = 77,
                    .message = "Cannot redeclare block-scoped variable 'y'.",
                },
                .{
                    .code = 2451,
                    .start = 83,
                    .end = 84,
                    .message = "Cannot redeclare block-scoped variable 'y'.",
                },
                .{
                    .code = 2481,
                    .start = 83,
                    .end = 84,
                    .message = "Cannot initialize outer scoped variable 'y' in the same scope as" ++
                        " block scoped declaration 'y'.",
                },
            },
        },
        .{
            .name = "an own static block var stops at itself while its sibling reports",
            .source = "{ let x; class C { static { var x; let y; var y; } } }\n",
            .expect = &.{
                .{
                    .code = 2451,
                    .start = 39,
                    .end = 40,
                    .message = "Cannot redeclare block-scoped variable 'y'.",
                },
                .{
                    .code = 2451,
                    .start = 46,
                    .end = 47,
                    .message = "Cannot redeclare block-scoped variable 'y'.",
                },
                .{
                    .code = 2481,
                    .start = 46,
                    .end = 47,
                    .message = "Cannot initialize outer scoped variable 'y' in the same scope as" ++
                        " block scoped declaration 'y'.",
                },
            },
        },
        .{
            .name = "an inner block var shadows a later let beside a silent outer var twin",
            .source = "class C { static { { let y; } var y; { var x; let x; } } }\n",
            .expect = &.{
                .{
                    .code = 2481,
                    .start = 43,
                    .end = 44,
                    .message = "Cannot initialize outer scoped variable 'x' in the same scope as" ++
                        " block scoped declaration 'x'.",
                },
            },
        },
        .{
            .name = "a typed var anchors TS2481 on the name alone",
            .source = "class C { static { let x; var x: number; } }\n",
            .expect = &.{
                .{
                    .code = 2451,
                    .start = 23,
                    .end = 24,
                    .message = "Cannot redeclare block-scoped variable 'x'.",
                },
                .{
                    .code = 2451,
                    .start = 30,
                    .end = 31,
                    .message = "Cannot redeclare block-scoped variable 'x'.",
                },
                .{
                    .code = 2481,
                    .start = 30,
                    .end = 31,
                    .message = "Cannot initialize outer scoped variable 'x' in the same scope as" ++
                        " block scoped declaration 'x'.",
                },
            },
        },
        .{
            .name = "a function overload group with a var is TS2300 at every name",
            .source = "class C { static { let x; var x; function x(a: number): void;" ++
                " function x(a: any) {} } }\n",
            .expect = &.{
                .{ .code = 2300, .start = 23, .end = 24, .message = "Duplicate identifier 'x'." },
                .{ .code = 2300, .start = 30, .end = 31, .message = "Duplicate identifier 'x'." },
                .{ .code = 2300, .start = 42, .end = 43, .message = "Duplicate identifier 'x'." },
                .{ .code = 2300, .start = 71, .end = 72, .message = "Duplicate identifier 'x'." },
            },
        },
        .{
            .name = "const and typed let both anchor TS2481 on the var name",
            .source = "class C { static { const x = 1; var x; } }\n" ++
                "class D { static { let y: number; var y; } }\n",
            .expect = &.{
                .{
                    .code = 2451,
                    .start = 25,
                    .end = 26,
                    .message = "Cannot redeclare block-scoped variable 'x'.",
                },
                .{
                    .code = 2451,
                    .start = 36,
                    .end = 37,
                    .message = "Cannot redeclare block-scoped variable 'x'.",
                },
                .{
                    .code = 2481,
                    .start = 36,
                    .end = 37,
                    .message = "Cannot initialize outer scoped variable 'x' in the same scope as" ++
                        " block scoped declaration 'x'.",
                },
                .{
                    .code = 2451,
                    .start = 66,
                    .end = 67,
                    .message = "Cannot redeclare block-scoped variable 'y'.",
                },
                .{
                    .code = 2451,
                    .start = 81,
                    .end = 82,
                    .message = "Cannot redeclare block-scoped variable 'y'.",
                },
                .{
                    .code = 2481,
                    .start = 81,
                    .end = 82,
                    .message = "Cannot initialize outer scoped variable 'y' in the same scope as" ++
                        " block scoped declaration 'y'.",
                },
            },
        },
    };
    for (cases) |case| try expectDiagnostics(case);
}

// tsc 的 binder 在冲突的两侧声明位各报一条；yuku 的 2451/2300 也逐位对齐。
// 位置锚在声明名本身，不带 `: T` 类型标注。
test "a redeclaration reports every declaration site" {
    const block = "Cannot redeclare block-scoped variable 'x'.";
    const cases = [_]Case{
        .{
            .name = "two block-scoped declarations",
            .source = "let x = 1;\nlet x = 2;\n",
            .expect = &.{
                .{ .code = 2451, .start = 4, .end = 5, .message = block },
                .{ .code = 2451, .start = 15, .end = 16, .message = block },
            },
        },
        .{
            .name = "a function body let and var share one group",
            .source = "function f() { let x; var x; }\n",
            .expect = &.{
                .{ .code = 2451, .start = 19, .end = 20, .message = block },
                .{ .code = 2451, .start = 26, .end = 27, .message = block },
            },
        },
        .{
            .name = "typed declarations anchor on the name token",
            .source = "let x: number; let x: string;\n",
            .expect = &.{
                .{ .code = 2451, .start = 4, .end = 5, .message = block },
                .{ .code = 2451, .start = 19, .end = 20, .message = block },
            },
        },
        .{
            .name = "a namespace body reports each let",
            .source = "namespace N { let x; let x; }\n",
            .expect = &.{
                .{ .code = 2451, .start = 18, .end = 19, .message = block },
                .{ .code = 2451, .start = 25, .end = 26, .message = block },
            },
        },
        .{
            .name = "three declarations each report once",
            .source = "let x; let x; let x;\n",
            .expect = &.{
                .{ .code = 2451, .start = 4, .end = 5, .message = block },
                .{ .code = 2451, .start = 11, .end = 12, .message = block },
                .{ .code = 2451, .start = 18, .end = 19, .message = block },
            },
        },
    };
    for (cases) |case| try expectDiagnostics(case);
}

// 组内含函数声明时 tsc 先绑函数，整组按 TS2300 报在每个声明位。
test "a function group reports duplicate identifiers at every site" {
    const source = "class C { static { let x; var x; function x() {} } }\n";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });

    var seen: usize = 0;
    for (tree.diagnostics.items) |diagnostic| {
        if (diagnostic.code != 2300 and diagnostic.code != 2451) continue;
        const expected_start: u32 = switch (seen) {
            0 => 23,
            1 => 30,
            2 => 42,
            else => return error.UnexpectedRedeclaration,
        };
        try testing.expectEqual(@as(u16, 2300), diagnostic.code);
        try testing.expectEqual(expected_start, diagnostic.span.start);
        try testing.expectEqual(expected_start + 1, diagnostic.span.end);
        try testing.expectEqualStrings("Duplicate identifier 'x'.", diagnostic.message);
        seen += 1;
    }
    try testing.expectEqual(@as(usize, 3), seen);
}

// 负例自证：合法的 `var x; var x;` 真的进了同一个符号（两条声明都在 decls 里）才沉默；
// 同一绑定路径换成 `var x; let x;` 立刻在两个声明位报 2300。
test "legal duplicate var declarations stay silent after both bind" {
    const source = "var x; var x;\n";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    const sem = try parser.semantic.analyze(&tree, .{ .check = true });
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);

    var found: ?parser.semantic.SymbolId = null;
    for (sem.symbols, 0..) |symbol, index| {
        if (!std.mem.eql(u8, tree.string(symbol.name), "x")) continue;
        found = @fromBackingInt(@intCast(index));
    }
    const id = found orelse return error.SymbolNotFound;
    try testing.expectEqual(@as(usize, 2), sem.decls(id).len);

    try expectDiagnostics(.{
        .name = "the same binding path reports when the kinds conflict",
        .source = "var x; let x;\n",
        .expect = &.{
            .{ .code = 2300, .start = 4, .end = 5, .message = "Duplicate identifier 'x'." },
            .{ .code = 2300, .start = 11, .end = 12, .message = "Duplicate identifier 'x'." },
        },
    });
}

// JS 的块级 var 冲突与 TS 走同一套名字表：报在 var 名上的是 TS2481。函数体里两边同属
// 一张表，只报 TS2451；负例走到同一个判定（同一形状换成块就出 2481）。
test "js hoisting vars use the shared table" {
    const block = "Cannot redeclare block-scoped variable 'x'.";
    const outer = "Cannot initialize outer scoped variable 'x' in the same scope as" ++
        " block scoped declaration 'x'.";
    try expectDiagnostics(.{
        .name = "js block let and var",
        .source = "{ let x; var x; }\n",
        .lang = .js,
        .expect = &.{.{ .code = 2481, .start = 13, .end = 14, .message = outer }},
    });
    try expectDiagnostics(.{
        .name = "js function body let and var",
        .source = "function f() { let x; var x; }\n",
        .lang = .js,
        .expect = &.{
            .{ .code = 2451, .start = 19, .end = 20, .message = block },
            .{ .code = 2451, .start = 26, .end = 27, .message = block },
        },
    });
}

// 非简单 catch 参数与体内 `var` 是 ECMAScript 早错误，只报冲突对的两侧；外层同名参数
// 与 `var` 本来可以并存，不能跟着报。简单 catch 参数的 annex B 豁免是负例。
test "a destructured catch parameter reports only the conflicting var" {
    try expectDiagnostics(.{
        .name = "destructured catch parameter and var",
        .source = "function f(x) { try {} catch ({ x }) { var x; } }\n",
        .expect = &.{
            .{ .code = 2300, .start = 32, .end = 33, .message = "Duplicate identifier 'x'." },
            .{ .code = 2300, .start = 43, .end = 44, .message = "Duplicate identifier 'x'." },
        },
    });
    try expectDiagnostics(.{
        .name = "simple catch parameter allows the var",
        .source = "function f() { try {} catch (x) { var x; } }\n",
        .expect = &.{},
    });
}

// 同名 namespace 体的未导出子声明各在本体本地表里：跨体不合并（A/D 沉默），同体仍按
// class / enum 与 namespace 成员表报 TS2300（B/E 孪生证明规则确实走到）。
test "namespace bodies keep local children in separate tables" {
    const duplicate = "Duplicate identifier 'x'.";
    try expectDiagnostics(.{
        .name = "local table boundaries and same-body member conflicts",
        .source =
        \\namespace A { class C { static x = 1; } }
        \\namespace A { namespace C { export var x = 2; } }
        \\namespace B { class C { static x = 1; } namespace C { export var x = 2; } }
        \\namespace D { enum C { x = 1 } }
        \\namespace D { namespace C { export var x = 2; } }
        \\namespace E { enum C { x = 1 } namespace C { export var x = 2; } }
        \\
        ,
        .expect = &.{
            .{ .code = 2300, .start = 123, .end = 124, .message = duplicate },
            .{ .code = 2300, .start = 157, .end = 158, .message = duplicate },
            .{ .code = 2300, .start = 274, .end = 275, .message = duplicate },
            .{ .code = 2300, .start = 307, .end = 308, .message = duplicate },
        },
    });
}

// ambient module 的符号表按解码后的模块名共享，引号写法不改变名字；不同模块名各在各的
// 表里（n/o 沉默是同一源码里的孪生对照）。
test "ambient module tables follow the decoded module name" {
    const duplicate = "Duplicate identifier 'x'.";
    try expectDiagnostics(.{
        .name = "quoted module names normalize and split by name",
        .source =
        \\declare module "m" { class C { static x: number; } }
        \\declare module 'm' { namespace C { export var x: number; } }
        \\declare module "n" { class C { static x: number; } }
        \\declare module 'o' { namespace C { export var x: number; } }
        \\
        ,
        .expect = &.{
            .{ .code = 2300, .start = 38, .end = 39, .message = duplicate },
            .{ .code = 2300, .start = 99, .end = 100, .message = duplicate },
        },
    });
}

// export class 与 export namespace 先在模块导出表里合并；同名的本地 namespace 另在本地表，
// 既报 TS2395 也不能让导出表那一对漏掉 TS2300。
test "mixed namespace visibility keeps the exported pair in the member table" {
    const mixed = "Individual declarations in merged declaration 'C' must be all exported or all local.";
    const duplicate = "Duplicate identifier 'x'.";
    try expectDiagnostics(.{
        .name = "exported class and namespace report beside a local namespace",
        .source =
        \\export class C { static x = 1; }
        \\export namespace C { export var x = 2; }
        \\namespace C { export var x = 3; }
        \\
        ,
        .expect = &.{
            .{ .code = 2395, .start = 13, .end = 14, .message = mixed },
            .{ .code = 2300, .start = 24, .end = 25, .message = duplicate },
            .{ .code = 2395, .start = 50, .end = 51, .message = mixed },
            .{ .code = 2300, .start = 65, .end = 66, .message = duplicate },
            .{ .code = 2395, .start = 84, .end = 85, .message = mixed },
        },
    });
    const cases = [_]Case{
        .{
            .name = "exported class and exported namespace keep their member conflict",
            .source = "export class C { static x = 1; }\nexport namespace C { export var x = 2; }\n",
            .expect = &.{
                .{ .code = 2300, .start = 24, .end = 25, .message = duplicate },
                .{ .code = 2300, .start = 65, .end = 66, .message = duplicate },
            },
        },
        // 静默孪生：本地 namespace 与导出 class 跨表，tsc 只报 TS2395 不报 TS2300
        .{
            .name = "local class and exported namespace stay in separate member tables",
            .source = "class C { static x = 1; }\nexport namespace C { export var x = 2; }\n",
            .expect = &.{
                .{ .code = 2395, .start = 6, .end = 7, .message = mixed },
                .{ .code = 2395, .start = 43, .end = 44, .message = mixed },
            },
        },
        // .d.ts 外部模块的隐式导出上下文：未写 export 的 namespace 仍和导出 class 进同一张
        // 导出表，TS2395 与 TS2300 同时成立
        .{
            .name = "dts implicit exports share the module export table",
            .lang = .dts,
            .source = "export declare class C { static x: number; }\ndeclare namespace C { export var x: number; }\n",
            .expect = &.{
                .{ .code = 2395, .start = 21, .end = 22, .message = mixed },
                .{ .code = 2300, .start = 32, .end = 33, .message = duplicate },
                .{ .code = 2395, .start = 63, .end = 64, .message = mixed },
                .{ .code = 2300, .start = 78, .end = 79, .message = duplicate },
            },
        },
    };
    for (cases) |case| try expectDiagnostics(case);
}

// TS2434 按 namespace 自身的符号查先后：本地 namespace 看同体本地符号（含导出声明的本地
// 别名），导出 namespace 只看导出符号表，跨体的本地/导出不合并（M 沉默、N 报、Q 只报 2395）。
test "namespace position follows the namespace's own symbol table" {
    const mixed = "Individual declarations in merged declaration 'C' must be all exported or all local.";
    const mixed_e = "Individual declarations in merged declaration 'E' must be all exported or all local.";
    const before = "A namespace declaration cannot be located prior to a class or function with which it is merged.";
    try expectDiagnostics(.{
        .name = "local and exported namespaces use different position symbols",
        .source =
        \\namespace N { namespace C { export var x = 1; } export class C { static x = 2; } }
        \\namespace M { namespace D { export var y = 1; } }
        \\namespace M { export class D { static y = 2; } }
        \\namespace Q { export namespace E { export var z = 1; } class E { static z = 2; } }
        \\
        ,
        .expect = &.{
            .{ .code = 2395, .start = 24, .end = 25, .message = mixed },
            .{ .code = 2434, .start = 24, .end = 25, .message = before },
            .{ .code = 2395, .start = 61, .end = 62, .message = mixed },
            .{ .code = 2395, .start = 213, .end = 214, .message = mixed_e },
            .{ .code = 2395, .start = 243, .end = 244, .message = mixed_e },
        },
    });
}

// ambient namespace 体在无独立 export 声明时隐式导出，显式 export 与隐式导出的同名成员在
// 同一张表里；M 的不同成员名是沉默对照。
test "ambient namespace members share the implicit export table" {
    const duplicate = "Duplicate identifier 'x'.";
    try expectDiagnostics(.{
        .name = "implicit and explicit ambient exports collide",
        .source =
        \\declare namespace N { class C { static x: number; } export namespace C { export var x: number; } }
        \\declare namespace M { class C { static x: number; } namespace C { export var y: number; } }
        \\
        ,
        .expect = &.{
            .{ .code = 2300, .start = 39, .end = 40, .message = duplicate },
            .{ .code = 2300, .start = 84, .end = 85, .message = duplicate },
        },
    });
}
