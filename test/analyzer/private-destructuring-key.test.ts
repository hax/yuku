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

  test("class private fields stay separate and strict eval/arguments keep existing gate", () => {
    const file = parse(`class C { #x = 1; m(obj) { const {#x: local} = obj; return local; } }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([message]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["C", "obj", "local"]);
    expect(file.bindings.some((binding) => binding.name === "#x")).toBe(false);

    const strict = parse(`const {#x: eval} = obj;`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(strict.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      message,
      "'eval' cannot be used as a binding identifier in strict mode",
    ]);
    const script = parse(`const {#x: eval} = obj;`, {
      path: "input.ts",
      sourceType: "script",
      analyze: true,
      semanticErrors: true,
    });
    expect(script.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([message]);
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
  });
});
