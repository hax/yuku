import { describe, expect, test } from "bun:test";
import { parse, print } from "yuku";

describe("private parameter binding recovery", () => {
  test("direct formal parameter keeps # as an ordinary binding and its type/body", () => {
    const source = `function f(#x: number, x: number){return x;}`;
    const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers cannot be used as parameters.",
    ]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["f", "#x", "x"]);
    expect(file.references.map((reference) => reference.name)).toEqual(["x"]);
    const expected = "function f(#x: number, x: number) {\n  return x;\n}";
    expect(print(file).code).toBe(expected);

    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual(["f", "#x", "x"]);
    const detached = structuredClone(file.program);
    expect(print(detached).code).toBe(expected);
    const again = parse(print(detached).code, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(again.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers cannot be used as parameters.",
    ]);
    expect(again.bindings.map((binding) => binding.name)).toEqual(["f", "#x", "x"]);
  });

  test("methods, declarations, TSX and JS keep the same parameter boundary", () => {
    const method = parse(`class C { m(#p: number) { return 1; } }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(method.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers cannot be used as parameters.",
    ]);
    expect(method.bindings.map((binding) => binding.name)).toEqual(["C", "#p"]);

    const declared = parse(`declare function d(#r: number): void;`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(declared.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers cannot be used as parameters.",
    ]);
    expect(declared.program.body.map((node) => node.type)).toEqual(["TSDeclareFunction"]);
    expect(declared.bindings.map((binding) => binding.name)).toEqual(["d", "#r"]);

    const tsx = parse(`function f(#x: number) { return <X/>; }`, {
      path: "input.tsx",
      analyze: true,
      semanticErrors: true,
    });
    expect(tsx.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers cannot be used as parameters.",
    ]);
    expect(tsx.program.body.map((node) => node.type)).toEqual(["FunctionDeclaration"]);

    const js = parse(`function f(#x) { return 1; }\nconst after = 1;`, {
      path: "input.js",
      analyze: true,
      semanticErrors: true,
    });
    expect(js.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers cannot be used as parameters.",
    ]);
    expect(js.program.body.map((node) => node.type)).toEqual([
      "FunctionDeclaration",
      "VariableDeclaration",
    ]);
    expect(js.bindings.map((binding) => binding.name)).toEqual(["f", "#x", "after"]);

    const jsControl = parse(`function f(x) { return x; }\nconst after = 1;`, {
      path: "input.js",
      analyze: true,
      semanticErrors: true,
    });
    expect(jsControl.diagnostics).toHaveLength(0);
    expect(jsControl.bindings.map((binding) => binding.name)).toEqual(["f", "x", "after"]);
  });

  test("arrow, signature, rest, parameter property, escaped and destructuring stay parent", () => {
    const cases: [string, string][] = [
      ["const f = (#a: number) => a;", "#a"],
      ["type F = (#b: number) => void;", "#b"],
      ["function f(...#c: number[]) {}", "#c"],
      ["class C { constructor(private #d: number) {} }", "#d"],
      ["function f(#\\u0078: number) {}", "#\\u0078"],
      ["function f({p:#e}) {}", "#e"],
    ];
    for (const [source, name] of cases) {
      const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
      expect(file.bindings.some((binding) => binding.name === name)).toBe(false);
      expect(file.diagnostics.length).toBeGreaterThan(0);
    }
  });

  test("class private members and #352 type queries remain distinct", () => {
    const file = parse(`class C { #x = 1; m(#x: number) { return typeof this.#x; } }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers cannot be used as parameters.",
    ]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["C", "#x"]);

    const validQuery = parse(`class C { #x = 1; m() { return typeof this.#x; } }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(validQuery.diagnostics).toHaveLength(0);
    expect(print(validQuery).code).toBe(
      "class C {\n  #x = 1;\n  m() {\n    return typeof this.#x;\n  }\n}",
    );

    const query = parse(`type T = A.#x;`, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(query.diagnostics.length).toBeGreaterThan(0);
  });
});
