import { describe, expect, test } from "bun:test";
import { BindingFlags, parse, type SourceFile } from "yuku";
import { summary } from "./utils/summarize";

function spaces(file: SourceFile, name: string): [value: boolean, type: boolean] {
  const binding = file.bindings.find((candidate) => candidate.name === name)!;
  return [binding.has(BindingFlags.ValueSpace), binding.has(BindingFlags.TypeSpace)];
}

describe("variable kinds", () => {
  test("var, let, const, using", () => {
    expect(summary(`var a = 1; let b = 2; const c = 3; using d = e();`, { path: "input.js" }))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            a#0  var
            b#1  let
            c#2  const
            d#3  const
            e → free"
      `);
  });

  test("function and class, declaration and expression", () => {
    expect(
      summary(`function f() {} class C {} const g = function () {}; const D = class {};`, {
        path: "input.js",
      }),
    ).toMatchInlineSnapshot(`
        "global
          module [strict]
            f#0  function
            C#1  class
            g#2  const
            D#3  const
            function "f"
              functionBody BlockStatement
            class "C"
            function <anonymous>
              functionBody BlockStatement
            class <anonymous>"
      `);
  });

  test("parameters: simple, default, rest, destructured", () => {
    expect(
      summary(`function f(a, b = 1, ...rest) {} const g = ({ x }, [y]) => x + y;`, {
        path: "input.js",
      }),
    ).toMatchInlineSnapshot(`
        "global
          module [strict]
            f#0  function
            g#4  const
            function "f"
              a#1  param
              b#2  param
              rest#3  param
              functionBody BlockStatement
            function =>
              x#5  param
              y#6  param
              x → #5
              y → #6"
      `);
  });

  test("a catch binding is a function-scoped variable", () => {
    expect(summary(`try {} catch (err) {}`, { path: "input.js" })).toMatchInlineSnapshot(`
      "global
        module [strict]
          block BlockStatement
          block CatchClause
            err#0  catch"
    `);
  });

  test("a missing initializer keeps the declarator and its real comma", () => {
    expect(summary(`let x = ;`, { semanticErrors: true })).toMatchInlineSnapshot(`
      "diagnostics
        error: Expected an expression, but found ';'
      global
        module [strict]
          x#0  let"
    `);
    expect(summary(`let x = , y = 1;`, { semanticErrors: true })).toMatchInlineSnapshot(`
      "diagnostics
        error: Expected an expression, but found ','
      global
        module [strict]
          x#0  let
          y#1  let"
    `);
    expect(summary(`let x;`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          x#0  let"
    `);
  });

  test("a missing initializer at EOF or a block end keeps the declaration", () => {
    expect(summary(`let x =`, { semanticErrors: true })).toMatchInlineSnapshot(`
      "diagnostics
        error: Expected an expression, but found end of file
      global
        module [strict]
          x#0  let"
    `);
    expect(summary(`function f() { let x = }\nconst after = 1;`, { semanticErrors: true }))
      .toMatchInlineSnapshot(`
        "diagnostics
          error: Expected an expression, but found '}'
        global
          module [strict]
            f#0  function
            after#2  const
            function "f"
              functionBody BlockStatement
                x#1  let"
      `);
  });

  test("a missing initializer in a for head keeps its semicolon and comma", () => {
    expect(summary(`for (let x = ;;) {}`, { semanticErrors: true })).toMatchInlineSnapshot(`
      "diagnostics
        error: Expected an expression, but found ';'
      global
        module [strict]
          block ForStatement
            x#0  let
            block BlockStatement"
    `);
    expect(summary(`for (let x = , y = 1;;) {}`, { semanticErrors: true })).toMatchInlineSnapshot(`
      "diagnostics
        error: Expected an expression, but found ','
      global
        module [strict]
          block ForStatement
            x#0  let
            y#1  let
            block BlockStatement"
    `);
  });

  test("a missing initializer adds no reference or empty-name binding", () => {
    const file = parse(`let x = ;\nlet y = , z = 1;`, {
      analyze: true,
      path: "input.ts",
      semanticErrors: true,
    });
    expect(file.bindings.map((b) => b.name)).toEqual(["x", "y", "z"]);
    expect(file.references).toEqual([]);
    expect(file.diagnostics.map((d) => d.message)).toEqual([
      "Expected an expression, but found ';'",
      "Expected an expression, but found ','",
    ]);
  });

  test("a missing default export keeps its record without an empty reference", () => {
    const file = parse(`export default ;\nconst after = 1;`, {
      analyze: true,
      path: "input.js",
      semanticErrors: true,
    });
    expect(file.diagnostics.map((d) => d.message)).toEqual([
      "Expected an expression, but found ';'",
    ]);
    expect(file.references).toEqual([]);
    expect(file.exports.map((e) => [e.kind, e.name, e.local?.name ?? null])).toEqual([
      ["named", "default", null],
    ]);
    expect(file.exportedNames()).toEqual(["default"]);
    expect(file.program.body.map((node) => node.type)).toEqual([
      "ExportDefaultDeclaration",
      "VariableDeclaration",
    ]);
    const exported = file.program.body[0]!;
    if (exported.type !== "ExportDefaultDeclaration") throw new Error("expected an export default");
    const declaration = exported.declaration as any;
    expect(declaration.type).toBe("Identifier");
    expect(declaration.name).toBe("");
    expect(declaration.start).toBe(declaration.end);
    expect(file.sourceType).toBe("module");
  });

  test("a missing default export before a contextual declaration keeps both", () => {
    const file = parse(`export default let x = 1;\nconst after = 2;`, {
      analyze: true,
      path: "input.js",
      semanticErrors: true,
    });
    expect(file.diagnostics.map((d) => d.message)).toEqual([
      "Expected an expression, but found 'let'",
    ]);
    expect(file.program.body.map((node) => node.type)).toEqual([
      "ExportDefaultDeclaration",
      "VariableDeclaration",
      "VariableDeclaration",
    ]);
    expect(file.bindings.map((b) => b.name)).toEqual(["x", "after"]);
    expect(file.references).toEqual([]);
    expect(file.exports.map((e) => [e.kind, e.name, e.local?.name ?? null])).toEqual([
      ["named", "default", null],
    ]);
  });
});

