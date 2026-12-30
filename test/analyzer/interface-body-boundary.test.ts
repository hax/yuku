import { describe, expect, test } from "bun:test";
import { parse, print } from "yuku";

const options = {
  lang: "ts",
  analyze: true,
  semanticErrors: true,
  path: "input.ts",
  attachComments: true,
} as const;

const missingSeparatorNext =
  "Expected ';', ',', or a line break between type members, but found 'Next'";
const missingBrace =
  "Expected '}' to close the object type, but found 'interface'";
const missingSeparatorBogus =
  "Expected ';', ',', or a line break between type members, but found 'bogus'";
const coverInitMessage =
  "An '=' can only follow a property name when the containing object literal is part of a destructuring pattern";

const stripSpans = (value: unknown): unknown => {
  if (Array.isArray(value)) return value.map(stripSpans);
  if (value === null || typeof value !== "object") return value;
  return Object.fromEntries(
    Object.entries(value)
      .filter(([key]) => key !== "start" && key !== "end")
      .map(([key, child]) => [key, stripSpans(child)]),
  );
};

const topTypes = (file: { program: { body: readonly { type: string }[] } }) =>
  file.program.body.map((node) => node.type);
const messages = (file: { diagnostics: readonly { message: string }[] }) =>
  file.diagnostics.map((diagnostic) => diagnostic.message);
const bindings = (file: { bindings: readonly { name: string; scope: { kind: string } }[] }) =>
  file.bindings.map((binding) => [binding.name, binding.scope.kind]);

