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

describe("unclosed exported function U1", () => {
  test("restores the real function and its export record before semantic analysis", () => {
    const source = `export function f() {
  const y = 1;
  return y;`;
    const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Expected '}' to close the function body, but found end of file",
    ]);
    expect(file.program.body.map((node) => node.type)).toEqual(["ExportNamedDeclaration"]);
    const exportStatement = file.program.body[0] as any;
    const fn = exportStatement.declaration;
    expect(fn.type).toBe("FunctionDeclaration");
    expect(fn.body.type).toBe("BlockStatement");
    expect(fn.body.body.map((node: any) => node.type)).toEqual(["VariableDeclaration", "ReturnStatement"]);
    expect(fn.id.name).toBe("f");

    const exportRecord = file.exports[0]!;
    const fBinding = file.bindings.find((binding) => binding.name === "f")!;
    const yBinding = file.bindings.find((binding) => binding.name === "y")!;
    expect(exportRecord.kind).toBe("named");
    expect(exportRecord.name).toBe("f");
    expect(exportRecord.local).toBe(fBinding);
    expect(file.bindingOf(fn.id)).toBe(fBinding);
    expect(fBinding.declarations).toContain(fn.id);
    expect(file.resolveExport("f")?.binding).toBe(fBinding);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["f", "y"]);
    expect(yBinding.scope.kind).toBe("functionBody");
    expect(yBinding.references).toHaveLength(1);
    expect(yBinding.references[0]!.binding).toBe(yBinding);
    expect(file.references.map((reference) => [reference.name, reference.binding?.name])).toEqual([["y", "y"]]);

    const printed = print(file).code;
    expect(printed).toBe(`${source}\n}`);
    expect(print(structuredClone(file.program)).code).toBe(printed);
    const reparsed = parse(printed, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(reparsed.diagnostics).toEqual([]);
    expect(reparsed.program.body[0]!.type).toBe("ExportNamedDeclaration");
    file.reanalyze();
    expect(file.exports[0]!.local).toBe(file.bindings.find((binding) => binding.name === "f")!);
    expect(file.references.map((reference) => [reference.name, reference.binding?.name])).toEqual([["y", "y"]]);
  });

  test("keeps independent strict-name diagnostics visible, matching only-added-brace input", () => {
    for (const [unclosedSource, closedSource] of [
      [`export function f(eval) {
  const y = 1;
  return y;`, `export function f(eval) {
  const y = 1;
  return y;
}`],
      [`export function f() {
  const eval = 1;
  return eval;`, `export function f() {
  const eval = 1;
  return eval;
}`],
    ]) {
      const file = parse(unclosedSource, { path: "input.ts", analyze: true, semanticErrors: true });
      const closed = parse(closedSource, { path: "input.ts", analyze: true, semanticErrors: true });
      expect(file.diagnostics[0]!.message).toBe("Expected '}' to close the function body, but found end of file");
      expect(file.diagnostics.slice(1).map((diagnostic) => diagnostic.message)).toEqual(
        closed.diagnostics.map((diagnostic) => diagnostic.message),
      );
      expect(file.diagnostics.length).toBe(closed.diagnostics.length + 1);
      expect(file.bindings.map((binding) => binding.name)).toEqual(closed.bindings.map((binding) => binding.name));
      expect(file.references.map((reference) => [reference.name, reference.binding?.name])).toEqual(
        closed.references.map((reference) => [reference.name, reference.binding?.name]),
      );
      expect(print(file).code).toBe(print(closed).code);
      expect((file.program.body[0] as any).declaration.type).toBe("FunctionDeclaration");
    }

    const invalidName = parse(`export function eval() {
  const y = 1;`, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(invalidName.program.body.map((node) => node.type)).toEqual(["ExportNamedDeclaration"]);
    expect((invalidName.program.body[0] as any).declaration.type).toBe("TSDeclareFunction");
    expect(invalidName.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Expected '}' to close the function body, but found end of file",
    ]);
  });
});
