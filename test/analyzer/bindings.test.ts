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

  test("empty parentheses keep a reference-free placeholder and are not writable targets", () => {
    const file = parse(`let x = ();\n() = x;\n()++;\n++();\nconst after = 1;`, {
      analyze: true,
      path: "input.js",
      sourceType: "script",
      semanticErrors: true,
    });
    expect(file.bindings.map((binding) => binding.name)).toEqual(["x", "after"]);
    expect(file.references.map((reference) => reference.name)).toEqual(["x"]);
    expect(file.references.some((reference) => reference.name === "")).toBe(false);
    expect(
      file.diagnostics.filter(
        (diagnostic) =>
          diagnostic.message ===
          "Empty parentheses are only allowed as arrow function parameters",
      ),
    ).toHaveLength(4);
    expect(
      file.diagnostics.some(
        (diagnostic) =>
          diagnostic.message ===
          "A parenthesized assignment target must be a variable or a property access",
      ),
    ).toBe(true);
    expect(
      file.diagnostics.filter(
        (diagnostic) =>
          diagnostic.message ===
          "The operand of an increment or decrement operator must be a variable or a property access",
      ),
    ).toHaveLength(2);

    const detached = structuredClone(file.program);
    for (let index = 0; index < detached.body.length; index++) {
      file.program.body[index] = detached.body[index]!;
    }
    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual(["x", "after"]);
    expect(file.references.map((reference) => reference.name)).toEqual(["x"]);
  });

  test("a missing comma operand keeps its sequence without an empty-name reference", () => {
    const file = parse(`let x = (a,);\nconst after = 1;`, {
      analyze: true,
      path: "input.ts",
      semanticErrors: true,
    });
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "A parenthesized expression cannot have a trailing comma",
    ]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["x", "after"]);
    expect(file.references.map((reference) => reference.name)).toEqual(["a"]);
    const declaration = file.program.body[0] as any;
    expect(declaration.type).toBe("VariableDeclaration");
    expect(declaration.declarations[0].init.type).toBe("ParenthesizedExpression");
    const sequence = declaration.declarations[0].init.expression;
    expect(sequence.type).toBe("SequenceExpression");
    expect(sequence.expressions.map((expression: any) => [
      expression.type,
      expression.name,
      expression.start,
      expression.end,
    ])).toEqual([
      ["Identifier", "a", 9, 10],
      ["Identifier", "", 11, 11],
    ]);
  });

  test("a confirmed arrow keeps a typed parameter with a missing default", () => {
    const source = `const f = (a, x: number = ) => x;`;
    const file = parse(source, {
      analyze: true,
      path: "input.ts",
      semanticErrors: true,
    });
    expect(file.diagnostics.map((diagnostic) => [
      diagnostic.start,
      diagnostic.end,
      diagnostic.message,
    ])).toEqual([[26, 27, "Expected an expression, but found ')'"]]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["f", "a", "x"]);
    expect(file.references.map((reference) => reference.name)).toEqual(["x"]);
    const arrow = (file.program.body[0] as any).declarations[0].init;
    expect(arrow.type).toBe("ArrowFunctionExpression");
    expect(arrow.params.map((param: any) => param.type)).toEqual([
      "Identifier",
      "AssignmentPattern",
    ]);
    const parameter = arrow.params[1];
    expect(parameter.left).toMatchObject({
      type: "Identifier",
      name: "x",
      typeAnnotation: { type: "TSTypeAnnotation" },
    });
    expect(parameter.right).toMatchObject({
      type: "Identifier",
      name: "",
      start: 26,
      end: 26,
    });
    expect(parameter.end).toBe(26);
  });

  test("a confirmed arrow keeps a direct parameter with a missing type", () => {
    const source = `const f = (a, x:) => x + a;`;
    const file = parse(source, {
      analyze: true,
      path: "input.ts",
      semanticErrors: true,
    });
    expect(file.diagnostics.map((diagnostic) => [
      diagnostic.start,
      diagnostic.end,
      diagnostic.message,
    ])).toEqual([[16, 17, "Expected a type, but found ')'"]]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["f", "a", "x"]);
    expect(file.references.map((reference) => reference.name)).toEqual(["x", "a"]);
    const arrow = (file.program.body[0] as any).declarations[0].init;
    expect(arrow.type).toBe("ArrowFunctionExpression");
    expect(arrow.params.map((param: any) => param.type)).toEqual(["Identifier", "Identifier"]);
    expect(arrow.params[1]).toMatchObject({
      type: "Identifier",
      name: "x",
      start: 14,
      end: 16,
      typeAnnotation: {
        type: "TSTypeAnnotation",
        start: 15,
        end: 16,
        typeAnnotation: {
          type: "TSTypeReference",
          start: 16,
          end: 16,
          typeArguments: null,
          typeName: { type: "Identifier", name: "", start: 16, end: 16 },
        },
      },
    });
    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual(["f", "a", "x"]);
    expect(file.references.map((reference) => reference.name)).toEqual(["x", "a"]);
  });

  test("a missing throw argument keeps its statement without an empty reference", () => {
    const file = parse(`throw ;\nconst after = 1;`, {
      analyze: true,
      path: "input.ts",
      semanticErrors: true,
    });
    expect(file.diagnostics.map((d) => d.message)).toEqual([
      "Expected an expression, but found ';'",
    ]);
    expect(file.program.body.map((node) => node.type)).toEqual([
      "ThrowStatement",
      "VariableDeclaration",
    ]);
    const thrown = file.program.body[0] as any;
    expect(thrown.argument.type).toBe("Identifier");
    expect(thrown.argument.name).toBe("");
    expect(thrown.argument.start).toBe(thrown.argument.end);
    expect(file.references).toEqual([]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["after"]);
  });

  test("a line break after throw leaves the next token for its own statement", () => {
    const source = `function f(){ throw\n@dec class C {}\n after(); }`;
    const file = parse(source, {
      analyze: true,
      path: "input.ts",
      semanticErrors: true,
    });
    expect(file.diagnostics.map((d) => d.message)).toEqual([
      "Line break not permitted after 'throw'",
    ]);
    const fn = file.program.body[0] as any;
    expect(fn.body.body.map((node: any) => node.type)).toEqual([
      "ThrowStatement",
      "ClassDeclaration",
      "ExpressionStatement",
    ]);
    const thrown = fn.body.body[0];
    const throwStart = source.indexOf("throw");
    expect(thrown.start).toBe(throwStart);
    expect(thrown.end).toBe(throwStart + "throw".length);
    expect(thrown.argument.type).toBe("Identifier");
    expect(thrown.argument.name).toBe("");
    expect(thrown.argument.start).toBe(thrown.end);
    expect(fn.body.body[1].start).toBe(source.indexOf("@dec"));
    expect(file.references.map((reference) => reference.name)).toEqual(["dec", "after"]);
  });

  test("missing throw arguments remain in their switch case scopes", () => {
    const file = parse(
      `function f(){ switch(k){case 1: throw ;\n after(); break; case 2: throw\n @dec class C {}\n break;} }`,
      { analyze: true, path: "input.ts", semanticErrors: true },
    );
    expect(file.diagnostics.map((d) => d.message)).toEqual([
      "Expected an expression, but found ';'",
      "Line break not permitted after 'throw'",
    ]);
    const fn = file.program.body[0] as any;
    expect(fn.body.body.map((node: any) => node.type)).toEqual(["SwitchStatement"]);
    const switchStatement = fn.body.body[0];
    expect(switchStatement.cases.map((c: any) => c.consequent.map((node: any) => node.type))).toEqual([
      ["ThrowStatement", "ExpressionStatement", "BreakStatement"],
      ["ThrowStatement", "ClassDeclaration", "BreakStatement"],
    ]);
    const classBinding = file.bindings.find((binding) => binding.name === "C")!;
    expect(classBinding.scope.kind).toBe("block");
    expect(classBinding.scope.node.type).toBe("SwitchStatement");
    expect(file.references.map((reference) => reference.name)).toEqual(["k", "after", "dec"]);
  });

  test("a real semicolon after a line break closes the throw statement", () => {
    const source = `function f(){ throw\n;\n after(); }`;
    const file = parse(source, {
      analyze: true,
      path: "input.ts",
      semanticErrors: true,
    });
    expect(file.diagnostics.map((d) => d.message)).toEqual([
      "Line break not permitted after 'throw'",
    ]);
    const fn = file.program.body[0] as any;
    expect(fn.body.body.map((node: any) => node.type)).toEqual([
      "ThrowStatement",
      "ExpressionStatement",
    ]);
    const thrown = fn.body.body[0];
    expect(thrown.start).toBe(source.indexOf("throw"));
    expect(thrown.end).toBe(source.indexOf(";") + 1);
    expect(thrown.argument.start).toBe(thrown.start + "throw".length);
    expect(thrown.argument.end).toBe(thrown.argument.start);
    expect(file.references.map((reference) => reference.name)).toEqual(["after"]);
  });

  test("legal throw expressions and empty returns keep their forms", () => {
    const file = parse(`function f(){ throw value; return; }`, {
      analyze: true,
      path: "input.ts",
      semanticErrors: true,
    });
    expect(file.diagnostics).toEqual([]);
    const fn = file.program.body[0] as any;
    expect(fn.body.body.map((node: any) => node.type)).toEqual([
      "ThrowStatement",
      "ReturnStatement",
    ]);
    expect(fn.body.body[0].argument).toMatchObject({ type: "Identifier", name: "value" });
    expect(fn.body.body[1].argument).toBeNull();
  });

  test("a partially parsed throw expression is not a missing argument", () => {
    const file = parse(`function f(){ throw 1 + ;\n after(); }`, {
      analyze: true,
      path: "input.ts",
      semanticErrors: true,
    });
    expect(file.diagnostics.map((d) => d.message)).toEqual([
      "Expected an expression, but found ';'",
    ]);
    const fn = file.program.body[0] as any;
    expect(fn.body.body).toEqual([]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["f"]);
    expect(file.references).toEqual([]);
  });

  test("a recovered missing throw still reports a lex error after the semicolon", () => {
    const file = parse(`throw; 'unterminated`, {
      analyze: true,
      path: "input.ts",
      semanticErrors: true,
    });
    expect(file.diagnostics.map((d) => [d.start, d.end, d.message])).toEqual([
      [5, 6, "Expected an expression, but found ';'"],
      [20, 20, "Unterminated string literal"],
    ]);
    expect(file.program.body).toEqual([]);
    expect(file.references).toEqual([]);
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

  test("a private enum member name keeps the enum but declares no binding", () => {
    const file = parse(`enum E { #x = 1, y = 2 }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.bindings.map((binding) => binding.name)).toContain("E");
    expect(file.bindings.map((binding) => binding.name)).toContain("y");
    expect(file.bindings.find((binding) => binding.name === "y")!.has(BindingFlags.EnumMember)).toBe(
      true,
    );
    expect(file.bindings.some((binding) => binding.name === "#x" || binding.name === "x")).toBe(
      false,
    );
    expect(file.references).toHaveLength(0);
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "An enum member cannot be named with a private identifier.",
    ]);
  });

  test("a detached private enum member id reanalyzes without a binding", () => {
    const file = parse(`enum E { x = 1, y = 2 }`, { path: "input.ts", analyze: true });
    expect(file.bindings.some((binding) => binding.name === "x")).toBe(true);
    const detached = structuredClone(file.program);
    const declaration = detached.body[0] as any;
    const member = declaration.body.members[0];
    member.id = {
      type: "PrivateIdentifier",
      name: "x",
      start: member.id.start,
      end: member.id.end,
    };
    file.program.body[0] = declaration;
    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toContain("E");
    expect(file.bindings.map((binding) => binding.name)).toContain("y");
    expect(file.bindings.some((binding) => binding.name === "x" || binding.name === "#x")).toBe(
      false,
    );
  });

  test("an escaped private enum member name stays parent generic failure", () => {
    const file = parse(`enum E { #\\u0078 = 1, y = 2 }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.bindings).toHaveLength(0);
    expect(file.program.body).toHaveLength(0);
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Expected an enum member, but found '#\\u0078'",
    ]);
  });

  test("a computed private enum member keeps its existing computed diagnostics", () => {
    const file = parse(`enum E { [#x] = 1, y = 2 }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.bindings.map((binding) => binding.name)).toContain("E");
    expect(file.bindings.map((binding) => binding.name)).toContain("y");
    expect(file.bindings.some((binding) => binding.name === "x" || binding.name === "#x")).toBe(
      false,
    );
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toContain(
      "Computed property names are not allowed in enums",
    );
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).not.toContain(
      "An enum member cannot be named with a private identifier.",
    );
  });

  test("private enum recovery does not share identity with other private-name roles", () => {
    const source = `class C { #x = 1; m() { return this.#x; } }
interface I { #x: number; #m<T>(a: T): T; keep: number; }
interface H extends /re/ { z: number; }
lbl: { break #x; }
enum E { #x = 1, y = 2 }
const after = 1;`;
    const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
    const body = file.program.body as any[];
    expect(body.map((node) => node.type)).toEqual([
      "ClassDeclaration",
      "TSInterfaceDeclaration",
      "TSInterfaceDeclaration",
      "LabeledStatement",
      "TSEnumDeclaration",
      "VariableDeclaration",
    ]);
    const ifaceKey = body[1].body.body[0].key;
    const enumMember = body[4].body.members[0].id;
    const privateLabel = body[3].body.body[0].label;
    expect(ifaceKey).toMatchObject({ type: "PrivateIdentifier", name: "x" });
    expect(enumMember).toMatchObject({ type: "PrivateIdentifier", name: "x" });
    expect(privateLabel).toMatchObject({ type: "Identifier", name: "#x" });
    expect(enumMember).not.toBe(ifaceKey);
    expect(enumMember.start).not.toBe(ifaceKey.start);
    expect(file.bindings.map((binding) => binding.name)).toEqual([
      "C",
      "I",
      "T",
      "a",
      "H",
      "E",
      "y",
      "after",
    ]);
    expect(file.bindings.find((binding) => binding.name === "y")!.has(BindingFlags.EnumMember)).toBe(
      true,
    );
    expect(file.bindings.some((binding) => binding.name === "#x" || binding.name === "x")).toBe(
      false,
    );
    expect(file.references.map((reference) => reference.name)).toEqual(["T", "T"]);
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers are not allowed outside class bodies",
      "Private identifiers are not allowed outside class bodies",
      "An interface can only extend an identifier/qualified-name with optional type arguments.",
      "Private identifiers are not allowed outside class bodies.",
      "An enum member cannot be named with a private identifier.",
      "Cannot find label '#x'",
    ]);
    const enumDiagnostic = file.diagnostics.find(
      (diagnostic) => diagnostic.message === "An enum member cannot be named with a private identifier.",
    )!;
    expect(enumDiagnostic.start).toBe(enumMember.start);
    expect(enumDiagnostic.end).toBe(enumMember.end);
    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual([
      "C",
      "I",
      "T",
      "a",
      "H",
      "E",
      "y",
      "after",
    ]);
    expect(file.references.map((reference) => reference.name)).toEqual(["T", "T"]);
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
