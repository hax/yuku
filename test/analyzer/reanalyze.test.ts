import { describe, expect, test } from "bun:test";
import { b, parse, print, walk, type Identifier, type Node, type ParseOptions } from "yuku";
import { nodesOf } from "../ast-helpers-for-test";
import { definition, projectOf, summaryOf } from "./utils/summarize";

function unposition(root: Node): void {
  walk(root, {
    enter(node) {
      node.start = 0;
      node.end = 0;
    },
  });
}

describe("reanalyze", () => {
  test("a pass that replaces nodes resolves the new ones and drops the old", () => {
    const file = parse("let a = 1; f({ a });", { analyze: true });
    const [old] = file.rootScope.find("a")!.references;
    walk(file.program, {
      Property(node, ctx) {
        if (!node.shorthand) return;
        const name = (node.key as Identifier).name;
        ctx.replace(
          b.Property({ kind: "init", key: b.Identifier({ name }), value: b.Identifier({ name }) }),
        );
      },
    });
    file.reanalyze();

    const [property] = nodesOf(file.program, "Property");
    const value = property!.value as Identifier;
    expect(file.referenceOf(value)?.binding).toBe(file.rootScope.find("a"));
    const references = file.rootScope.find("a")!.references;
    expect(references.map((reference) => reference.node)).toEqual([value]);
    expect(file.referenceOf(old!.node)).toBeNull();
    expect(print(file).code).toBe("let a = 1;\nf({ a: a });");
  });

  test("a tree without positions analyzes as its source does", () => {
    const source = [
      "let x = 1, v = 2;",
      "function f<T extends typeof x>(x: number, y: typeof x, z: typeof v): T { var v; return z; }",
      "type A<T> = T extends [infer U, infer V] ? U | V : T;",
      "class C<T> { static s: T; m(): T { return this.m(); } }",
    ].join("\n");
    const file = parse(source, { analyze: true, path: "input.ts" });
    const expected = summaryOf(file);
    unposition(file.program);
    file.reanalyze();
    expect(summaryOf(file)).toBe(expected);
  });

  test("recovery parameter modifiers survive reanalysis without becoming members", () => {
    const file = parse("function f(private x: number) {}", {
      path: "input.ts",
      analyze: true,
    });
    const param = (file.program.body[0] as any).params[0];
    expect(param.recoveryModifiers.map((modifier: any) => modifier.name)).toEqual(["private"]);
    expect(file.bindings.map((binding) => binding.name)).toEqual(["f", "x"]);
    expect(file.references).toHaveLength(0);

    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual(["f", "x"]);
    expect(file.references).toHaveLength(0);
    expect(print(file).code).toBe("function f(private x: number) {}");
  });

  test("renaming the model's nodes renames the printed code", () => {
    const file = parse("let a = 1; { let a = 2; a++; } a;", { analyze: true });
    const inner = file.scopes[1]!.find("a")!;
    file.program.body.push(b.ExpressionStatement({ expression: b.Identifier({ name: "a" }) }));
    file.reanalyze();
    const outer = file.rootScope.find("a")!;
    for (const node of [...outer.declarations, ...outer.references.map((r) => r.node)]) {
      (node as Identifier).name = "b";
    }
    expect(inner.references).toHaveLength(1);
    expect(print(file).code).toBe("let b = 1;\n{\n  let a = 2;\n  a++;\n}\nb;\nb;");
  });

  test("a tree outside the AST shapes throws and keeps the model", () => {
    const file = parse("let a = 1;", { analyze: true });
    file.program.body.push({ type: "Nope", start: 0, end: 0 } as never);
    expect(() => file.reanalyze()).toThrow("Nope is not a node");
    expect(file.bindings.map((binding) => binding.name)).toEqual(["a"]);
  });

  test("a private name in a namespace path declares nothing", () => {
    const file = parse("namespace A.B {}", { lang: "ts", analyze: true });
    const [path] = nodesOf(file.program, "TSQualifiedName");
    path!.right = b.PrivateIdentifier({ name: "B" });
    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual(["A"]);
  });

  test("a file of a project relinks the project", () => {
    const project = projectOf({
      "a.ts": `export const value = 1;`,
      "b.ts": `import { value } from "./a.ts"; value;`,
    });
    expect(definition(project, "b.ts", "value")).toBe("a.ts:value");
    const file = project.files.get("a.ts")!;
    (file.bindings[0]!.declarations[0] as Identifier).name = "renamed";
    file.reanalyze();
    expect(definition(project, "b.ts", "value")).toBe("(none)");
    expect(project.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Module './a.ts' has no exported member 'value'",
    ]);
  });

  test("a public function parameter recovers alongside arrow missing types, defaults and a private enum key", () => {
    const source = `function outer(public value: number) {
  const missingType = (a:) => a;
  const missingDefault = (b: number = ) => b;
  return value;
}
enum E { #p = 1 }
const after = 1;`;
    const options: ParseOptions = { lang: "ts", analyze: true, semanticErrors: true, path: "input.ts" };
    const file = parse(source, options);
    expect(file.diagnostics.map((diagnostic) => [diagnostic.message, diagnostic.start, diagnostic.end])).toEqual([
      ["A parameter property is only allowed in a constructor implementation", 15, 35],
      ["Expected a type, but found ')'", 64, 65],
      ["Expected an expression, but found ')'", 110, 111],
      ["An enum member cannot be named with a private identifier.", 145, 147],
    ]);

    const fn = file.program.body[0] as any;
    expect(fn.type).toBe("FunctionDeclaration");
    expect(fn.params).toHaveLength(1);
    const param = fn.params[0];
    expect(param.type).toBe("Identifier");
    expect(param.name).toBe("value");
    expect(param.typeAnnotation.type).toBe("TSTypeAnnotation");
    expect(param.recoveryModifiers).toEqual([{ name: "public", start: 15, end: 21 }]);
    expect(param.type).not.toBe("TSParameterProperty");

    const missingType = fn.body.body[0].declarations[0].init;
    expect(missingType.type).toBe("ArrowFunctionExpression");
    expect(missingType.params[0].typeAnnotation.type).toBe("TSTypeAnnotation");
    expect(missingType.params[0].typeAnnotation.typeAnnotation.type).toBe("TSTypeReference");
    const missingDefault = fn.body.body[1].declarations[0].init;
    expect(missingDefault.type).toBe("ArrowFunctionExpression");
    expect(missingDefault.params[0].type).toBe("AssignmentPattern");
    expect(missingDefault.params[0].right.start).toBe(missingDefault.params[0].right.end);

    const enumNode = file.program.body[1] as any;
    expect(enumNode.type).toBe("TSEnumDeclaration");
    expect(enumNode.body.members[0].id).toMatchObject({
      type: "PrivateIdentifier",
      name: "p",
      start: 145,
      end: 147,
    });
    expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual([
      ["outer", "module"],
      ["value", "function"],
      ["missingType", "functionBody"],
      ["a", "function"],
      ["missingDefault", "functionBody"],
      ["b", "function"],
      ["E", "module"],
      ["after", "module"],
    ]);
    expect(file.bindings.some((binding) => binding.name === "public" || binding.name === "p")).toBe(false);
    expect(file.references.map((reference) => [reference.name, reference.binding?.name ?? null])).toEqual([
      ["a", "a"],
      ["b", "b"],
      ["value", "value"],
    ]);
    expect(print(file).code).toBe(`function outer(public value: number) {
  const missingType = (a: ) => a;
  const missingDefault = (b: number = ) => b;
  return value;
}
enum E {
  #p = 1
}
const after = 1;`);

    const start = source.indexOf("public");
    const blanked = source.slice(0, start) + " ".repeat(6) + source.slice(start + 6);
    const control = parse(blanked, options);
    const withoutRecovery = (value: unknown): unknown => {
      if (Array.isArray(value)) return value.map(withoutRecovery);
      if (value === null || typeof value !== "object") return value;
      return Object.fromEntries(
        Object.entries(value)
          .filter(([key]) => key !== "recoveryModifiers")
          .map(([key, child]) => [key, withoutRecovery(child)]),
      );
    };
    expect(withoutRecovery(file.program)).toEqual(control.program);
    expect(
      file.diagnostics.slice(1).map((diagnostic) => [diagnostic.message, diagnostic.start, diagnostic.end]),
    ).toEqual(control.diagnostics.map((diagnostic) => [diagnostic.message, diagnostic.start, diagnostic.end]));
    expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual(
      control.bindings.map((binding) => [binding.name, binding.scope.kind]),
    );
    expect(file.references.map((reference) => reference.name)).toEqual(
      control.references.map((reference) => reference.name),
    );
    expect(control.diagnostics.map((diagnostic) => [diagnostic.message, diagnostic.start, diagnostic.end])).toEqual([
      ["Expected a type, but found ')'", 64, 65],
      ["Expected an expression, but found ')'", 110, 111],
      ["An enum member cannot be named with a private identifier.", 145, 147],
    ]);

    const deleted = source.slice(0, start) + source.slice(start + 6);
    const deletedControl = parse(deleted, options);
    const withoutRecoveryAndSpans = (value: unknown): unknown => {
      if (Array.isArray(value)) return value.map(withoutRecoveryAndSpans);
      if (value === null || typeof value !== "object") return value;
      return Object.fromEntries(
        Object.entries(value)
          .filter(([key]) => key !== "recoveryModifiers" && key !== "start" && key !== "end")
          .map(([key, child]) => [key, withoutRecoveryAndSpans(child)]),
      );
    };
    expect(withoutRecoveryAndSpans(file.program)).toEqual(withoutRecoveryAndSpans(deletedControl.program));
    expect(file.diagnostics.slice(1).map((diagnostic) => diagnostic.message)).toEqual(
      deletedControl.diagnostics.map((diagnostic) => diagnostic.message),
    );
    expect(file.bindings.map((binding) => binding.name)).toEqual(
      deletedControl.bindings.map((binding) => binding.name),
    );

    file.reanalyze();
    expect(file.bindings.map((binding) => [binding.name, binding.scope.kind])).toEqual([
      ["outer", "module"],
      ["value", "function"],
      ["missingType", "functionBody"],
      ["a", "function"],
      ["missingDefault", "functionBody"],
      ["b", "function"],
      ["E", "module"],
      ["after", "module"],
    ]);
    expect((file.program.body[0] as any).params[0].recoveryModifiers).toEqual([
      { name: "public", start: 15, end: 21 },
    ]);
  });
});
