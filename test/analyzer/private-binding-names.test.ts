import { describe, expect, test } from "bun:test";
import { parse, print } from "yuku";

describe("private binding name recovery", () => {
  test("binding positions keep # as an ordinary binding identity", () => {
    const file = parse(
      `const #x = 1; const x = 2; function f(#p: number, p: number) { return p; } const {key: #a} = obj; const [#b] = arr; function #f() {}`,
      { path: "input.ts", analyze: true, semanticErrors: true },
    );
    expect(file.bindings.map((binding) => binding.name)).toEqual([
      "#x",
      "x",
      "f",
      "#p",
      "p",
      "#a",
      "#b",
      "#f",
    ]);
    expect(file.references.map((reference) => reference.name)).toEqual(["p", "obj", "arr"]);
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
    const source = `const #x = 1;\nfunction f(#p: number) {}`;
    const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual(["#x", "f", "#p"]);

    const detached = structuredClone(file.program);
    const code = print(detached).code;
    expect(code).toBe(source);
    const again = parse(code, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(again.bindings.map((binding) => binding.name)).toEqual(["#x", "f", "#p"]);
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

  test("uncovered positions keep parent behavior", () => {
    const cases = [
      ["class #C {}", "#C"],
      ["const f = (#x) => x;", "#x"],
      ["const f = function #g() {};", "#g"],
      ["let #x = 1;", "#x"],
      ["const {#x: local} = obj;", "#x"],
      ["interface I { m(#x: number): void; }", "#x"],
      ["type F = (#x: number) => void;", "#x"],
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