describe("TypeScript declarations", () => {
  test("interface, type alias, enum, const enum", () => {
    expect(summary(`interface I {} type A = number; enum E {} const enum CE {}`))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            I#0  interface
            A#1  type
            E#2  enum
            CE#3  const-enum
            block TSInterfaceDeclaration
            block TSTypeAliasDeclaration
            block TSEnumBody
            block TSEnumBody"
      `);
  });

  test("a value namespace vs a type-only namespace", () => {
    expect(summary(`namespace V { export const x = 1; } namespace T { type Y = 1; }`))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            V#0  namespace value-module
            T#2  namespace
            tsModule
              x#1  const exported
            tsModule
              Y#3  type
              block TSTypeAliasDeclaration"
      `);
  });

  test("namespace members bind in the tsModule scope and resolve", () => {
    expect(summary(`namespace N { const x = 1; x; }`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          N#0  namespace value-module
          tsModule
            x#1  const
            x → #1"
    `);
  });

  test("a type parameter and an infer binding", () => {
    expect(summary(`type F<T> = T extends Array<infer U> ? U : never;`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          F#0  type
          block TSTypeAliasDeclaration
            T#1  type-param
            block TSConditionalType
              U#2  type-param
              T → #1 type
              Array → free type
              U → #2 type"
    `);
  });

  test("every declare form carries the ambient flag", () => {
    expect(summary(`declare const x: number; declare function f(a: number): void;`))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            x#0  const ambient
            f#1  function ambient
            function "f"
              a#2  param ambient"
      `);
  });

  test("a declare namespace makes its whole body ambient", () => {
    // an ambient binding skips strict reserved-word checks
    expect(summary(`declare namespace Foo { export var static: any; namespace Inner { var y; } }`))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            Foo#0  namespace value-module ambient
            tsModule
              static#1  var ambient exported
              Inner#2  namespace value-module ambient exported
              tsModule
                y#3  var ambient exported"
      `);
  });

  test("a declare enum makes its members ambient", () => {
    expect(summary(`declare enum E { A }\nenum E { B }`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          E#0  enum ×2
          block TSEnumBody
            A#1  ambient
          block TSEnumBody
            B#2  "
    `);
  });

  test("an unnamed enum keeps its members and local references without a name binding", () => {
    expect(summary(`declare enum { A, B = A }`)).toMatchInlineSnapshot(`
      "diagnostics
        error: Expected an identifier, but found '{'
      global
        module [strict]
          block TSEnumBody
            A#0  ambient
            B#1  ambient
            A → #0"
    `);
  });

  test("an unnamed enum exports no empty name and leaves a legal empty export name alone", () => {
    expect(summary(`export declare enum { A, B = A };`)).toMatchInlineSnapshot(`
      "diagnostics
        error: Expected an identifier, but found '{'
      global
        module [strict]
          block TSEnumBody
            A#0  ambient
            B#1  ambient
            A → #0"
    `);
    expect(
      summary(`export declare enum { A }; const foo = 1; export { foo as "" };`, {
        semanticErrors: true,
      }),
    ).toMatchInlineSnapshot(`
      "diagnostics
        error: Expected an identifier, but found '{'
      global
        module [strict]
          foo#1  const
          foo → #1 any
          block TSEnumBody
            A#0  ambient
      exports
         → #1"
    `);
  });

  test("an unnamed enum binds and exports no empty name", () => {
    const file = parse(`export enum { A, B = A };`, {
      analyze: true,
      path: "input.ts",
      semanticErrors: true,
    });
    expect(file.diagnostics.map((d) => d.message)).toEqual(["Expected an identifier, but found '{'"]);
    expect(file.bindings.map((b) => b.name)).toEqual(["A", "B"]);
    expect(file.bindings.find((b) => b.name === "A")!.has(BindingFlags.EnumMember)).toBe(true);
    expect(file.references.map((r) => [r.name, r.binding?.name])).toEqual([["A", "A"]]);
    expect(file.exportedNames()).toEqual([]);
  });
});

describe("declaration merging", () => {
  test("function overloads merge into one binding with every declarator", () => {
    expect(
      summary(`function f(a: number): void; function f(a: string): void; function f(a: any) {}`),
    ).toMatchInlineSnapshot(`
        "global
          module [strict]
            f#0  function ×3
            function "f"
              a#1  param ambient
            function "f"
              a#2  param ambient
            function "f"
              a#3  param
              functionBody BlockStatement"
      `);
  });

  test("class and interface merge", () => {
    expect(summary(`class C {} interface C {}`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          C#0  class interface ×2
          class "C"
          block TSInterfaceDeclaration"
    `);
  });

  test("enum and namespace merge", () => {
    expect(summary(`enum E { A } namespace E { export const b = 1; }`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          E#0  enum namespace value-module ×2
          block TSEnumBody
            A#1  
          tsModule
            b#2  const exported"
    `);
  });

  test("function and namespace merge", () => {
    expect(summary(`function f() {} namespace f { export const g = 1; }`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          f#0  function namespace value-module ×2
          function "f"
            functionBody BlockStatement
          tsModule
            g#1  const exported"
    `);
  });
});

describe("modifiers", () => {
  test("exported and default flags", () => {
    expect(summary(`export const a = 1; export default function named() {}`))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            a#0  const exported
            named#1  function exported default
            function "named"
              functionBody BlockStatement
        exports
          a → #0
          default → #1"
      `);
  });

  test("value-space and type-space imports", () => {
    expect(summary(`import v from "./v"; import type T from "./t"; import { type N } from "./n";`))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            v#0  import
            T#1  type-import
            N#2  type-import
        imports
          default → #0 from "./v"
          default → #1 from "./t" type
          N → #2 from "./n" type"
      `);
  });
});

