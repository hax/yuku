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

  test("a mixed regexp, call, optional-chain and generic heritage list keeps every item and later private enum", () => {
    const source = [
      "interface I extends /re/, makeBase(), ns?.B, Base<T> { x: number }",
      "class C implements /re/, makeBase(), ns?.B, Base<T> { m() {} }",
      "enum E { #x = 1, y = 2 }",
      "const after = 1;",
    ].join("\n");
    const printed = [
      "interface I extends /re/, makeBase(), ns?.B, Base<T> {",
      "  x: number;",
      "}",
      "class C implements /re/, makeBase(), ns?.B, Base<T> {",
      "  m() {}",
      "}",
      "enum E {",
      "  #x = 1,",
      "  y = 2",
      "}",
      "const after = 1;",
    ].join("\n");
    const interfaceMessage =
      "An interface can only extend an identifier/qualified-name with optional type arguments.";
    const classMessage =
      "A class can only implement an identifier/qualified-name with optional type arguments.";
    const enumMessage = "An enum member cannot be named with a private identifier.";
    const expectedMessages = [
      interfaceMessage,
      interfaceMessage,
      interfaceMessage,
      classMessage,
      classMessage,
      classMessage,
      enumMessage,
    ];
    const expectedSpans = ["/re/", "makeBase()", "ns?.B", "/re/", "makeBase()", "ns?.B", "#x"];
    const expectedBindings = [
      ["I", "module"],
      ["C", "module"],
      ["E", "module"],
      ["y", "block"],
      ["after", "module"],
    ];
    const expectedReferences = ["makeBase", "ns", "Base", "T", "makeBase", "ns", "Base", "T"];

    for (const preserveParens of [true, false]) {
      const options = { lang: "ts", analyze: true, semanticErrors: true, path: "input.ts" } as const;
      const file = parse(source, { ...options, preserveParens });
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual(expectedMessages);
      expect(file.diagnostics.map((diagnostic) => source.slice(diagnostic.start, diagnostic.end))).toEqual(
        expectedSpans,
      );
      expect(file.program.body.map((node) => node.type)).toEqual([
        "TSInterfaceDeclaration",
        "ClassDeclaration",
        "TSEnumDeclaration",
        "VariableDeclaration",
      ]);
      const iface = file.program.body[0] as any;
      const cls = file.program.body[1] as any;
      expect(iface.extends.map((item: any) => [item.expression.type, item.typeArguments?.type ?? null])).toEqual([
        ["Literal", null],
        ["CallExpression", null],
        ["ChainExpression", null],
        ["Identifier", "TSTypeParameterInstantiation"],
      ]);
      expect(cls.implements.map((item: any) => [item.expression.type, item.typeArguments?.type ?? null])).toEqual([
        ["Literal", null],
        ["CallExpression", null],
        ["ChainExpression", null],
        ["Identifier", "TSTypeParameterInstantiation"],
      ]);
      expect(iface.body.body.map((member: any) => member.key.name)).toEqual(["x"]);
      expect(cls.body.body.map((member: any) => member.key.name)).toEqual(["m"]);
      expect(
        (file.program.body[2] as any).body.members.map((member: any) => [member.id.type, member.id.name]),
      ).toEqual([
        ["PrivateIdentifier", "x"],
        ["Identifier", "y"],
      ]);
      expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual(expectedBindings);
      expect(file.references.map((reference) => reference.name)).toEqual(expectedReferences);
      expect(print(file).code).toBe(printed);
      expect(print(structuredClone(file.program)).code).toBe(printed);

      const reparsed = parse(printed, { ...options, preserveParens });
      expect(
        reparsed.diagnostics.map((diagnostic) => [
          diagnostic.message,
          printed.slice(diagnostic.start, diagnostic.end),
        ]),
      ).toEqual(file.diagnostics.map((diagnostic) => [diagnostic.message, source.slice(diagnostic.start, diagnostic.end)]));
      expect(reparsed.program.body.map((node) => node.type)).toEqual(file.program.body.map((node) => node.type));
      file.reanalyze();
      expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual(expectedBindings);
      expect(file.references.map((reference) => reference.name)).toEqual(expectedReferences);
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual(expectedMessages);
    }
  });

  test("heritage type arguments and incomplete continuations keep their baseline failures and following binding", () => {
    const options = { lang: "ts", analyze: true, semanticErrors: true, path: "input.ts" } as const;
    const valid = parse("interface I extends A<T>, Base { x: number }\nconst after = 1;", options);
    expect(valid.diagnostics).toEqual([]);
    expect(valid.program.body.map((node) => node.type)).toEqual([
      "TSInterfaceDeclaration",
      "VariableDeclaration",
    ]);
    expect((valid.program.body[0] as any).extends).toHaveLength(2);
    expect(valid.bindings.map((binding) => binding.name)).toEqual(["I", "after"]);

    const failures: [string, string][] = [
      ["interface I extends A<T>.B { x:number }\nconst after = 1;", "Expected '{' to start the interface body, but found '.'"],
      ["interface I extends A<T>() { x:number }\nconst after = 1;", "Expected '{' to start the interface body, but found '('"],
      ["interface I extends makeBase(,) { x:number }\nconst after = 1;", "Expected an expression, but found ','"],
      ["interface I extends makeBase(). { x:number }\nconst after = 1;", "Expected a property name after '.', but found '{'"],
      ["interface I extends ns?. { x:number }\nconst after = 1;", "Expected a property name, '[', or '(' after '?.', but found '{'"],
    ];
    for (const [source, message] of failures) {
      const file = parse(source, options);
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([message]);
      expect(file.program.body.map((node) => node.type)).toEqual(["VariableDeclaration"]);
      expect(file.bindings.map((binding) => binding.name)).toEqual(["after"]);
      expect(print(file).code).toBe("const after = 1;");
    }
  });
});

