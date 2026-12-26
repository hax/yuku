import { describe, expect, test } from "bun:test";
import { parse, print } from "yuku";
import { summary } from "./utils/summarize";

describe("root scope", () => {
  test("module wraps global, top-level bindings land in module scope", () => {
    expect(summary(`let x = 1;`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          x#0  let"
    `);
  });

  test("a script has only the global scope, non-strict", () => {
    expect(summary(`var x = 1; function f() {}`, { path: "input.cjs" })).toMatchInlineSnapshot(`
      "global
        x#0  var
        f#1  function
        function "f"
          functionBody BlockStatement"
    `);
  });
});

describe("lexical scopes", () => {
  test("a block scopes let/const but not var", () => {
    expect(summary(`{ let a = 1; const b = 2; var c = 3; }`, { path: "input.js" }))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            c#2  var
            block BlockStatement
              a#0  let
              b#1  const"
      `);
  });

  test("a for head and body are distinct block scopes", () => {
    expect(summary(`for (let i = 0; i < 1; i++) { let j = i; }`, { path: "input.js" }))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            block ForStatement
              i#0  let
              i → #0
              i → #0 write
              block BlockStatement
                j#1  let
                i → #0"
      `);
  });

  test("function and arrow each open a function scope", () => {
    expect(summary(`function f(a) { const g = (b) => a + b; }`, { path: "input.js" }))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            f#0  function
            function "f"
              a#1  param
              functionBody BlockStatement
                g#2  const
                function =>
                  b#3  param
                  a → #1
                  b → #3"
      `);
  });

  test("a named function expression gets its own name scope", () => {
    expect(summary(`const f = function rec(n) { return rec(n); };`, { path: "input.js" }))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            f#0  const
            expressionName "rec"
              rec#1  function
              function "rec"
                n#2  param
                functionBody BlockStatement
                  rec → #1
                  n → #2"
      `);
  });

  test("class declaration and static block", () => {
    expect(summary(`class C { m() {} static { let s = 1; } }`, { path: "input.js" }))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            C#0  class
            class "C"
              function <anonymous>
                functionBody BlockStatement
              staticBlock
                s#1  let"
      `);
  });

  test("a catch clause scopes its parameter, optional binding adds none", () => {
    expect(summary(`try {} catch (e) { e; } try {} catch { let y; }`, { path: "input.js" }))
      .toMatchInlineSnapshot(`
        "global
          module [strict]
            block BlockStatement
            block CatchClause
              e#0  catch
              e → #0
            block BlockStatement
            block CatchClause
              y#1  let"
      `);
  });

  test("a TS namespace opens a module scope that holds its members", () => {
    expect(summary(`namespace N { export const x = 1; }`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          N#0  namespace value-module
          tsModule
            x#1  const exported"
    `);
  });
});

describe("strict mode", () => {
  test("modules are implicitly strict", () => {
    expect(summary(`let x = 1;`)).toMatchInlineSnapshot(`
      "global
        module [strict]
          x#0  let"
    `);
  });

  test("a use-strict directive turns a sloppy script function strict", () => {
    expect(summary(`function f() { "use strict"; return 1; }`, { path: "input.cjs" }))
      .toMatchInlineSnapshot(`
        "global
          f#0  function
          function "f" [strict]
            functionBody BlockStatement"
      `);
  });
});

describe("hoist targets", () => {
  test("a var in a nested block hoists to the enclosing function scope", () => {
    const file = parse(`function outer() { { var v = 1; } }`, { analyze: true, path: "input.js" });
    const fnScope = file.scopes.find((s) => s.kind === "function")!;
    const blockScope = file.scopes.find((s) => s.kind === "block")!;
    const v = file.bindings.find((s) => s.name === "v")!;

    expect(blockScope.hoistTarget).toBe(fnScope);
    expect(v.scope).toBe(fnScope);
  });

  test("a function scope is its own hoist target", () => {
    const file = parse(`function f() {}`, { analyze: true, path: "input.js" });
    const fnScope = file.scopes.find((s) => s.kind === "function")!;
    expect(fnScope.hoistTarget).toBe(fnScope);
  });
});

describe("regexp heritage recovery", () => {
  test("a recovered interface heritage item leaves following bindings in the function body", () => {
    const file = parse(`function f() { interface I extends /re/ { x: number } let after = 3; }`, {
      lang: "ts",
      analyze: true,
      path: "input.ts",
    });
    const after = file.bindings.find((binding) => binding.name === "after")!;
    expect(after.scope.kind).toBe("functionBody");
    expect(after.scope.parent?.node.type).toBe("FunctionDeclaration");
    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual(["f", "I", "after"]);
  });

  test("a recovered regexp implements item leaves the class and following binding scoped", () => {
    const file = parse(`function f() { class C implements /re/ { m() {} } let after = 3; }`, {
      lang: "ts",
      analyze: true,
      path: "input.ts",
    });
    const after = file.bindings.find((binding) => binding.name === "after")!;
    expect(after.scope.kind).toBe("functionBody");
    expect(after.scope.parent?.node.type).toBe("FunctionDeclaration");
    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual(["f", "C", "after"]);
  });
});

describe("partial function body at end of file", () => {
  const cases: [
    string,
    string,
    string[],
    "FunctionDeclaration" | "FunctionExpression" | "ArrowFunctionExpression",
  ][] = [
    ["declaration", "function f() {\n let x=1;", ["f", "x"], "FunctionDeclaration"],
    [
      "typed declaration",
      "function f<T>(a: T): T {\n let x=1;",
      ["f", "T", "a", "x"],
      "FunctionDeclaration",
    ],
    ["function expression", "const f = function g() {\n let x=1;", ["f", "g", "x"], "FunctionExpression"],
    ["arrow", "const f = () => {\n let x=1;", ["f", "x"], "ArrowFunctionExpression"],
    [
      "typed block arrow",
      "const f = (a: number): number => {\n let x=1;",
      ["f", "a", "x"],
      "ArrowFunctionExpression",
    ],
    ["default export", "export default function f() {\n let x=1;", ["f", "x"], "FunctionDeclaration"],
    ["named export", "export function f() {\n let x=1;", ["f", "x"], "FunctionDeclaration"],
  ];

  for (const [label, source, names, parentType] of cases) {
    test(`${label} keeps its function-body binding`, () => {
      const file = parse(source, { lang: "ts", analyze: true, semanticErrors: true, path: "input.ts" });
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
        "Expected '}' to close the function body, but found end of file",
      ]);
      expect(file.bindings.map((binding) => binding.name)).toEqual(names);
      const x = file.bindings.find((binding) => binding.name === "x")!;
      expect(x.scope.kind).toBe("functionBody");
      expect(x.scope.parent?.node.type).toBe(parentType);
      file.reanalyze();
      expect(file.bindings.map((binding) => binding.name)).toEqual(names);
    });
  }

  test("a previous body diagnostic keeps the parent no-body result", () => {
    for (const source of [
      "function f() {\n  return (",
      "function f() {\n  const x = 1; /* never closed",
      "function f() {\n  let x =",
      "function f() {\n  if (x) {\n    y();",
    ]) {
      const file = parse(source, { lang: "ts", analyze: true, semanticErrors: true, path: "input.ts" });
      expect(file.program.body.map((node) => node.type)).toEqual(["TSDeclareFunction"]);
      expect(file.bindings.map((binding) => binding.name)).toEqual(["f"]);
      expect(file.diagnostics.at(-1)!.message).toBe(
        "Expected '}' to close the function body, but found end of file",
      );
      expect(file.diagnostics).toHaveLength(2);
    }
  });

  test("an independent earlier error does not disable the clean-body recovery", () => {
    const body = "function f() {\n  let x = 1;";
    const reference = parse(body, { lang: "ts", analyze: true, semanticErrors: true, path: "input.ts" });
    const stripSpans = (value: unknown): unknown => {
      if (Array.isArray(value)) return value.map(stripSpans);
      if (value === null || typeof value !== "object") return value;
      return Object.fromEntries(
        Object.entries(value)
          .filter(([key]) => key !== "start" && key !== "end")
          .map(([key, child]) => [key, stripSpans(child)]),
      );
    };
    const functionNode = reference.program.body[0];
    const cases: [string, string[], string[]][] = [
      ["const before = 1;\n", ["before", "f", "x"], []],
      ["throw;\n", ["f", "x"], ["Expected an expression, but found ';'"]],
      ["obj[];\n", ["f", "x"], ["Expected an expression, but found ']'"]],
      [
        "const = 1;\n",
        ["f", "x"],
        ["Expected an identifier or a destructuring pattern, but found '='"],
      ],
    ];

    for (const [prefix, expectedBindings, prefixDiagnostics] of cases) {
      const file = parse(`${prefix}${body}`, {
        lang: "ts",
        analyze: true,
        semanticErrors: true,
        path: "input.ts",
      });
      expect(file.program.body.at(-1)!.type).toBe("FunctionDeclaration");
      expect(stripSpans(file.program.body.at(-1))).toEqual(stripSpans(functionNode));
      expect(file.bindings.map((binding) => binding.name)).toEqual(expectedBindings);
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
        ...prefixDiagnostics,
        "Expected '}' to close the function body, but found end of file",
      ]);
      expect(print(file).code.endsWith(print(reference).code)).toBe(true);
      const x = file.bindings.find((binding) => binding.name === "x")!;
      expect(x.scope.kind).toBe("functionBody");
      expect(x.scope.parent?.node.type).toBe("FunctionDeclaration");
      file.reanalyze();
      expect(file.bindings.map((binding) => binding.name)).toEqual(expectedBindings);
    }
  });

  test("a lossy parameter list keeps the parent no-body result", () => {
    const cases: [string, string[]][] = [
      ["function f(a =) {\n  return a;", ["f"]],
      ["function f(ok: number, a =) {\n  return a;", ["f", "ok"]],
      ["function f(... , a) {\n  return a;", ["f", "a"]],
    ];
    for (const [source, expectedBindings] of cases) {
      const file = parse(source, {
        lang: "ts",
        analyze: true,
        semanticErrors: true,
        path: "input.ts",
      });
      expect(file.program.body.map((node) => node.type)).toEqual(["TSDeclareFunction"]);
      expect(file.diagnostics).toHaveLength(2);
      expect(file.bindings.map((binding) => binding.name)).toEqual(expectedBindings);
      expect(file.references).toEqual([]);
      expect(print(file).code.endsWith(");")).toBe(true);
    }
  });

  test("a typed arrow header diagnostic keeps the parent no-body result", () => {
    const source = "const f = (a: number =) => {\n  const y = 1;\n  return a;";
    const file = parse(source, {
      lang: "ts",
      analyze: true,
      semanticErrors: true,
      path: "input.ts",
    });
    expect(file.program.body).toEqual([]);
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Expected an expression, but found ')'",
      "Expected '}' to close the function body, but found end of file",
    ]);
    expect(file.bindings).toEqual([]);
    expect(file.references).toEqual([]);
  });

  test("generic type and return-type header diagnostics keep parent results", () => {
    const cases: [string, string[], string[]][] = [
      ["function f<T(){ const x=1; return x;", ["TSDeclareFunction"], ["f"]],
      [
        "const f=function g<T(){ const x=1; return x;",
        ["VariableDeclaration"],
        ["f", "g"],
      ],
      [
        "function f(): {m<T(): void} { const x=1;",
        ["TSDeclareFunction"],
        ["f"],
      ],
      ["const f=(): { m<T():void } => { const x=1;", [], []],
    ];
    for (const [source, top, expectedBindings] of cases) {
      const file = parse(source, {
        lang: "ts",
        analyze: true,
        semanticErrors: true,
        path: "input.ts",
      });
      expect(file.program.body.map((node) => node.type as string)).toEqual(top);
      expect(file.bindings.map((binding) => binding.name)).toEqual(expectedBindings);
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
        "Expected '>' to close the type parameter list, but found '('",
        "Expected '}' to close the function body, but found end of file",
      ]);
    }
  });

  test("closed-body oracle agrees on AST, scopes, bindings and semantic diagnostics", () => {
    const stripSpans = (value: unknown): unknown => {
      if (Array.isArray(value)) return value.map(stripSpans);
      if (value === null || typeof value !== "object") return value;
      return Object.fromEntries(
        Object.entries(value)
          .filter(([key]) => key !== "start" && key !== "end")
          .map(([key, child]) => [key, stripSpans(child)]),
      );
    };
    const cases: [string, string][] = [
      [
        "function f<T>(a: T): T {\n let x=1;\n return a;",
        "function f<T>(a: T): T {\n let x=1;\n return a;\n}",
      ],
      [
        "const f = (a: number): number => {\n let x=1;\n return a;",
        "const f = (a: number): number => {\n let x=1;\n return a;\n};",
      ],
      ["function f() {\n let x=1;\n let x=2;", "function f() {\n let x=1;\n let x=2;\n}"],
    ];
    for (const [open, closed] of cases) {
      const file = parse(open, {
        lang: "ts",
        analyze: true,
        semanticErrors: true,
        path: "input.ts",
      });
      const oracle = parse(closed, {
        lang: "ts",
        analyze: true,
        semanticErrors: true,
        path: "input.ts",
      });
      expect(stripSpans(file.program)).toEqual(stripSpans(oracle.program));
      expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual(
        oracle.bindings.map((binding) => [binding.name, binding.scope.kind]),
      );
      expect(file.scopes.map((scope) => scope.kind)).toEqual(oracle.scopes.map((scope) => scope.kind));
      expect(file.references.map((reference) => reference.name)).toEqual(
        oracle.references.map((reference) => reference.name),
      );
      expect(
        file.diagnostics
          .filter(
            (diagnostic) => diagnostic.message !== "Expected '}' to close the function body, but found end of file",
          )
          .map((diagnostic) => diagnostic.message),
      ).toEqual(oracle.diagnostics.map((diagnostic) => diagnostic.message));
      expect(print(file).code).toBe(print(oracle).code);
      expect(print(structuredClone(file.program)).code).toBe(print(oracle).code);
    }
  });

  test("nested closed bodies recover; a nested missing brace keeps the parent", () => {
    const nestedClosed = parse("function f() {\n function g() {\n  let x=1;\n }\n", {
      lang: "ts",
      analyze: true,
      semanticErrors: true,
      path: "input.ts",
    });
    expect(nestedClosed.program.body.map((node) => node.type)).toEqual(["FunctionDeclaration"]);
    expect(nestedClosed.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Expected '}' to close the function body, but found end of file",
    ]);
    expect(nestedClosed.bindings.map((binding) => binding.name)).toEqual(["f", "g", "x"]);
    expect(nestedClosed.bindings.find((binding) => binding.name === "x")!.scope.parent?.node.type)
      .toBe("FunctionDeclaration");

    for (const source of [
      "function f() {\n function g() {\n  let x=1;",
      "function f() {\n const g = () => {\n  let x=1;",
    ]) {
      const file = parse(source, {
        lang: "ts",
        analyze: true,
        semanticErrors: true,
        path: "input.ts",
      });
      expect(file.program.body.map((node) => node.type)).toEqual(["TSDeclareFunction"]);
      expect(file.bindings.map((binding) => binding.name)).toEqual(["f"]);
      expect(file.diagnostics).toHaveLength(2);
    }
  });

  test("single-name, async and method entries keep parent results", () => {
    const cases: [string, string[], string[]][] = [
      ["const f = x => {\n let y=1;", [], []],
      ["async function f() {\n let x=1;", ["TSDeclareFunction"], ["f"]],
      ["const f = async () => {\n let x=1;", [], []],
      ["const f = async function g() {\n let x=1;", ["VariableDeclaration"], ["f", "g"]],
      ["const f = async x => {\n let y=1;", [], []],
      ["class C { m() {\n let x=1;", [], []],
      ["const o = { m() {\n let x=1;", [], []],
      ["export default async function f() {\n let x=1;", ["ExportDefaultDeclaration"], ["f"]],
      ["export async function f() {\n let x=1;", ["ExportNamedDeclaration"], ["f"]],
    ];
    for (const [source, top, expectedBindings] of cases) {
      const file = parse(source, {
        lang: "ts",
        analyze: true,
        semanticErrors: true,
        path: "input.ts",
      });
      expect(file.program.body.map((node) => node.type as string)).toEqual(top);
      expect(file.bindings.map((binding) => binding.name)).toEqual(expectedBindings);
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
        "Expected '}' to close the function body, but found end of file",
      ]);
    }
  });

  test("the JS parenthesized cover-arrow path uses the pre-cover baseline", () => {
    const file = parse("const f = (a) => {\n let x=1;", {
      lang: "js",
      analyze: true,
      semanticErrors: true,
      path: "input.js",
    });
    expect(file.program.body.map((node) => node.type)).toEqual(["VariableDeclaration"]);
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Expected '}' to close the function body, but found end of file",
    ]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["f", "a", "x"]);
    expect(file.bindings.find((binding) => binding.name === "x")!.scope.kind).toBe("functionBody");
  });
});
