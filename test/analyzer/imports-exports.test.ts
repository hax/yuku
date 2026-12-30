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
});

describe("private module external names", () => {
  test("imported #p binds only its ordinary local alias", () => {
    const file = parse(`import {#p as local} from "m";`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.diagnostics).toHaveLength(0);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["local"]);
    expect(file.references).toHaveLength(0);
    expect(file.imports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual([
      ["named", "#p", "m"],
    ]);
    const specifier = (file.program.body[0] as any).specifiers[0];
    expect(specifier.imported).toMatchObject({ type: "Identifier", name: "#p" });
    expect(specifier.local).toMatchObject({ type: "Identifier", name: "local" });
  });

  test("contextual import aliases remain legal for private external names", () => {
    for (const alias of ["type", "async", "of", "from"]) {
      const file = parse(`import {#p as ${alias}} from "m";`, {
        path: "input.ts",
        analyze: true,
        semanticErrors: true,
      });
      expect(file.diagnostics).toHaveLength(0);
      expect(file.bindings.map((binding) => binding.name)).toEqual([alias]);
      expect(file.imports.map((entry) => entry.name)).toEqual(["#p"]);
    }
  });

  test("reserved import aliases stay parent failures", () => {
    for (const alias of ["if", "await", "let", "static", "yield", "interface", "eval", "arguments"]) {
      const file = parse(`import {#p as ${alias}} from "m";`, {
        path: "input.ts",
        analyze: true,
        semanticErrors: true,
      });
      expect(file.program.body).toHaveLength(0);
      expect(file.bindings).toHaveLength(0);
      expect(file.imports).toHaveLength(0);
    }
  });

  test("ambient TS alias legality follows parent", () => {
    for (const alias of ["from", "eval", "arguments", "let", "static", "yield", "interface"]) {
      const file = parse(`import {#p as ${alias}} from "m";`, {
        path: "input.d.ts",
        analyze: true,
        semanticErrors: true,
      });
      expect(file.diagnostics).toHaveLength(0);
      expect(file.bindings.map((binding) => binding.name)).toEqual([alias]);
      expect(file.imports.map((entry) => entry.name)).toEqual(["#p"]);
    }
    for (const alias of ["await", "if"]) {
      const file = parse(`import {#p as ${alias}} from "m";`, {
        path: "input.d.ts",
        analyze: true,
        semanticErrors: true,
      });
      expect(file.program.body).toHaveLength(0);
      expect(file.bindings).toHaveLength(0);
      expect(file.imports).toHaveLength(0);
    }
  });

  test("escaped local aliases stay parent failures", () => {
    for (const path of ["input.ts", "input.d.ts"]) {
      for (const source of [
        `import {#p as fr\\u006fm} from "m";`,
        `import {#p as \\u0065val} from "m";`,
        `import {#p as l\\u0065t} from "m";`,
      ]) {
        const file = parse(source, { path, analyze: true, semanticErrors: true });
        expect(file.program.body).toHaveLength(0);
        expect(file.bindings).toHaveLength(0);
        expect(file.imports).toHaveLength(0);
      }
    }
  });

  test("explicit script and commonjs keep parent failure", () => {
    for (const sourceType of ["script", "commonjs"] as const) {
      for (const source of [
        `import {#p as local} from "m";`,
        `export {local as #p};`,
        `export {local as #p} from "m";`,
      ]) {
        const file = parse(source, {
          path: "input.ts",
          sourceType,
          analyze: true,
          semanticErrors: true,
        });
        expect(file.program.body).toHaveLength(0);
        expect(file.bindings).toHaveLength(0);
        expect(file.imports).toHaveLength(0);
        expect(file.exports).toHaveLength(0);
      }
    }
  });

  test("only TS-family value imports recover; JS and JSX keep parent failure", () => {
    for (const path of ["input.ts", "input.tsx", "input.d.ts"]) {
      const file = parse(`import {#p as local} from "m";`, {
        path,
        analyze: true,
        semanticErrors: true,
      });
      expect(file.diagnostics).toHaveLength(0);
      expect(file.bindings.map((binding) => binding.name)).toEqual(["local"]);
    }
    for (const path of ["input.js", "input.jsx"]) {
      const file = parse(`import {#p as local} from "m";`, {
        path,
        analyze: true,
        semanticErrors: true,
      });
      expect(file.program.body).toHaveLength(0);
      expect(file.bindings).toHaveLength(0);
      expect(file.imports).toHaveLength(0);
    }
    for (const path of ["input.js", "input.jsx"]) {
      const quoted = parse(`import {"#p" as local} from "m";`, {
        path,
        analyze: true,
        semanticErrors: true,
      });
      expect(quoted.diagnostics).toHaveLength(0);
      expect(quoted.bindings.map((binding) => binding.name)).toEqual(["local"]);
      expect(quoted.imports.map((entry) => entry.name)).toEqual(["#p"]);
    }
    for (const path of ["input.js", "input.jsx"]) {
      const privateExport = parse(`export {local as #p};`, {
        path,
        analyze: true,
        semanticErrors: true,
      });
      expect(privateExport.program.body).toHaveLength(0);
      const quotedExport = parse(`const local = 1; export {local as "#p"};`, {
        path,
        analyze: true,
        semanticErrors: true,
      });
      expect(quotedExport.diagnostics).toHaveLength(0);
      expect(quotedExport.exports.map((entry) => entry.name)).toEqual(["#p"]);
    }
  });

  test("exported #p is a module record name, not a local binding", () => {
    const file = parse(`const local = 1; export {local as #p};`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.diagnostics).toHaveLength(0);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["local"]);
    expect(file.references.map((reference) => reference.name)).toEqual(["local"]);
    expect(file.exports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual([
      ["named", "#p", null],
    ]);
    const specifier = (file.program.body[1] as any).specifiers[0];
    expect(specifier.local).toMatchObject({ type: "Identifier", name: "local" });
    expect(specifier.exported).toMatchObject({ type: "Identifier", name: "#p" });
  });

  test("re-exported #p has no local binding or reference", () => {
    const file = parse(`export {local as #p} from "m";`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.diagnostics).toHaveLength(0);
    expect(file.bindings).toHaveLength(0);
    expect(file.references).toHaveLength(0);
    expect(file.exports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual([
      ["reExport", "#p", "m"],
    ]);
  });

  test("string literal module names remain distinct from private identifier names", () => {
    const file = parse(`import {"#p" as local} from "m"; export {local as "#p"};`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.diagnostics).toHaveLength(0);
    expect(file.imports.map((entry) => entry.name)).toEqual(["#p"]);
    expect(file.exports.map((entry) => entry.name)).toEqual(["#p"]);
    const importSpecifier = (file.program.body[0] as any).specifiers[0];
    const exportSpecifier = (file.program.body[1] as any).specifiers[0];
    expect(importSpecifier.imported.type).toBe("Literal");
    expect(exportSpecifier.exported.type).toBe("Literal");
  });

  test("detached external-name edits reanalyze without a ghost binding", () => {
    const file = parse(`import {p as local} from "m"; export {local as q};`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.bindings.map((binding) => binding.name)).toEqual(["local"]);
    const detached = structuredClone(file.program);
    const importSpecifier = (detached.body[0] as any).specifiers[0];
    const exportSpecifier = (detached.body[1] as any).specifiers[0];
    importSpecifier.imported.name = "#p";
    exportSpecifier.exported.name = "#p";
    file.program.body[0] = detached.body[0]!;
    file.program.body[1] = detached.body[1]!;
    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual(["local"]);
    expect(file.references.map((reference) => reference.name)).toEqual(["local"]);
    expect(file.imports.map((entry) => entry.name)).toEqual(["#p"]);
    expect(file.exports.map((entry) => entry.name)).toEqual(["#p"]);
  });

  test("unadjudicated private module-name shapes remain parent failures", () => {
    const cases = [
      `import {#p} from "m";`,
      `export {#p};`,
      `export {#p as local};`,
      `import {#p as #local} from "m";`,
      `export {#local as #p};`,
      `import {p as #local} from "m";`,
      `export {#p as local} from "m";`,
      `export * as #p from "m";`,
      `export type {local as #p} from "m";`,
      `export {type T as #p} from "m";`,
      `export {type T as #p};`,
      `import type {#p as local} from "m";`,
      `import {type #p as local} from "m";`,
      `export {type as #p};`,
      `import {#\\u0070 as local} from "m";`,
      `export {local as #\\u0070};`,
    ];
    for (const source of cases) {
      const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
      expect(file.program.body).toHaveLength(0);
      expect(file.bindings).toHaveLength(0);
      expect(file.imports).toHaveLength(0);
      expect(file.exports).toHaveLength(0);
    }
  });
  test("same-name module externals, class-private, enum-private, quoted control and a heritage local reference stay distinct", () => {
    const source = `import {#p as local} from "m";
import {"#p" as quoted} from "n";
export {local as #p};
class C { #p = 1; m() { return this.#p; } }
enum E { #p = 1, q = 2 }
interface I extends local() { x: number }`;
    const options = { path: "input.ts", lang: "ts", analyze: true, semanticErrors: true } as const;
    const file = parse(source, options);
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "An enum member cannot be named with a private identifier.",
      "An interface can only extend an identifier/qualified-name with optional type arguments.",
    ]);
    expect(file.diagnostics.map((diagnostic) => source.slice(diagnostic.start, diagnostic.end))).toEqual([
      "#p",
      "local()",
    ]);
    expect(file.program.body.map((node) => node.type)).toEqual([
      "ImportDeclaration",
      "ImportDeclaration",
      "ExportNamedDeclaration",
      "ClassDeclaration",
      "TSEnumDeclaration",
      "TSInterfaceDeclaration",
    ]);
    const firstImport = file.program.body[0] as any;
    const secondImport = file.program.body[1] as any;
    const exported = file.program.body[2] as any;
    expect(firstImport.specifiers[0].imported).toMatchObject({ type: "Identifier", name: "#p" });
    expect(firstImport.specifiers[0].local).toMatchObject({ type: "Identifier", name: "local" });
    expect(secondImport.specifiers[0].imported).toMatchObject({ type: "Literal", value: "#p" });
    expect(secondImport.specifiers[0].local).toMatchObject({ type: "Identifier", name: "quoted" });
    expect(exported.specifiers[0].local).toMatchObject({ type: "Identifier", name: "local" });
    expect(exported.specifiers[0].exported).toMatchObject({ type: "Identifier", name: "#p" });
    expect(file.imports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual([
      ["named", "#p", "m"],
      ["named", "#p", "n"],
    ]);
    expect(file.exports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual([
      ["named", "#p", null],
    ]);
    expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual([
      ["local", "module"],
      ["quoted", "module"],
      ["C", "module"],
      ["E", "module"],
      ["q", "block"],
      ["I", "module"],
    ]);
    expect(file.bindings.some((binding) => binding.name === "#p" || binding.name === "p")).toBe(false);
    expect(file.references.map((reference) => reference.name)).toEqual(["local", "local"]);
    const local = file.bindings.find((binding) => binding.name === "local")!;
    expect(file.references.every((reference) => reference.binding === local)).toBe(true);
    expect(file.references.some((reference) => reference.name === "#p" || reference.name === "p")).toBe(false);
    const classDeclaration = file.program.body[3] as any;
    expect(classDeclaration.body.body[0].key).toMatchObject({ type: "PrivateIdentifier", name: "p" });
    const enumDeclaration = file.program.body[4] as any;
    expect(
      enumDeclaration.body.members.map((member: any) => [member.id.type, member.id.name]),
    ).toEqual([
      ["PrivateIdentifier", "p"],
      ["Identifier", "q"],
    ]);
    const heritage = (file.program.body[5] as any).extends[0];
    expect(heritage.expression).toMatchObject({
      type: "CallExpression",
      callee: { type: "Identifier", name: "local" },
    });
    expect(file.references.find((reference) => reference.node.start === heritage.expression.start)!.binding).toBe(
      local,
    );

    const printed =
      "import { #p as local } from \"m\";\n" +
      "import { \"#p\" as quoted } from \"n\";\n" +
      "export { local as #p };\n" +
      "class C {\n" +
      "  #p = 1;\n" +
      "  m() {\n" +
      "    return this.#p;\n" +
      "  }\n" +
      "}\n" +
      "enum E {\n" +
      "  #p = 1,\n" +
      "  q = 2\n" +
      "}\n" +
      "interface I extends local() {\n" +
      "  x: number;\n" +
      "}";
    expect(print(file).code).toBe(printed);
    expect(print(structuredClone(file.program)).code).toBe(printed);
    const reparsed = parse(printed, options);
    expect(reparsed.diagnostics.map((diagnostic) => diagnostic.message)).toEqual(
      file.diagnostics.map((diagnostic) => diagnostic.message),
    );
    expect(reparsed.bindings.map((binding) => binding.name)).toEqual(file.bindings.map((binding) => binding.name));
    expect(reparsed.imports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual(
      file.imports.map((entry) => [entry.kind, entry.name, entry.specifier]),
    );
    expect(reparsed.exports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual(
      file.exports.map((entry) => [entry.kind, entry.name, entry.specifier]),
    );

    const detached = structuredClone(file.program);
    (file.program as any).body = detached.body;
    file.reanalyze();
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "An enum member cannot be named with a private identifier.",
      "An interface can only extend an identifier/qualified-name with optional type arguments.",
    ]);
    expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual([
      ["local", "module"],
      ["quoted", "module"],
      ["C", "module"],
      ["E", "module"],
      ["q", "block"],
      ["I", "module"],
    ]);
    expect(file.references.map((reference) => reference.name)).toEqual(["local", "local"]);
    const reanalyzedLocal = file.bindings.find((binding) => binding.name === "local")!;
    expect(file.references.every((reference) => reference.binding === reanalyzedLocal)).toBe(true);
    expect(file.imports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual([
      ["named", "#p", "m"],
      ["named", "#p", "n"],
    ]);
    expect(file.exports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual([
      ["named", "#p", null],
    ]);
    expect(print(file).code).toBe(printed);

    const quotedExport = parse(`const local = 1; export {local as "#p"};`, options);
    expect(quotedExport.diagnostics).toEqual([]);
    expect(quotedExport.bindings.map((binding) => binding.name)).toEqual(["local"]);
    expect(quotedExport.references.map((reference) => reference.name)).toEqual(["local"]);
    expect(quotedExport.exports.map((entry) => [entry.kind, entry.name, entry.specifier])).toEqual([
      ["named", "#p", null],
    ]);
    expect((quotedExport.program.body[1] as any).specifiers[0].exported).toMatchObject({
      type: "Literal",
      value: "#p",
    });
  });

});
