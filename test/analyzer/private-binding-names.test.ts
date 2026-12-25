import { describe, expect, test } from "bun:test";
import { parse, print } from "yuku";

describe("private binding name recovery (direct entries)", () => {
  test("direct variable, function declaration, and import names keep #", () => {
    const file = parse(
      `const #x = 1; const x = 2; var #v = 1; export const #e = 1; function #f(a: number) {}`,
      { path: "input.ts", analyze: true, semanticErrors: true },
    );
    expect(file.bindings.map((binding) => binding.name)).toEqual([
      "#x",
      "x",
      "#v",
      "#e",
      "#f",
      "a",
    ]);
    expect(file.references).toHaveLength(0);

    const loop = parse(`for (const #x of xs) {}`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(loop.bindings.map((binding) => binding.name)).toEqual(["#x"]);
    expect(loop.references.map((reference) => reference.name)).toEqual(["xs"]);
  });

  test("named and namespace import local aliases keep #", () => {
    const file = parse(
      `import { imported as #i } from "m";\nimport * as #ns from "m";`,
      { path: "input.ts", analyze: true, semanticErrors: true },
    );
    expect(file.bindings.map((binding) => binding.name)).toEqual(["#i", "#ns"]);
    expect(file.imports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual([
      ["named", "imported", "m"],
      ["namespace", null, "m"],
    ]);
  });

  test("reanalyze and detached print keep # binding names", () => {
    const source = `const #x = 1;\nfunction #f() {}`;
    const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual(["#x", "#f"]);

    const detached = structuredClone(file.program);
    const code = print(detached).code;
    expect(code).toBe(source);
    const again = parse(code, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(again.bindings.map((binding) => binding.name)).toEqual(["#x", "#f"]);
  });

  test("class private references stay distinct from a # binding", () => {
    const file = parse(`class C { #x = 1; m(){ this.#x; } } const #x = 2;`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.bindings.map((binding) => binding.name)).toEqual(["C", "#x"]);
    expect(file.references).toHaveLength(0);
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers are not allowed in variable declarations.",
    ]);
  });

  test("split and uncovered positions remain parent behavior", () => {
    const cases = [
      ["function f(#x: number) {}", "#x"],
      ["function f({p: #x}) {}", "#x"],
      ["const f = (#x) => x;", "#x"],
      ["const {p: #x} = obj;", "#x"],
      ["const [#x] = arr;", "#x"],
      ["class #C {}", "#C"],
      ["const f = function #g() {};", "#g"],
      ["let #x = 1;", "#x"],
      ["const {#x: local} = obj;", "#x"],
      ["import #x from \"m\";", "#x"],
      ["const #\\u0078 = 1;", "#x"],
      ["const #x\\u0079 = 1;", "#xy"],
    ] as const;
    for (const [source, name] of cases) {
      const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
      expect(file.bindings.some((binding) => binding.name === name)).toBe(false);
    }
  });

  test("#352 ordinary type-reference private source stays invalid", () => {
    const file = parse("type T = A.#x;", { path: "input.ts" });
    expect(file.diagnostics.length).toBeGreaterThan(0);
  });
});