describe("value space and type space", () => {
  test("a class is in both spaces, an interface and an alias in type, a const in value", () => {
    const source = `class C {} interface I {} type A = 1; const v = 1;`;
    const file = parse(source, { analyze: true, path: "input.ts" });
    expect(spaces(file, "C")).toEqual([true, true]);
    expect(spaces(file, "I")).toEqual([false, true]);
    expect(spaces(file, "A")).toEqual([false, true]);
    expect(spaces(file, "v")).toEqual([true, false]);
  });

  test("an enum lives in both spaces", () => {
    const file = parse(`enum E { A }`, { analyze: true, path: "input.ts" });
    expect(spaces(file, "E")).toEqual([true, true]);
  });

  test("an index signature's parameter is not exported with its member", () => {
    const file = parse(`export interface I { [k: string]: any }`, { analyze: true, path: "a.ts" });
    expect(file.bindings.find((b) => b.name === "k")!.has(BindingFlags.Exported)).toBe(false);
  });

  test("everything a declaration binds is ambient, type parameters and imports included", () => {
    const file = parse(
      `declare function f<T>(a: T): void;
      declare namespace N { import x = require("m"); interface I<U> { [k: string]: U } }`,
      { analyze: true, path: "a.ts" },
    );
    for (const name of ["f", "T", "a", "N", "x", "I", "U", "k"]) {
      const binding = file.bindings.find((b) => b.name === name)!;
      expect([name, binding.has(BindingFlags.Ambient)]).toEqual([name, true]);
    }
  });

  test("a namespace holding only a global block of types is not instantiated", () => {
    const file = parse(`namespace A { declare global { interface X {} } } export {};`, {
      analyze: true,
      path: "a.ts",
    });
    expect(file.bindings[0]!.has(BindingFlags.ValueModule)).toBe(false);
  });
});