describe("interface body boundary at the next declaration", () => {
  test("keeps both interfaces and their binding owners at program, function and namespace level", () => {
    const cases = [
      {
        source: "interface I { x:number\ninterface Next { y:number }",
        top: ["TSInterfaceDeclaration", "TSInterfaceDeclaration"],
        bindings: [
          ["I", "module"],
          ["Next", "module"],
        ],
        printed:
          "interface I {\n  x: number;\n}\ninterface Next {\n  y: number;\n}",
      },
      {
        source:
          "function outer(){\ninterface I { x:number\ninterface Next { y:number }\n}",
        top: ["FunctionDeclaration"],
        bindings: [
          ["outer", "module"],
          ["I", "functionBody"],
          ["Next", "functionBody"],
        ],
        printed:
          "function outer() {\n  interface I {\n    x: number;\n  }\n  interface Next {\n    y: number;\n  }\n}",
      },
      {
        source:
          "namespace N {\ninterface I { x:number\ninterface Next { y:number }\n}",
        top: ["TSModuleDeclaration"],
        bindings: [
          ["N", "module"],
          ["I", "tsModule"],
          ["Next", "tsModule"],
        ],
        printed:
          "namespace N {\n  interface I {\n    x: number;\n  }\n  interface Next {\n    y: number;\n  }\n}",
      },
    ];
    for (const item of cases) {
      const file = parse(item.source, options);
      expect(topTypes(file)).toEqual(item.top);
      expect(bindings(file)).toEqual(item.bindings);
      expect(messages(file)).toEqual([missingBrace]);

      const owner =
        item.top[0] === "FunctionDeclaration"
          ? (file.program.body[0] as any).body.body
          : item.top[0] === "TSModuleDeclaration"
            ? (file.program.body[0] as any).body.body
            : file.program.body;
      expect(owner.map((node: any) => node.type)).toEqual([
        "TSInterfaceDeclaration",
        "TSInterfaceDeclaration",
      ]);
      expect(owner[0].body.body.map((member: any) => member.key.name)).toEqual(["x"]);
      expect(owner[1].body.body.map((member: any) => member.key.name)).toEqual(["y"]);
      expect(print(file).code).toBe(item.printed);

      const separated = parse(item.printed, options);
      expect(separated.diagnostics).toEqual([]);
      expect(separated.program.body.map((node): string => node.type)).toEqual(item.top);
      expect(stripSpans(file.program)).toEqual(stripSpans(separated.program));
      expect(bindings(separated)).toEqual(item.bindings);
      file.reanalyze();
      expect(bindings(file)).toEqual(item.bindings);
    }
  });

  test("keeps a following private enum member and successor after an unclosed-interface boundary", () => {
    const source =
      "interface I { x:number\ninterface Next { y:number }\nenum E { #x = 1, y = 2 }\nconst after = 1;";
    const withOnlyBraceAdded = source.replace("x:number\n", "x:number }\n");
    const file = parse(source, options);
    const control = parse(withOnlyBraceAdded, options);
    const enumMessage = "An enum member cannot be named with a private identifier.";

    expect(messages(file)).toEqual([missingBrace, enumMessage]);
    // Adding only the missing brace is the pristine 4352 path: no boundary
    // recovery runs and only the enum private-member diagnostic remains.
    expect(messages(control)).toEqual([enumMessage]);
    expect(topTypes(file)).toEqual([
      "TSInterfaceDeclaration",
      "TSInterfaceDeclaration",
      "TSEnumDeclaration",
      "VariableDeclaration",
    ]);
    expect(topTypes(control)).toEqual(topTypes(file));
    expect(stripSpans(file.program)).toEqual(stripSpans(control.program));

    const expectedBindings = [
      ["I", "module"],
      ["Next", "module"],
      ["E", "module"],
      ["y", "block"],
      ["after", "module"],
    ];
    expect(bindings(file)).toEqual(expectedBindings);
    expect(bindings(control)).toEqual(expectedBindings);
    const first = file.program.body[0] as any;
    const next = file.program.body[1] as any;
    const enumDeclaration = file.program.body[2] as any;
    expect(first.body.body.map((member: any) => member.key.name)).toEqual(["x"]);
    expect(next.body.body.map((member: any) => member.key.name)).toEqual(["y"]);
    expect(enumDeclaration.id.name).toBe("E");
    expect(
      enumDeclaration.body.members.map((member: any) => [
        member.id.type,
        member.id.name,
        member.computed,
      ]),
    ).toEqual([
      ["PrivateIdentifier", "x", false],
      ["Identifier", "y", false],
    ]);
    expect(
      (file.program.body[3] as any).declarations.map((declaration: any) => [
        declaration.id.name,
        declaration.init.type,
        declaration.init.value,
      ]),
    ).toEqual([["after", "Literal", 1]]);
    expect(file.references).toEqual([]);

    file.reanalyze();
    expect(bindings(file)).toEqual(expectedBindings);
    expect(messages(file)).toEqual([missingBrace, enumMessage]);
  });

  test("keeps only the same-line interface declaration head; legal interface members are untouched", () => {
    const legal = [
      ["interface I { x:number\ninterface: string; }", ["x", "interface"]],
      ["interface I { x:number\ninterface<T>(v:T):T; }", ["x", "interface"]],
      ["interface I { x:number\ninterface\nNext: string; }", ["x", "interface", "Next"]],
      [
        "interface I { enum: string; type: number; namespace: boolean; interface(): void; }",
        ["enum", "type", "namespace", "interface"],
      ],
    ] as const;
    for (const [source, members] of legal) {
      const file = parse(source, options);
      expect(topTypes(file)).toEqual(["TSInterfaceDeclaration"]);
      expect(file.diagnostics).toEqual([]);
      expect(
        (file.program.body[0] as any).body.body.map((member: any) => member.key.name),
      ).toEqual(members);
    }

    // These heads are deliberately withdrawn from the first slice. They
    // recover exactly as the formal 650 baseline, not as a boundary.
    const withdrawn = [
      "interface I { x:number\ntype T = number;",
      "interface I { x:number\nnamespace N {}",
      "interface I { x:number\nenum E { A }",
      "interface I { x:number\ndeclare function f(): void;",
    ];
    for (const source of withdrawn) {
      const file = parse(source, options);
      expect(file.program.body).toEqual([]);
      expect(file.diagnostics).toHaveLength(1);
      expect(file.diagnostics[0]!.message).toContain(
        "Expected ';', ',', or a line break between type members, but found",
      );
    }
  });

  test("does not reinterpret complete enum members after a bad separator", () => {
    for (const source of [
      "interface I { enum(): A | B bogus }\nconst after=1;",
      "interface I { enum: A | B bogus }\nconst after=1;",
    ]) {
      const file = parse(source, options);
      expect(topTypes(file)).toEqual(["VariableDeclaration"]);
      expect(messages(file)).toEqual([missingSeparatorBogus]);
      expect(bindings(file)).toEqual([["after", "module"]]);
      expect(print(file).code).toBe("const after = 1;");
    }

    for (const [source, member] of [
      ["interface I { enum(): A | B; }\nconst after=1;", "enum"],
      ["interface I { enum: A | B; }\nconst after=1;", "enum"],
    ] as const) {
      const file = parse(source, options);
      expect(topTypes(file)).toEqual(["TSInterfaceDeclaration", "VariableDeclaration"]);
      expect(file.diagnostics).toEqual([]);
      expect((file.program.body[0] as any).body.body[0].key.name).toBe(member);
      expect(file.references.map((reference) => reference.name)).toEqual(["A", "B"]);
    }
  });

  test("admits a sibling only when both interface keywords are source-exact", () => {
    const escaped = "Keywords cannot contain escape characters";
    const cases = [
      {
        source: "interface I { x:number\ninterf\\u0061ce Next { y:number } }",
        messages: [missingSeparatorNext],
      },
      {
        source: "interf\\u0061ce I { x:number\ninterface Next { y:number }",
        messages: [escaped, missingSeparatorNext],
      },
      {
        source:
          "interf\\u0061ce I { x:number\ninterf\\u0061ce Next { y:number } }",
        messages: [escaped, missingSeparatorNext],
      },
    ];
    for (const item of cases) {
      const file = parse(item.source, options);
      expect(topTypes(file)).toEqual([]);
      expect(messages(file)).toEqual(item.messages);
      expect(file.bindings).toEqual([]);
      expect(print(file).code).toBe("");
    }

    // The parent parser's own escaped-keyword entry diagnostic/recovery is
    // untouched: this is not a new sibling admission.
    const standalone = parse("interf\\u0061ce I { x:number }", options);
    expect(topTypes(standalone)).toEqual(["TSInterfaceDeclaration"]);
    expect(messages(standalone)).toEqual([escaped]);
    expect(bindings(standalone)).toEqual([["I", "module"]]);
  });

  test("an escaped declaration name is still legal when the keyword is exact", () => {
    const source = "interface I { x:number\ninterface N\\u0065xt { y:number }";
    const file = parse(source, options);
    expect(topTypes(file)).toEqual(["TSInterfaceDeclaration", "TSInterfaceDeclaration"]);
    expect(messages(file)).toEqual([missingBrace]);
    expect(bindings(file)).toEqual([
      ["I", "module"],
      ["Next", "module"],
    ]);

    const direct = parse(
      "interface I { x:number }\ninterface N\\u0065xt { y:number }",
      options,
    );
    expect(direct.diagnostics).toEqual([]);
    expect(stripSpans(file.program)).toEqual(stripSpans(direct.program));
    expect(print(file).code).toContain("interface Next {");

    // A detached edit of both ends uses the current decoded names, not the
    // old escaped name text.
    const detached = structuredClone(file.program) as any;
    detached.body[0].id.name = "Renamed";
    detached.body[0].body.body[0].key.name = "z";
    detached.body[1].id.name = "Final";
    detached.body[1].body.body[0].key.name = "w";
    const edited = print(detached).code;
    expect(edited).not.toContain("\\u0065");
    const reparsed = parse(edited, options);
    expect(reparsed.diagnostics).toEqual([]);
    expect(reparsed.program.body.map((node: any) => node.id.name)).toEqual([
      "Renamed",
      "Final",
    ]);
    expect(
      reparsed.program.body.map((node: any) => node.body.body[0].key.name),
    ).toEqual(["z", "w"]);
    expect(bindings(reparsed)).toEqual([
      ["Renamed", "module"],
      ["Final", "module"],
    ]);
  });

  test("handles comments according to the same line-terminator rule", () => {
    const inlineComment = parse(
      "interface I { x:number\ninterface /* c */ Next { y:number }",
      options,
    );
    expect(topTypes(inlineComment)).toEqual([
      "TSInterfaceDeclaration",
      "TSInterfaceDeclaration",
    ]);
    expect(messages(inlineComment)).toEqual([missingBrace]);
    expect(print(inlineComment).code).toContain("interface /* c */ Next {");
    expect(parse(print(inlineComment).code, options).diagnostics).toEqual([]);

    for (const comment of ["// c\n", "/*\n c */ "]) {
      const source = `interface I { x:number\ninterface ${comment}Next: string; }`;
      const file = parse(source, options);
      expect(topTypes(file)).toEqual(["TSInterfaceDeclaration"]);
      expect(file.diagnostics).toEqual([]);
      expect(
        (file.program.body[0] as any).body.body.map((member: any) => member.key.name),
      ).toEqual(["x", "interface", "Next"]);
    }

    // A no-newline block comment plus a colon is not a valid member and not a
    // valid interface declaration; it must still report the missing brace.
    const noNewlineColon = parse(
      "interface I { x:number\ninterface /* c */ Next: string; }",
      options,
    );
    expect(topTypes(noNewlineColon)).toEqual(["TSInterfaceDeclaration"]);
    expect(messages(noNewlineColon)).toEqual([
      missingBrace,
      "Expected '{' to start the interface body, but found ':'",
    ]);
  });

  test("continues through consecutive repaired interfaces and does not swallow real extra braces", () => {
    const consecutive = parse(
      "interface I { x:number\ninterface Next { y:number\ninterface Third { z:number }",
      options,
    );
    expect(topTypes(consecutive)).toEqual([
      "TSInterfaceDeclaration",
      "TSInterfaceDeclaration",
      "TSInterfaceDeclaration",
    ]);
    expect(
      consecutive.program.body.map((node) => (node as any).body.body.length),
    ).toEqual([1, 1, 1]);
    expect(messages(consecutive)).toEqual([missingBrace, missingBrace]);

    const extraBrace = parse(
      "interface I { x:number\ninterface Next { y:number }\n}",
      options,
    );
    expect(topTypes(extraBrace)).toEqual([
      "TSInterfaceDeclaration",
      "TSInterfaceDeclaration",
    ]);
    expect(messages(extraBrace)).toEqual([
      missingBrace,
      "Expected an expression, but found '}'",
    ]);

    const emptyI = parse("interface I { interface Next { y:number } }\n", options);
    expect(topTypes(emptyI)).toEqual(["TSInterfaceDeclaration", "TSInterfaceDeclaration"]);
    expect((emptyI.program.body[0] as any).body.body).toEqual([]);
    expect(messages(emptyI)).toEqual([
      missingBrace,
      "Expected an expression, but found '}'",
    ]);
  });

  test("does not claim a following interface was kept when that header itself is bad or truncated", () => {
    const cases = [
      [
        "interface I { x:number\ninterface Next",
        "Expected '{' to start the interface body, but found end of file",
      ],
      [
        "interface I { x:number\ninterface Next {",
        "Expected '}' to close the object type, but found end of file",
      ],
      [
        "interface I { x:number\ninterface Next: string;",
        "Expected '{' to start the interface body, but found ':'",
      ],
    ] as const;
    for (const [source, second] of cases) {
      const file = parse(source, options);
      expect(topTypes(file)).toEqual(["TSInterfaceDeclaration"]);
      expect(messages(file)).toEqual([missingBrace, second]);
      expect(bindings(file)).toEqual([["I", "module"]]);
      expect(print(file).code).toContain("interface I {");

      // The brace-only formal 650 oracle has exactly the same old successor
      // loss, with no fabricated Next and only the header's own error.
      const oracle = parse(source.replace("x:number\n", "x:number }\n"), options);
      expect(topTypes(oracle)).toEqual(["TSInterfaceDeclaration"]);
      expect(messages(oracle)).toEqual([second]);
      expect(stripSpans(file.program)).toEqual(stripSpans(oracle.program));
    }
  });

  test("only direct program/function/module-block statements opt in; .other owners stay parent", () => {
    const single = parse(
      "if (ok) interface I { x:number\ninterface Next { y:number }",
      options,
    );
    expect(single.program.body).toEqual([]);
    expect(messages(single)).toEqual([missingSeparatorNext]);
    expect(single.bindings).toEqual([]);

    const block = parse(
      "if (ok) { interface I { x:number\ninterface Next { y:number } }",
      options,
    );
    expect(topTypes(block)).toEqual(["IfStatement"]);
    expect(messages(block)).toEqual([
      missingSeparatorNext,
      "Expected an expression, but found '}'",
    ]);
    expect(block.bindings).toEqual([]);

    const bareBlock = parse(
      "{ interface I { x:number\ninterface Next { y:number } }",
      options,
    );
    expect(topTypes(bareBlock)).toEqual(["BlockStatement"]);
    expect(messages(bareBlock)).toEqual([
      missingSeparatorNext,
      "Expected an expression, but found '}'",
    ]);
    expect(bareBlock.bindings).toEqual([]);

    const switchCase = parse(
      "switch (x) { case 1: interface I { x:number\ninterface Next { y:number } }",
      options,
    );
    expect(switchCase.program.body).toEqual([]);
    expect(messages(switchCase)).toEqual([
      missingSeparatorNext,
      "Expected '}' to close the 'switch' body, but found 'Next'",
    ]);
    expect(switchCase.bindings).toEqual([]);
  });

  test("does not extend recovery into type literals", () => {
    const file = parse("type T = { x:number\ninterface Next { y:number } }", options);
    expect(file.program.body).toEqual([]);
    expect(messages(file)).toEqual([
      "Expected ';', ',', or a line break between type members, but found 'Next'",
      "Expected a type, but found 'Next'",
    ]);

    const nested = parse(
      "interface I { f: { x:number\ninterface Next { y:number } } }",
      options,
    );
    expect(nested.program.body).toEqual([]);
    expect(messages(nested)).toEqual([
      "Expected ';', ',', or a line break between type members, but found 'Next'",
      "Expected a type, but found 'Next'",
    ]);

    const legal = parse("type T = { x:number\ninterface: string; }", options);
    expect(topTypes(legal)).toEqual(["TSTypeAliasDeclaration"]);
    expect(legal.diagnostics).toEqual([]);
  });

  test("keeps UTF-16 diagnostic spans and agrees with tokens/preserveParens mode", () => {
    const source =
      "const s = '😀';\ninterface I { x:number\ninterface Next { y:number }";
    const base = parse(source, options);
    const diagnostic = base.diagnostics[0] as any;
    expect(diagnostic.message).toBe(missingBrace);
    expect(source.slice(diagnostic.start, diagnostic.end)).toBe("interface");
    expect(diagnostic.start).toBe(source.indexOf("interface Next"));

    const tokensMode = parse(source, {
      ...options,
      tokens: true,
      preserveParens: false,
    });
    expect(stripSpans(tokensMode.program)).toEqual(stripSpans(base.program));
    expect(messages(tokensMode)).toEqual([missingBrace]);
    expect(tokensMode.diagnostics[0]!.start).toBe(diagnostic.start);
  });

  test("keeps a newline comment attached to the following declaration", () => {
    const recovered = parse(
      "interface I { x:number\n// hello\ninterface Next { y:number }",
      options,
    );
    const oracle = parse(
      "interface I { x:number }\n// hello\ninterface Next { y:number }",
      options,
    );
    expect(messages(recovered)).toEqual([missingBrace]);
    expect(oracle.diagnostics).toEqual([]);
    expect(recovered.comments.map((comment) => comment.value)).toEqual([" hello"]);
    expect(
      (recovered.program.body[1] as any).comments?.map((comment: any) => comment.value),
    ).toEqual([" hello"]);
    expect(print(recovered).code).toBe(print(oracle).code);
  });

  test("does not opt in exported or modified interface declarations", () => {
    for (const source of [
      "export interface I { x:number\ninterface Next { y:number }",
      "export default interface I { x:number\ninterface Next { y:number }",
      "declare interface I { x:number\ninterface Next { y:number }",
    ]) {
      const file = parse(source, options);
      expect(file.program.body).toEqual([]);
      expect(messages(file)).toEqual([missingSeparatorNext]);
      expect(file.bindings).toEqual([]);
    }
  });

  test("requires a clean current-interface prefix, relative to diagnostics before it", () => {
    const generic = parse(
      "interface I<T { x:number\ninterface Next {}",
      options,
    );
    expect(generic.program.body).toEqual([]);
    expect(messages(generic)).toEqual([
      "Expected '>' to close the type parameter list, but found '{'",
      missingSeparatorNext,
    ]);

    const escapedExport = parse(
      "expor\\u0074 interface I { x:number\ninterface Next {}",
      options,
    );
    expect(escapedExport.program.body).toEqual([]);
    expect(messages(escapedExport)).toEqual([
      "Keywords cannot contain escape characters",
      missingSeparatorNext,
    ]);

    const earlierError = parse(
      "const x = ;\ninterface I { x:number\ninterface Next {}",
      options,
    );
    expect(topTypes(earlierError)).toEqual([
      "VariableDeclaration",
      "TSInterfaceDeclaration",
      "TSInterfaceDeclaration",
    ]);
    expect(messages(earlierError)).toEqual([
      "Expected an expression, but found ';'",
      missingBrace,
    ]);
    expect(bindings(earlierError)).toEqual([
      ["x", "module"],
      ["I", "module"],
      ["Next", "module"],
    ]);

    const earlierPending = parse(
      "({ a = 1 });\ninterface I { x:number\ninterface Next {}",
      options,
    );
    expect(topTypes(earlierPending)).toEqual([
      "ExpressionStatement",
      "TSInterfaceDeclaration",
      "TSInterfaceDeclaration",
    ]);
    expect(messages(earlierPending)).toEqual([missingBrace, coverInitMessage]);
    expect(bindings(earlierPending)).toEqual([
      ["I", "module"],
      ["Next", "module"],
    ]);

    const legalDestructure = parse(
      "interface I { m({ a = 1 }: { a?: number }): void\ninterface Next {}",
      options,
    );
    expect(topTypes(legalDestructure)).toEqual([
      "TSInterfaceDeclaration",
      "TSInterfaceDeclaration",
    ]);
    expect(messages(legalDestructure)).toEqual([missingBrace]);
    expect(bindings(legalDestructure)).toEqual([
      ["I", "module"],
      ["a", "block"],
      ["Next", "module"],
    ]);
  });

  test("does not admit an interface prefix with a deferred cover-initialized-name diagnostic", () => {
    for (const source of [
      "interface I { m(x = { a = 1 }): void\ninterface Next {}",
      "interface I { [{ a = 1 }]: string\ninterface Next {}",
    ]) {
      const file = parse(source, options);
      expect(file.program.body).toEqual([]);
      expect(messages(file)).toEqual([missingSeparatorNext, coverInitMessage]);
      expect(file.bindings).toEqual([]);
    }
  });

  test("a detached edit prints, reparses and analyzes as the repaired declaration", () => {
    const source =
      "interface I extends Base { x:number\ninterface Next extends ns.Base<T> { y:number }";
    const file = parse(source, options);
    expect(messages(file)).toEqual([missingBrace]);
    const printed = print(file).code;
    expect(printed.startsWith("interface I extends Base {")).toBe(true);
    expect(printed).toContain("}\ninterface Next extends ns.Base<T> {");
    expect(parse(printed, options).diagnostics).toEqual([]);

    const detached = structuredClone(file.program) as any;
    detached.body[0].id.name = "Renamed";
    detached.body[0].body.body[0].key.name = "z";
    detached.body[1].id.name = "Final";
    detached.body[1].body.body[0].key.name = "w";
    const edited = print(detached).code;
    const reparsed = parse(edited, options);
    expect(reparsed.diagnostics).toEqual([]);
    expect(reparsed.program.body.map((node) => (node as any).id.name)).toEqual([
      "Renamed",
      "Final",
    ]);
    expect(
      reparsed.program.body.map((node: any) => node.body.body[0].key.name),
    ).toEqual(["z", "w"]);
    expect(bindings(reparsed)).toEqual([
      ["Renamed", "module"],
      ["Final", "module"],
    ]);
    expect(reparsed.references.map((reference) => reference.name)).toEqual([
      "Base",
      "ns",
      "T",
    ]);
    reparsed.reanalyze();
    expect((reparsed.program.body[0] as any).body.body[0].key.name).toBe("z");
  });
});
