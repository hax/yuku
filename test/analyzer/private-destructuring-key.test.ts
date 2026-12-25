import { describe, expect, test } from "bun:test";
import { parse, print } from "yuku";

const message = "Private identifiers cannot be used in destructuring patterns.";

describe("private destructuring key recovery", () => {
  test("a variable binding object keeps the private key and local binding", () => {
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
    expect(file.references.map((reference) => reference.name)).toEqual(["obj"]);
    const detached = structuredClone(file.program);
    expect(print(detached).code).toBe("const { #x: local } = obj;");
    const again = parse(print(detached).code, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(again.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([message]);
    expect(again.bindings.map((binding) => binding.name)).toEqual(["local"]);
    expect(again.references.map((reference) => reference.name)).toEqual(["obj"]);
  });

  test("class private fields stay in their own role and do not add another diagnostic", () => {
    const file = parse(`class C { #x = 1; m(obj) { const {#x: local} = obj; return local; } }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([message]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["C", "obj", "local"]);
    expect(file.bindings.some((binding) => binding.name === "#x")).toBe(false);
    expect(file.references.map((reference) => reference.name)).toEqual(["obj", "local"]);
    expect(print(file).code).toBe(
      "class C {\n  #x = 1;\n  m(obj) {\n    const { #x: local } = obj;\n    return local;\n  }\n}",
    );
  });

  test("object literal, pattern owners and escaped/private-value forms stay parent", () => {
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
      `const {#x: #y} = obj;`,
      `const {a: {#x: local}} = obj;`,
      `const {#x, ...rest} = obj;`,
    ];
    for (const source of cases) {
      const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
      expect(file.diagnostics.some((diagnostic) => diagnostic.message === message)).toBe(false);
    }

    const computed = parse(`const {[#x]: local} = obj;`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(computed.diagnostics.some((diagnostic) => diagnostic.message === message)).toBe(false);
    expect(computed.bindings.map((binding) => binding.name)).toEqual(["local"]);
    expect(computed.references.map((reference) => reference.name)).toEqual(["obj"]);

    const valid = parse(`const {x: local} = obj;`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(valid.diagnostics).toHaveLength(0);
    expect(valid.bindings.map((binding) => binding.name)).toEqual(["local"]);
    expect(print(valid).code).toBe("const { x: local } = obj;");
  });
});