describe("statement recovery", () => {
  test("a failed switch clause keeps its decorated class, later statements and exports in place", () => {
    const file = parse(
      `function first() {
        switch (k) {
          case 1:
            throw ;
            @dec class C {}
            break;
        }
        const after = 1;
      }
      function second() {
        switch (k) {
          case 1:
            throw
            @dec class D {}
          case 2:
            ok();
        }
      }
      function nested() {
        switch (k) {
          case 1:
            switch (m) {
              case 2:
                throw ;
                @dec class Inner {}
                break;
            }
            let afterNested = 1;
            break;
        }
        const afterOuter = 2;
      }
      export const top = 3;`,
      { analyze: true, path: "input.ts", sourceType: "module", semanticErrors: true },
    );
    expect(file.diagnostics.map((d) => d.message)).toEqual([
      "Expected an expression, but found ';'",
      "Line break not permitted after 'throw'",
      "Expected an expression, but found ';'",
    ]);
    expect(file.program.body.map((node) => node.type)).toEqual([
      "FunctionDeclaration",
      "FunctionDeclaration",
      "FunctionDeclaration",
      "ExportNamedDeclaration",
    ]);

    const [first, second, nested] = file.program.body as any[];
    expect(first.body.body.map((node: any) => node.type)).toEqual([
      "SwitchStatement",
      "VariableDeclaration",
    ]);
    const firstCase = first.body.body[0].cases[0];
    expect(firstCase.consequent.map((node: any) => node.type)).toEqual([
      "ClassDeclaration",
      "BreakStatement",
    ]);
    expect(firstCase.consequent[0].decorators.map((decorator: any) => decorator.expression.name))
      .toEqual(["dec"]);

    const secondCases = second.body.body[0].cases;
    expect(secondCases.map((node: any) => node.consequent.map((item: any) => item.type))).toEqual([
      ["ClassDeclaration"],
      ["ExpressionStatement"],
    ]);
    expect(secondCases[0].consequent[0].decorators[0].expression.name).toBe("dec");

    const nestedCases = nested.body.body[0].cases;
    expect(nestedCases[0].consequent.map((node: any) => node.type)).toEqual([
      "SwitchStatement",
      "VariableDeclaration",
      "BreakStatement",
    ]);
    expect(nestedCases[0].consequent[0].cases[0].consequent[0].decorators[0].expression.name)
      .toBe("dec");

    expect(file.bindings.map((binding) => [binding.name, binding.scope.kind, binding.scope.node.type]))
      .toEqual([
        ["first", "module", "Program"],
        ["C", "block", "SwitchStatement"],
        ["after", "functionBody", "BlockStatement"],
        ["second", "module", "Program"],
        ["D", "block", "SwitchStatement"],
        ["nested", "module", "Program"],
        ["Inner", "block", "SwitchStatement"],
        ["afterNested", "block", "SwitchStatement"],
        ["afterOuter", "functionBody", "BlockStatement"],
        ["top", "module", "Program"],
      ]);
    expect(file.exports.map((entry) => [entry.kind, entry.name, entry.local?.name ?? null])).toEqual([
      ["named", "top", "top"],
    ]);
    expect(file.exportedNames()).toEqual(["top"]);
  });

  test("a failed case header does not promote a following decorated class", () => {
    const file = parse(
      `function control() {
        switch (k) {
          case ):
            @dec class ShouldNotEscape {}
          case 2:
            ok();
        }
      }
      const after = 1;`,
      { analyze: true, path: "input.ts", semanticErrors: true },
    );
    expect(file.program.body.map((node) => node.type)).toEqual([
      "FunctionDeclaration",
      "VariableDeclaration",
    ]);
    const control = file.program.body[0] as any;
    expect(control.body.body.map((node: any) => node.type)).toEqual([
      "SwitchStatement",
      "ExpressionStatement",
      "ExpressionStatement",
    ]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["control", "after"]);
  });

  test("a failed case header does not adopt nested case or default labels", () => {
    const file = parse(
      `function f(){ switch(k){case ): switch(inner){case 2: hidden();} } const after=1; }
      function g(){ switch(k){case ): obj.default; case 3:keep(); } const after=1; }`,
      { analyze: true, path: "input.ts", semanticErrors: true },
    );
    expect(file.program.body.map((node) => node.type)).toEqual([
      "FunctionDeclaration",
      "VariableDeclaration",
      "FunctionDeclaration",
    ]);
    const [first, , second] = file.program.body as any[];
    expect(first.body.body.map((node: any) => node.type)).toEqual(["SwitchStatement"]);
    expect(first.body.body[0].cases).toEqual([]);
    expect(second.body.body.map((node: any) => node.type)).toEqual([
      "SwitchStatement",
      "VariableDeclaration",
    ]);
    expect(second.body.body[0].cases).toEqual([]);
    expect(file.references.map((reference) => reference.name)).toEqual(["k", "k"]);
    expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual([
      ["f", "module"],
      ["after", "module"],
      ["g", "module"],
      ["after", "functionBody"],
    ]);
  });
});
