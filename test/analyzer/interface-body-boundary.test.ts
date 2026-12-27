import { describe, expect, test } from "bun:test";
import { parse, print } from "yuku";

const options = {
  lang: "ts",
  analyze: true,
  semanticErrors: true,
  path: "input.ts",
  attachComments: true,
} as const;

const missingSeparator =
  "Expected ';', ',', or a line break between type members, but found 'Next'";

const stripSpans = (value: unknown): unknown => {
  if (Array.isArray(value)) return value.map(stripSpans);
  if (value === null || typeof value !== "object") return value;
  return Object.fromEntries(
    Object.entries(value)
      .filter(([key]) => key !== "start" && key !== "end")
      .map(([key, child]) => [key, stripSpans(child)]),
  );
};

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
      expect(file.program.body.map((node): string => node.type)).toEqual(item.top);
      expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual(
        item.bindings,
      );
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
        missingSeparator,
      ]);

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
      expect(separated.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual(
        item.bindings,
      );
      file.reanalyze();
      expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual(
        item.bindings,
      );
    }
  });

  test("uses the existing declaration-head restrictions, not text search", () => {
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
      expect(file.program.body.map((node) => node.type)).toEqual([
        "TSInterfaceDeclaration",
      ]);
      expect(file.diagnostics).toEqual([]);
      expect(
        (file.program.body[0] as any).body.body.map((member: any) => member.key.name),
      ).toEqual(members);
    }

    const nextDeclarations = [
      ["interface I { x:number\ntype T = number;", "TSTypeAliasDeclaration"],
      ["interface I { x:number\nnamespace N {}", "TSModuleDeclaration"],
      ["interface I { x:number\nenum E { A }", "TSEnumDeclaration"],
      ["interface I { x:number\ndeclare function f(): void;", "TSDeclareFunction"],
    ] as const;
    for (const [source, nextType] of nextDeclarations) {
      const file = parse(source, options);
      expect(file.program.body.map((node) => node.type)).toEqual([
        "TSInterfaceDeclaration",
        nextType,
      ]);
      expect(file.diagnostics[0]!.message).toContain(
        "Expected ';', ',', or a line break between type members, but found",
      );
      expect(file.diagnostics).toHaveLength(1);
    }
  });

  test("also recovers an exported interface owner without changing its export", () => {
    const file = parse(
      "export interface I { x:number\ninterface Next { y:number }",
      options,
    );
    expect(file.program.body.map((node) => node.type)).toEqual([
      "ExportNamedDeclaration",
      "TSInterfaceDeclaration",
    ]);
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      missingSeparator,
    ]);
    expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual([
      ["I", "module"],
      ["Next", "module"],
    ]);
    expect(print(file).code).toContain("export interface I {\n  x: number;\n}");
  });

  test("continues through consecutive repaired interfaces without consuming a real extra brace", () => {
    const consecutive = parse(
      "interface I { x:number\ninterface Next { y:number\ninterface Third { z:number }",
      options,
    );
    expect(consecutive.program.body.map((node) => node.type)).toEqual([
      "TSInterfaceDeclaration",
      "TSInterfaceDeclaration",
      "TSInterfaceDeclaration",
    ]);
    expect(
      consecutive.program.body.map((node) => (node as any).body.body.length),
    ).toEqual([1, 1, 1]);
    expect(consecutive.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      missingSeparator,
      "Expected ';', ',', or a line break between type members, but found 'Third'",
    ]);

    const extraBrace = parse(
      "interface I { x:number\ninterface Next { y:number }\n}",
      options,
    );
    expect(extraBrace.program.body.map((node) => node.type)).toEqual([
      "TSInterfaceDeclaration",
      "TSInterfaceDeclaration",
    ]);
    expect(extraBrace.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      missingSeparator,
      "Expected an expression, but found '}'",
    ]);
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
    expect(recovered.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      missingSeparator,
    ]);
    expect(oracle.diagnostics).toEqual([]);
    expect(recovered.comments.map((comment) => comment.value)).toEqual([" hello"]);
    expect((recovered.program.body[1] as any).comments?.map((comment: any) => comment.value)).toEqual(
      [" hello"],
    );
    expect(print(recovered).code).toBe(print(oracle).code);
  });

  test("does not extend recovery to type literals", () => {
    const file = parse("type T = { x:number\ninterface Next { y:number } }", options);
    expect(file.program.body).toEqual([]);
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Expected ';', ',', or a line break between type members, but found 'Next'",
      "Expected a type, but found 'Next'",
    ]);

    const legal = parse("type T = { x:number\ninterface: string; }", options);
    expect(legal.program.body.map((node) => node.type)).toEqual([
      "TSTypeAliasDeclaration",
    ]);
    expect(legal.diagnostics).toEqual([]);
  });

  test("a detached edit prints, reparses and analyzes as the repaired declaration", () => {
    const source =
      "interface I extends Base { x:number\ninterface Next extends ns.Base<T> { y:number }";
    const file = parse(source, options);
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      missingSeparator,
    ]);
    const printed = print(file).code;
    expect(printed.startsWith("interface I extends Base {")).toBe(true);
    expect(printed).toContain("}\ninterface Next extends ns.Base<T> {");
    expect(parse(printed, options).diagnostics).toEqual([]);

    const detached = structuredClone(file.program) as any;
    detached.body[0].id.name = "Renamed";
    detached.body[0].body.body[0].key.name = "z";
    const edited = print(detached).code;
    const reparsed = parse(edited, options);
    expect(reparsed.diagnostics).toEqual([]);
    expect(reparsed.program.body.map((node) => (node as any).id.name)).toEqual([
      "Renamed",
      "Next",
    ]);
    expect(reparsed.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual([
      ["Renamed", "module"],
      ["Next", "module"],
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
