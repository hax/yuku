import { describe, expect, test } from "bun:test";
import { parse, print } from "yuku";
import { summary } from "./utils/summarize";

describe("imports", () => {
  test("default, named, aliased, and namespace", () => {
    expect(summary(`import d, { x, y as z } from "./m"; import * as ns from "./n";`))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            d#0  import
            x#1  import
            z#2  import
            ns#3  import
        imports
          default → #0 from "./m"
          x → #1 from "./m"
          y → #2 from "./m"
          * as #3 from "./n""
      `);
  });

  test("a side-effect import binds nothing", () => {
    expect(summary(`import "./polyfill";`)).toMatchInlineSnapshot(`
      "global
        module [strict]
      imports
        (side-effect) from "./polyfill""
    `);
  });

  test("an empty re-export loads its module as a side-effect import does", () => {
    expect(summary(`export {} from "./a"; export type {} from "./t";`)).toMatchInlineSnapshot(`
      "global
        module [strict]
      imports
        (side-effect) from "./a"
        (side-effect) from "./t" type"
    `);
  });

  test("a dynamic import or require of a static specifier", () => {
    const source = [
      "import(('./a')); import(`./b`); import(`./${c}`);",
      "require(('./d')); require(`./e`);",
    ].join("\n");
    expect(summary(source, { path: "input.js" })).toMatchInlineSnapshot(`
      "global
        module [strict]
          c → free
          require → free
          require → free
      imports
        (dynamic) from "./a"
        (dynamic) from "./b"
        (require) from "./d"
        (require) from "./e""
    `);
  });

  test("type-only import, and an inline type specifier", () => {
    expect(summary(`import type T from "./t"; import { value, type Named } from "./m";`))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            T#0  type-import
            value#1  import
            Named#2  type-import
        imports
          default → #0 from "./t" type
          value → #1 from "./m"
          Named → #2 from "./m" type"
      `);
  });

  test("a module's declare module block augments the module it names", () => {
    const augmentation = `declare module "./m" { interface I {} }`;
    expect(summary(`export {}; ${augmentation}`, { lang: "ts" })).toMatchInlineSnapshot(`
      "global
        module [strict]
          tsModule
            I#0  interface ambient exported
            block TSInterfaceDeclaration
      imports
        (augmentation) from "./m" type"
    `);
    expect(summary(`import.meta; ${augmentation}`, { lang: "ts" })).toMatchInlineSnapshot(`
      "global
        module [strict]
          tsModule
            I#0  interface ambient exported
            block TSInterfaceDeclaration
      imports
        (augmentation) from "./m" type"
    `);
    expect(summary(augmentation, { lang: "ts" })).toMatchInlineSnapshot(`
      "global
        module [strict]
          tsModule
            I#0  interface ambient exported
            block TSInterfaceDeclaration"
    `);
  });

  test("a defer phase import", () => {
    expect(summary(`import defer * as ns from "./m";`, { path: "input.js" }))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            ns#0  import
        imports
          * as #0 from "./m" phase:defer"
      `);
  });
});

describe("exports", () => {
  test("a local named export and a renamed local export", () => {
    expect(summary(`const a = 1; export { a, a as aliased };`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          a#0  const
          a → #0 any
          a → #0 any
      exports
        a → #0
        aliased → #0"
    `);
  });

  test("a direct export and a default export", () => {
    expect(summary(`export const direct = 1; export default function named() {}`))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            direct#0  const exported
            named#1  function exported default
            function "named"
              functionBody BlockStatement
        exports
          direct → #0
          default → #1"
      `);
  });

  test("an anonymous default has no local binding", () => {
    expect(summary(`export default 42;`)).toMatchInlineSnapshot(`
      "global
        module [strict]
      exports
        default → (anonymous)"
    `);
  });

  test("star, namespace re-export, and renamed re-export", () => {
    expect(summary(`export * from "./a"; export * as ns from "./b"; export { x as y } from "./c";`))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
        exports
          * from "./a"
          * as ns from "./b"
          x as y from "./c""
      `);
  });

  test("a type-only re-export", () => {
    expect(summary(`export type { T } from "./t";`)).toMatchInlineSnapshot(`
      "global
        module [strict]
      exports
        T from "./t" type"
    `);
  });

  test("TS export equals", () => {
    expect(summary(`export = foo;`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          foo → free any
      exports
        export="
    `);
  });

  test("export equals and import equals in a CommonJS .cts script", () => {
    expect(
      summary(`import lib = require("./lib"); const foo = lib; export = foo;`, {
        path: "input.cts",
      }),
    ).toMatchInlineSnapshot(`
        "global
          lib#0  import
          foo#1  const
          lib → #0
          foo → #1 any
        imports
          * as #0 from "./lib"
        exports
          export="
      `);
  });

  test("TS export as namespace", () => {
    expect(summary(`export as namespace MyLib;`, { path: "input.ts" })).toMatchInlineSnapshot(`
      "global
        MyLib#0  namespace ambient
        module [strict]
      exports
        export as namespace MyLib"
    `);
  });

  test("export import both imports and exports", () => {
    expect(
      summary(`namespace N {} export import A = N; export import B = require("./b");`, {
        path: "input.ts",
      }),
    ).toMatchInlineSnapshot(`
      "global
        module [strict]
          N#0  namespace
          A#1  import exported
          B#2  import exported
          N → #0 namespace
          tsModule
      imports
        * as #2 from "./b"
      exports
        A → #1
        B → #2"
    `);
  });

  test("a declaration file with no export statement exports every declaration", () => {
    expect(
      summary(
        `import { A } from "./a"; declare const x: A; interface I {} declare namespace N {}
        declare global { var g: 1 } export default function f(): void;`,
        { path: "input.d.ts" },
      ),
    ).toMatchInlineSnapshot(`
      "global
        g#4  var ambient
        module [strict]
          A#0  import ambient
          x#1  const ambient exported
          I#2  interface ambient exported
          N#3  namespace ambient exported
          f#5  function ambient exported default
          A → #0 type
          block TSInterfaceDeclaration
          tsModule
          tsModule
          function "f"
      imports
        A → #0 from "./a"
      exports
        x → #1 type
        I → #2 type
        N → #3 type
        default → #5"
    `);
  });

  test("an export statement or no module syntax ends a declaration file's export context", () => {
    expect(
      summary(`declare const x: 1; declare const y: 2; export { x };`, { path: "input.d.ts" }),
    ).toMatchInlineSnapshot(`
      "global
        module [strict]
          x#0  const ambient
          y#1  const ambient
          x → #0 any
      exports
        x → #0"
    `);
    expect(summary(`declare const x: 1; interface I {}`, { path: "input.d.ts" }))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            x#0  const ambient
            I#1  interface ambient
            block TSInterfaceDeclaration"
      `);
  });

  test("a dotted namespace exports its first name", () => {
    expect(summary(`export namespace A.B.C { export const v = 1 }`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          A#0  namespace value-module exported
          tsModule
            B#1  namespace value-module exported
            tsModule
              C#2  namespace value-module exported
              tsModule
                v#3  const exported
      exports
        A → #0"
    `);
  });

  test("a default interface exports its binding as a type", () => {
    expect(summary(`export default interface A {}`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          A#0  interface exported default
          block TSInterfaceDeclaration
      exports
        default → #0 type"
    `);
  });

  test("narrow numeric import attribute recovery keeps prior attrs and next declaration", () => {
    const valueMessage = "Import attribute values must be string literal expressions";
    const file = parse(`import x from "m" with { type: "json", bad: 1 };\nimport y from "n";`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([valueMessage]);
    expect(file.program.body.map((node) => node.type)).toEqual([
      "ImportDeclaration",
      "ImportDeclaration",
    ]);
    const first = file.program.body[0] as any;
    expect(first.attributes.map((attribute: any) => [attribute.key.name, attribute.value.value]))
      .toEqual([["type", "json"]]);
    expect(file.imports.map((entry) => entry.specifier)).toEqual(["m", "n"]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["x", "y"]);
    expect(print(file).code).toBe(
      'import x from "m" with { type: "json" };\nimport y from "n";',
    );

    for (const [source, kind, name, code] of [
      ['export {p as q} from "m" with { type: "json", bad: 1 };', "reExport", "q", 'export { p as q } from "m" with { type: "json" };'],
      ['export * from "m" with { type: "json", bad: 1 };', "star", null, 'export * from "m" with { type: "json" };'],
      ['export * as ns from "m" with { type: "json", bad: 1 };', "namespace", "ns", 'export * as ns from "m" with { type: "json" };'],
    ] as const) {
      const exportFile = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
      expect(exportFile.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([valueMessage]);
      expect(exportFile.exports.map((entry) => ({kind: entry.kind, name: entry.name, specifier: entry.specifier})))
        .toEqual([{kind, name, specifier: "m"}]);
      expect(print(exportFile).code).toBe(code);
    }
  });

  test("narrow numeric recovery stays parent for no-prior, nested, ambient and newline numeric", () => {
    const valueMessage = "Import attribute values must be string literal expressions";
    const noPrior = parse(`import x from "m" with { bad: 1 };\nimport y from "n";`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(noPrior.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      valueMessage,
      "Expected ';' after the statement, but found '1'",
    ]);
    expect(noPrior.program.body.map((node) => node.type)).toEqual(["ImportDeclaration"]);
    expect(noPrior.imports.map((entry) => entry.specifier)).toEqual(["n"]);

    const ambient = parse(`declare module "*.css" with { type: "css", bad: 1 } { const x: number; }\ndeclare module "*.json" with { type: "json" };`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(ambient.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      valueMessage,
      "Expected ';' after the statement, but found '1'",
    ]);
    expect(ambient.program.body.map((node) => node.type)).toEqual(["TSModuleDeclaration"]);
    expect((ambient.program.body[0] as any).id.value).toBe("*.json");

    const namespace = parse(`namespace N { export * from "m" with { type: "json", bad: 1 } }\nconst after = 1;`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(namespace.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      valueMessage,
      "Expected ';' after the statement, but found '1'",
      "Expected an expression, but found '}'",
    ]);
    expect(namespace.program.body.map((node) => node.type)).toEqual([
      "TSModuleDeclaration",
      "VariableDeclaration",
    ]);
    expect((namespace.program.body[0] as any).body.body).toHaveLength(0);

    const newline = parse(`import x from "m" with { type: "json", bad:\n1 };\nconst after = 1;`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(newline.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      valueMessage,
      "Expected an expression, but found '}'",
    ]);
    expect(newline.program.body.map((node) => node.type)).toEqual([
      "ImportDeclaration",
      "ExpressionStatement",
      "VariableDeclaration",
    ]);
    expect((newline.program.body[0] as any).attributes).toHaveLength(0);

    const duplicate = parse(`import x from "m" with { type: "json", type: "again", bad: 1 };`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(duplicate.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      valueMessage,
      "Duplicate import attribute 'type'",
    ]);
    expect((duplicate.program.body[0] as any).attributes.map((attribute: any) => attribute.key.name))
      .toEqual(["type", "type"]);
  });

  test("numeric import-attribute recovery with an imported local keeps heritage, enum, after and valid attributes", () => {
    const source = `import local from "m" with { type: "json", bad: 1 };
interface I extends local() {}
enum E { #p = 1 }
const after = 1;`;
    const controlSource = source.replace(", bad: 1", "");
    const options = { path: "input.ts", analyze: true, semanticErrors: true } as const;
    const valueMessage = "Import attribute values must be string literal expressions";
    const interfaceMessage =
      "An interface can only extend an identifier/qualified-name with optional type arguments.";
    const enumMessage = "An enum member cannot be named with a private identifier.";
    const stripSpans = (value: unknown): unknown => {
      if (Array.isArray(value)) return value.map(stripSpans);
      if (value === null || typeof value !== "object") return value;
      return Object.fromEntries(
        Object.entries(value)
          .filter(([key]) => key !== "start" && key !== "end")
          .map(([key, child]) => [key, stripSpans(child)]),
      );
    };

    const file = parse(source, options);
    const control = parse(controlSource, options);
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      valueMessage,
      interfaceMessage,
      enumMessage,
    ]);
    expect(control.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      interfaceMessage,
      enumMessage,
    ]);
    expect(source.slice(file.diagnostics[0]!.start, file.diagnostics[0]!.end)).toBe("1");
    expect(stripSpans(file.program)).toEqual(stripSpans(control.program));

    expect(file.program.body.map((node) => node.type)).toEqual([
      "ImportDeclaration",
      "TSInterfaceDeclaration",
      "TSEnumDeclaration",
      "VariableDeclaration",
    ]);
    const importDeclaration = file.program.body[0] as any;
    expect(importDeclaration.attributes.map((attribute: any) => [attribute.key.name, attribute.value.value]))
      .toEqual([["type", "json"]]);
    expect(importDeclaration.specifiers[0].local).toMatchObject({ type: "Identifier", name: "local" });
    expect((file.program.body[1] as any).extends[0].expression).toMatchObject({
      type: "CallExpression",
      callee: { type: "Identifier", name: "local" },
    });
    expect((file.program.body[2] as any).body.members[0].id).toMatchObject({
      type: "PrivateIdentifier",
      name: "p",
    });
    expect((file.program.body[3] as any).declarations[0].id.name).toBe("after");
    expect(file.imports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual(
      control.imports.map((entry) => [entry.kind, entry.name, entry.specifier]),
    );
    expect(file.exports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual(
      control.exports.map((entry) => [entry.kind, entry.name, entry.specifier]),
    );
    expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual(
      control.bindings.map((binding) => [binding.name, binding.scope.kind]),
    );
    expect(file.references.map((reference) => [reference.name, reference.binding?.name])).toEqual(
      control.references.map((reference) => [reference.name, reference.binding?.name]),
    );
    expect(file.references).toHaveLength(1);
    expect(file.references[0]!.binding).toBe(file.bindings.find((binding) => binding.name === "local")!);

    const printed = print(file).code;
    expect(printed).toBe(print(control).code);
    expect(printed).toContain('with { type: "json" }');
    expect(printed).not.toContain("bad");
    const detached = structuredClone(file.program);
    expect(print(detached).code).toBe(printed);
    const reparsed = parse(print(detached).code, options);
    // #96 permits the dropped bad item and its primary diagnostic to disappear
    // through detached print/reparse, but valid attrs and later diagnostics stay.
    expect(reparsed.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      interfaceMessage,
      enumMessage,
    ]);
    expect(reparsed.program.body[0]?.type).toBe("ImportDeclaration");
    expect((reparsed.program.body[0] as any).attributes.map((attribute: any) => [attribute.key.name, attribute.value.value]))
      .toEqual([["type", "json"]]);
    expect(reparsed.bindings.map((binding) => binding.name)).toEqual(["local", "I", "E", "after"]);

    (file.program as any).body = detached.body;
    file.reanalyze();
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      valueMessage,
      interfaceMessage,
      enumMessage,
    ]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["local", "I", "E", "after"]);
    expect(file.references.map((reference) => [reference.name, reference.binding?.name])).toEqual([
      ["local", "local"],
    ]);
    expect(file.imports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual(
      control.imports.map((entry) => [entry.kind, entry.name, entry.specifier]),
    );
    expect(print(file).code).toBe(printed);
  });
});
