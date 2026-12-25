import { describe, expect, test } from "bun:test";
import { parse, print } from "yuku";

const message = "Private identifiers cannot be used in destructuring patterns.";

describe("private destructuring key recovery", () => {
  test("a variable binding object keeps the private key and ordinary local binding", () => {
    const source = `const {#x: local} = obj;`;
    const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([message]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["local"]);
    expect(file.references.map((reference) => reference.name)).toEqual(["obj"]);
    const declaration = file.program.body[0] as any;
    const property = declaration.declarations[0].id.properties[0];
    expect(property.key.type).toBe("PrivateIdentifier");
    expect(property.key.name).toBe("x");
    expect(property.value.type).toBe("Identifier");
    expect(property.value.name).toBe("local");
    expect(print(file).code).toBe("const { #x: local } = obj;");

    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual(["local"]);
    const detached = structuredClone(file.program);
    expect(print(detached).code).toBe("const { #x: local } = obj;");
    const again = parse(print(detached).code, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(again.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([message]);
    expect(again.bindings.map((binding) => binding.name)).toEqual(["local"]);
    expect(again.references.map((reference) => reference.name)).toEqual(["obj"]);
  });

  test("class private fields stay separate from destructured private keys", () => {
    const file = parse(`class C { #x = 1; m(obj) { const {#x: local} = obj; return local; } }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([message]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["C", "obj", "local"]);
    expect(file.bindings.some((binding) => binding.name === "#x")).toBe(false);
  });

  test("eval and arguments spellings stay on the parent path in every mode", () => {
    const cases: { source: string; sourceType: "module" | "script" }[] = [
      { source: `const {#x: eval} = obj;`, sourceType: "module" },
      { source: `const {#x: arguments} = obj;`, sourceType: "module" },
      { source: `const {#x: eval} = obj;`, sourceType: "script" },
      { source: `const {#x: arguments} = obj;`, sourceType: "script" },
      { source: `"use strict"; const {#x: eval} = obj;`, sourceType: "script" },
      { source: `"use strict"; const {#x: arguments} = obj;`, sourceType: "script" },
      { source: `class C { #x = 1; m(){ const {#x: eval} = obj; } }`, sourceType: "script" },
      { source: `class C { #x = 1; m(){ const {#x: arguments} = obj; } }`, sourceType: "script" },
      { source: `const {#x: \u0065val} = obj;`, sourceType: "script" },
      { source: `const {#x: argument\u0073} = obj;`, sourceType: "script" },
      { source: `const {#x: async} = obj;`, sourceType: "script" },
      { source: `const {#x: await} = obj;`, sourceType: "script" },
      { source: `const {#x: yield} = obj;`, sourceType: "script" },
      { source: `const {#x: type} = obj;`, sourceType: "script" },
      { source: `const {#x: "local"} = obj;`, sourceType: "script" },
      { source: `const {#x: if} = obj;`, sourceType: "script" },
    ];
    for (const { source, sourceType } of cases) {
      const file = parse(source, {
        path: "input.ts",
        sourceType,
        analyze: true,
        semanticErrors: true,
      });
      expect(file.diagnostics.some((diagnostic) => diagnostic.message === message)).toBe(false);
      expect(
        file.diagnostics.some(
          (diagnostic) => diagnostic.message === "Expected a property name, but found '#x'",
        ),
      ).toBe(true);
      expect(
        file.bindings.some((binding) =>
          ["local", "eval", "arguments"].includes(binding.name),
        ),
      ).toBe(false);
    }

    const ordinaryModule = parse(`const {x: eval} = obj;`, {
      path: "input.ts",
      sourceType: "module",
      analyze: true,
      semanticErrors: true,
    });
    expect(ordinaryModule.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "'eval' cannot be used as a binding identifier in strict mode",
    ]);
    expect(ordinaryModule.bindings.map((binding) => binding.name)).toEqual(["eval"]);
    const ordinaryScript = parse(`const {x: eval} = obj;`, {
      path: "input.ts",
      sourceType: "script",
      analyze: true,
      semanticErrors: true,
    });
    expect(ordinaryScript.diagnostics).toHaveLength(0);
    expect(ordinaryScript.bindings.map((binding) => binding.name)).toEqual(["eval"]);
  });

  test("only direct identifier values at member boundaries are recovered", () => {
    const cases = [
      `const o = {#x: 1};`,
      `interface I { #x: number; }`,
      `const arrow = ({#x: local}) => local;`,
      `function f({#x: local}) { return local; }`,
      `function f(){ return {#x: 1}; }`,
      `type F = ({#x: local}) => void;`,
      `({#x: local} = obj);`,
      `const {#x} = obj;`,
      `const {p: #value} = obj;`,
      `const {#\\u0078: local} = obj;`,
      `const {#x: l\\u006fcal} = obj;`,
      `const {[#x]: local} = obj;`,
      `const {a: {#x: local}} = obj;`,
      `const {#x: local = 1} = obj;`,
      `const {#x: local.foo} = obj;`,
      `const {#x: local += b} = obj;`,
      `const {#x: if} = obj;`,
    ];
    for (const source of cases) {
      const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
      expect(file.diagnostics.some((diagnostic) => diagnostic.message === message)).toBe(false);
    }

    const comma = parse(`const {#x: local, y: z} = obj;`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(comma.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([message]);
    expect(comma.bindings.map((binding) => binding.name)).toEqual(["local", "z"]);
    const brace = parse(`const {#x: local} = obj;`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(brace.bindings.map((binding) => binding.name)).toEqual(["local"]);
    const compact = parse(`const {#x:local} = obj;`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(compact.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([message]);
    expect(print(compact).code).toBe("const { #x: local } = obj;");
  });
});