describe("program function declaration at EOF", () => {
  const missingBody =
    "Expected '}' to close the function body, but found end of file";
  const stripSpans = (value: unknown): unknown => {
    if (Array.isArray(value)) return value.map(stripSpans);
    if (value === null || typeof value !== "object") return value;
    return Object.fromEntries(
      Object.entries(value)
        .filter(([key]) => key !== "start" && key !== "end")
        .map(([key, child]) => [key, stripSpans(child)]),
    );
  };

  test("clean top-level functions keep bodies and functionBody bindings", () => {
    const cases: [string, string[]][] = [
      ["function f() {\n let x=1;", ["f", "x"]],
      ["function f<T>(a: T): T {\n let x=1;", ["f", "T", "a", "x"]],
      ["function* f() {\n let x=1;", ["f", "x"]],
      ["function f\\u0061() {\n let x=1;", ["fa", "x"]],
    ];
    for (const [source, expectedBindings] of cases) {
      const file = parse(source, {
        lang: "ts",
        analyze: true,
        semanticErrors: true,
        path: "input.ts",
      });
      expect(file.program.body.map((node) => node.type)).toEqual(["FunctionDeclaration"]);
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([missingBody]);
      expect(file.bindings.map((binding) => binding.name)).toEqual(expectedBindings);
      const x = file.bindings.find((binding) => binding.name === "x")!;
      expect(x.scope.kind).toBe("functionBody");
      expect(x.scope.parent?.node.type).toBe("FunctionDeclaration");
      file.reanalyze();
      expect(file.bindings.map((binding) => binding.name)).toEqual(expectedBindings);
    }
  });

  test("independent earlier diagnostics do not block a clean program function body", () => {
    const body = "function f() {\n let x=1;";
    const reference = parse(body, {
      lang: "ts",
      analyze: true,
      semanticErrors: true,
      path: "input.ts",
    });
    const functionNode = stripSpans(reference.program.body[0]);
    const cases: [string, string[], string[]][] = [
      ["const before=1;\n", ["before", "f", "x"], []],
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
      expect(stripSpans(file.program.body.at(-1))).toEqual(functionNode);
      expect(file.bindings.map((binding) => binding.name)).toEqual(expectedBindings);
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
        ...prefixDiagnostics,
        missingBody,
      ]);
      expect(print(file).code.endsWith(print(reference).code)).toBe(true);
    }
  });

  test("heritage and enum diagnostics before the function do not block its EOF recovery", () => {
    const options = { lang: "ts", analyze: true, semanticErrors: true, path: "input.ts" } as const;
    const interfaceMessage =
      "An interface can only extend an identifier/qualified-name with optional type arguments.";
    const enumMessage = "An enum member cannot be named with a private identifier.";
    const prefixCases: [string, string[]][] = [
      ["interface I extends makeBase() { x: number }\n", [interfaceMessage]],
      ["enum E { #x = 1, y = 2 }\n", [enumMessage]],
      [
        "interface I extends makeBase() { x: number }\nenum E { #x = 1, y = 2 }\n",
        [interfaceMessage, enumMessage],
      ],
    ];
    const body = "function f() {\n  const v = 1;";
    for (const [prefix, prefixMessages] of prefixCases) {
      const file = parse(`${prefix}${body}`, options);
      const control = parse(`${prefix}${body}\n}`, options);
      expect(file.program.body.at(-1)!.type).toBe("FunctionDeclaration");
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
        ...prefixMessages,
        missingBody,
      ]);
      expect(control.diagnostics.map((diagnostic) => diagnostic.message)).toEqual(prefixMessages);
      expect(stripSpans(file.program)).toEqual(stripSpans(control.program));
      const prefixBindings = parse(prefix, options).bindings.map((binding) => binding.name);
      expect(file.bindings.map((binding) => binding.name)).toEqual([...prefixBindings, "f", "v"]);
      const v = file.bindings.find((binding) => binding.name === "v")!;
      expect(v.scope.kind).toBe("functionBody");
      expect(v.scope.parent?.node.type).toBe("FunctionDeclaration");
      expect(print(file).code).toBe(print(control).code);
      expect(print(structuredClone(file.program)).code).toBe(print(control).code);
      file.reanalyze();
      expect(file.bindings.map((binding) => binding.name)).toEqual([...prefixBindings, "f", "v"]);
      expect(file.bindings.find((binding) => binding.name === "v")!.scope.kind).toBe("functionBody");
    }
  });

  test("heritage and enum diagnostics inside the function body keep the parent no-body result", () => {
    const options = { lang: "ts", analyze: true, semanticErrors: true, path: "input.ts" } as const;
    const interfaceMessage =
      "An interface can only extend an identifier/qualified-name with optional type arguments.";
    const enumMessage = "An enum member cannot be named with a private identifier.";
    const cases: [string, string[]][] = [
      [
        "function f() {\n  interface I extends makeBase() { x: number }\n  const v = 1;",
        [interfaceMessage, missingBody],
      ],
      [
        "function f() {\n  enum E { #x = 1, y = 2 }\n  const v = 1;",
        [enumMessage, missingBody],
      ],
      [
        "function f() {\n  interface I extends makeBase() { x: number }\n  enum E { #x = 1, y = 2 }\n  const v = 1;",
        [interfaceMessage, enumMessage, missingBody],
      ],
    ];
    for (const [source, expectedMessages] of cases) {
      const file = parse(source, options);
      expect(file.program.body.map((node) => node.type)).toEqual(["TSDeclareFunction"]);
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual(expectedMessages);
      expect(file.bindings.map((binding) => binding.name)).toEqual(["f"]);
      expect(print(file).code).toBe("function f();");
      expect(print(structuredClone(file.program)).code).toBe("function f();");
    }
  });

  test("header or body diagnostics keep the parent no-body result", () => {
    const cases: [string, string[]][] = [
      ["function f<T(){ const x=1;", ["f"]],
      ["function f(): {m<T(): void} { const x=1;", ["f"]],
      ["function f(a =){ return a;", ["f"]],
      ["function f(... , a){ return a;", ["f", "a"]],
      ["function f() {\n return (", ["f"]],
      ["function f() {\n const x=1; /* never closed", ["f"]],
      ["function f() {\n let x =", ["f"]],
      ["function f() {\n if (x) {\n  y();", ["f"]],
    ];
    for (const [source, expectedBindings] of cases) {
      const file = parse(source, {
        lang: "ts",
        analyze: true,
        semanticErrors: true,
        path: "input.ts",
      });
      expect(file.program.body.map((node) => node.type)).toEqual(["TSDeclareFunction"]);
      expect(file.bindings.map((binding) => binding.name)).toEqual(expectedBindings);
      expect(file.diagnostics).toHaveLength(2);
      expect(file.diagnostics.at(-1)!.message).toBe(missingBody);
    }
  });

  test("deferred cover-initialized names reject only when owned pending remains", () => {
    for (const source of [
      "function f() { const x=1; ({a=1});",
      "function f(a={x=1}) { const x=1;",
    ]) {
      const file = parse(source, {
        lang: "ts",
        analyze: true,
        semanticErrors: true,
        path: "input.ts",
      });
      expect(file.program.body.map((node) => node.type)).toEqual(["TSDeclareFunction"]);
      expect(file.diagnostics).toHaveLength(2);
      expect(file.diagnostics.at(-1)!.message).toContain("An '=' can only follow");
    }
    for (const source of [
      "function f(){ const {a=1}=obj;",
      "function f(){ ({a=1}=obj);",
    ]) {
      const file = parse(source, {
        lang: "ts",
        analyze: true,
        semanticErrors: true,
        path: "input.ts",
      });
      expect(file.program.body.map((node) => node.type)).toEqual(["FunctionDeclaration"]);
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([missingBody]);
    }
    const prior = parse("({a=1});\nfunction f() { let x=1;", {
      lang: "ts",
      analyze: true,
      semanticErrors: true,
      path: "input.ts",
    });
    expect(prior.program.body.map((node) => node.type)).toEqual([
      "ExpressionStatement",
      "FunctionDeclaration",
    ]);
    expect(prior.bindings.map((binding) => binding.name)).toEqual(["f", "x"]);
    expect(prior.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      missingBody,
      "An '=' can only follow a property name when the containing object literal is" +
        " part of a destructuring pattern",
    ]);
  });

  test("closed-body oracle agrees on AST, scopes, bindings and semantic diagnostics", () => {
    const cases: [string, string][] = [
      [
        "function f<T>(a: T): T {\n let x=1;\n return a;",
        "function f<T>(a: T): T {\n let x=1;\n return a;\n}",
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
      expect(file.references.map((reference) => reference.name)).toEqual(
        oracle.references.map((reference) => reference.name),
      );
      expect(
        file.diagnostics
          .filter((diagnostic) => diagnostic.message !== missingBody)
          .map((diagnostic) => diagnostic.message),
      ).toEqual(oracle.diagnostics.map((diagnostic) => diagnostic.message));
      expect(print(file).code).toBe(print(oracle).code);
      expect(print(structuredClone(file.program)).code).toBe(print(oracle).code);
    }
  });

  test("nested closed bodies recover, but nested missing braces keep parent", () => {
    const innerClosed = parse("function f() {\n function g() {\n  let x=1;\n }\n", {
      lang: "ts",
      analyze: true,
      semanticErrors: true,
      path: "input.ts",
    });
    expect(innerClosed.program.body.map((node) => node.type)).toEqual(["FunctionDeclaration"]);
    expect(innerClosed.bindings.map((binding) => binding.name)).toEqual(["f", "g", "x"]);
    expect(innerClosed.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      missingBody,
    ]);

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

  test("non-program, expression, export, async and method owners stay parent", () => {
    const cases: [string, string[], string[]][] = [
      ["const f = function g() {\n let x=1;", ["VariableDeclaration"], ["f", "g"]],
      ["const f = () => {\n let x=1;", [], []],
      ["const f = x => {\n let y=1;", [], []],
      ["async function f() {\n let x=1;", ["TSDeclareFunction"], ["f"]],
      ["export function f() {\n let x=1;", ["ExportNamedDeclaration"], ["f"]],
      ["export default function f() {\n let x=1;", ["ExportDefaultDeclaration"], ["f"]],
      ["export const f = function() {\n let x=1;", ["ExportNamedDeclaration"], ["f"]],
      ["export const f = ()=> {\n let x=1;", [], []],
      ["class C { m() {\n let x=1;", [], []],
      ["const o = { m() {\n let x=1;", [], []],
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
      expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toContain(missingBody);
    }
  });

  test("escaped keyword and d.ts ambient remain parent", () => {
    const escaped = parse("functio\\u006e f() {\n let x=1;", {
      lang: "ts",
      analyze: true,
      semanticErrors: true,
      path: "input.ts",
    });
    expect(escaped.program.body.map((node) => node.type)).toEqual(["TSDeclareFunction"]);
    expect(escaped.bindings.map((binding) => binding.name)).toEqual(["f"]);
    expect(escaped.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Keywords cannot contain escape characters",
      missingBody,
    ]);

    const ambient = parse("function f() {\n let x=1;", {
      analyze: true,
      semanticErrors: true,
      path: "input.d.ts",
    });
    expect(ambient.program.body.map((node) => node.type)).toEqual(["VariableDeclaration"]);
    expect(ambient.bindings.map((binding) => binding.name)).toEqual(["x"]);
    expect(ambient.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "An implementation cannot be declared in ambient contexts",
    ]);
  });
});
