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

  test("true const/var names after a comma keep #", () => {
    const file = parse(
      `const first = 0, #x = 1; var second = 0, #v = 1; export const third = 0, #e = 1; for (const fourth = 0, #f = 1; ; ) {}`,
      { path: "input.ts", analyze: true, semanticErrors: true },
    );
    const names = file.bindings.map((binding) => binding.name);
    for (const name of ["first", "#x", "second", "#v", "third", "#e", "fourth", "#f"]) {
      expect(names).toContain(name);
    }
    expect(names).toHaveLength(8);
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

  test("type-only and string-named import local aliases keep #", () => {
    const file = parse(
      `import {type p as #i} from "m";\nimport {type as as #ns} from "m";\nimport {"a-b" as #q} from "m";`,
      { path: "input.ts", analyze: true, semanticErrors: true },
    );
    expect(file.bindings.map((binding) => binding.name)).toEqual(["#i", "#ns", "#q"]);
    expect(file.imports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual([
      ["named", "p", "m"],
      ["named", "as", "m"],
      ["named", "a-b", "m"],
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

  test("ambient for-of const declarations stay parent; non-ambient and post-module scopes recover", () => {
    const ambient = parse(`for (const #x of xs) {}`, {
      path: "input.d.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(ambient.bindings).toHaveLength(0);
    expect(ambient.program.body).toHaveLength(0);
    expect(ambient.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Expected an identifier or a destructuring pattern, but found '#x'",
    ]);

    const nonAmbient = parse(`for (const #x of xs) {}`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(nonAmbient.bindings.map((binding) => binding.name)).toEqual(["#x"]);
    expect(nonAmbient.references.map((reference) => reference.name)).toEqual(["xs"]);
    expect(nonAmbient.program.body.map((node) => node.type)).toEqual(["ForOfStatement"]);

    const module = parse(`declare module "*.m" { for (const #x of xs) {} }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(module.bindings).toHaveLength(0);
    expect(module.program.body.map((node) => node.type)).toEqual(["TSModuleDeclaration"]);
    expect(module.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Expected an identifier or a destructuring pattern, but found '#x'",
      "Expected an expression, but found '}'",
    ]);

    const after = parse(
      `declare module "*.m" { for (const #x of xs) {} }\nfor (const #y of ys) {}`,
      { path: "input.ts", analyze: true, semanticErrors: true },
    );
    expect(after.bindings.map((binding) => binding.name)).toEqual(["#y"]);
    expect(after.references.map((reference) => reference.name)).toEqual(["ys"]);
    expect(after.program.body.map((node) => node.type)).toEqual([
      "TSModuleDeclaration",
      "ForOfStatement",
    ]);
  });

  test("function declaration names and import aliases follow their own ambient contract", () => {
    const dtsFunction = parse(`function #f(): void;`, {
      path: "input.d.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(dtsFunction.bindings.map((binding) => binding.name)).toEqual(["#f"]);
    expect(dtsFunction.program.body.map((node) => node.type)).toEqual(["TSDeclareFunction"]);

    const declareFunction = parse(`declare function #g(): void;`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(declareFunction.bindings.map((binding) => binding.name)).toEqual(["#g"]);
    expect(declareFunction.program.body.map((node) => node.type)).toEqual(["TSDeclareFunction"]);

    const dtsImports = parse(`import {p as #i} from "m";\nimport * as #ns from "m";`, {
      path: "input.d.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(dtsImports.bindings.map((binding) => binding.name)).toEqual(["#i", "#ns"]);
    expect(dtsImports.imports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual([
      ["named", "p", "m"],
      ["namespace", null, "m"],
    ]);

    const module = parse(
      `declare module "*.m" { function #f(): void; import {p as #i} from "m"; import * as #ns from "m"; }`,
      { path: "input.ts", analyze: true, semanticErrors: true },
    );
    expect(module.bindings.map((binding) => binding.name)).toEqual(["#f", "#i", "#ns"]);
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
      ["let first = 0, #x = 1;", "#x"],
      ["for (let a = 0, #x = 1; ; ) {}", "#x"],
      ["export let #x = 1;", "#x"],
      ["declare const #x = 1;", "#x"],
      ["declare var #v = 1;", "#v"],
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

  test("mixed direct names keep #local imports, distinct #x/x, and parent-equal references around a heritage call", () => {
    const source = `import {p as #local} from "m";
const #x = 1;
const x = 2;
interface I extends factory(x) {}
enum E { #x = 1 }
class C { #x = 1; }
const keep = x;`;
    const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(file.diagnostics.map((diagnostic) => [diagnostic.message, diagnostic.start, diagnostic.end])).toEqual([
      ["Private identifiers are not allowed outside class bodies.", 13, 19],
      ["Private identifiers are not allowed in variable declarations.", 37, 39],
      ["An interface can only extend an identifier/qualified-name with optional type arguments.", 78, 88],
      ["An enum member cannot be named with a private identifier.", 101, 103],
    ]);
    expect(file.program.body.map((node) => node.type)).toEqual([
      "ImportDeclaration",
      "VariableDeclaration",
      "VariableDeclaration",
      "TSInterfaceDeclaration",
      "TSEnumDeclaration",
      "ClassDeclaration",
      "VariableDeclaration",
    ]);
    expect(file.imports.map((entry) => [entry.kind, entry.name, entry.specifier, entry.local?.name])).toEqual([
      ["named", "p", "m", "#local"],
    ]);
    const localBinding = file.bindings.find((binding) => binding.name === "#local");
    expect(localBinding).toBeDefined();
    expect(file.imports[0]!.local).toBe(localBinding!);
    expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual([
      ["#local", "module"],
      ["#x", "module"],
      ["x", "module"],
      ["I", "module"],
      ["E", "module"],
      ["C", "module"],
      ["keep", "module"],
    ]);
    const privateBinding = file.bindings.find((binding) => binding.name === "#x");
    const ordinaryBinding = file.bindings.find((binding) => binding.name === "x");
    expect(privateBinding).toBeDefined();
    expect(ordinaryBinding).toBeDefined();
    expect(privateBinding).not.toBe(ordinaryBinding);
    expect(file.references.map((reference) => [reference.name, reference.node.start, reference.node.end, reference.binding?.name ?? null])).toEqual([
      ["factory", 78, 85, null],
      ["x", 86, 87, null],
      ["x", 143, 144, "x"],
    ]);
    expect(file.references[1]!.binding).toBeNull();
    expect(file.references[2]!.binding).toBe(ordinaryBinding!);
    expect((file.program.body[4] as any).body.members[0].id).toMatchObject({
      type: "PrivateIdentifier",
      name: "x",
    });
    expect((file.program.body[5] as any).body.body[0].key).toMatchObject({
      type: "PrivateIdentifier",
      name: "x",
    });
    expect(print(file).code).toContain("import { p as #local } from \"m\";");
    expect(print(file).code).toContain("const keep = x;");

    const beforeReanalyze = file.references.map((reference) => [reference.name, reference.node.start, reference.binding?.name ?? null]);
    file.reanalyze();
    expect(file.references.map((reference) => [reference.name, reference.node.start, reference.binding?.name ?? null])).toEqual(
      beforeReanalyze,
    );
  });
});
