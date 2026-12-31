import { describe, expect, test } from "bun:test";
import {
  b,
  parse,
  print,
  walk,
  type ClassDeclaration,
  type DecoratorOrModifier,
  type ExportDefaultDeclaration,
  type ExportNamedDeclaration,
  type MethodDefinition,
  type Node,
  type PropertyDefinition,
  type TSIndexSignature,
} from "yuku";

function labels(node: Node): string[] {
  const items = (node as { decoratorOrModifiers?: readonly DecoratorOrModifier[] }).decoratorOrModifiers ?? [];
  return items.map((item) => {
    if (item.type === "Decorator") {
      return "@" + (item.expression.type === "Identifier" ? item.expression.name : "expr");
    }
    return item.type === "Modifier" ? item.name : item.type;
  });
}

function classFrom(file: ReturnType<typeof parse>): ClassDeclaration {
  const first = file.program.body[0]!;
  if (first.type === "ExportNamedDeclaration" || first.type === "ExportDefaultDeclaration") {
    return (first as ExportNamedDeclaration | ExportDefaultDeclaration).declaration as ClassDeclaration;
  }
  return first as ClassDeclaration;
}

function prefixNodeCounts(program: Node): { Modifier: number; ExportMarker: number } {
  const counts = { Modifier: 0, ExportMarker: 0 };
  walk(program, {
    enter(node) {
      if (node.type === "Modifier" || node.type === "ExportMarker") counts[node.type]++;
    },
  });
  return counts;
}

describe("error-only decoratorOrModifiers", () => {
  test("legal class and member prefixes keep the original decorator field and no new nodes", () => {
    const file = parse("class C { @a static m() {} @b get g() {} @c accessor p = 0; }", { lang: "ts" });
    expect(file.diagnostics).toEqual([]);
    const cls = classFrom(file);
    const members = cls.body.body as [MethodDefinition, MethodDefinition, PropertyDefinition];
    expect(Object.hasOwn(cls, "decoratorOrModifiers")).toBe(false);
    for (const owner of [cls, ...members]) {
      expect(Object.hasOwn(owner, "decoratorOrModifiers")).toBe(false);
      const desc = Object.getOwnPropertyDescriptor(owner, "decorators");
      expect(desc?.get).toBeUndefined();
      expect(desc?.writable).toBe(true);
    }
    expect(labels(members[0]!)).toEqual([]);
    expect(members[0]!.decorators).toHaveLength(1);
    expect(members[2]!.decorators).toHaveLength(1);
    expect(prefixNodeCounts(file.program)).toEqual({ Modifier: 0, ExportMarker: 0 });
  });

  test("legal indexes keep flags without an empty decorator prefix", () => {
    const file = parse(
      "class C { static readonly [k: string]: number; }\ninterface I { readonly [k: string]: number; }\ntype T = { readonly [k: string]: number; };",
      { lang: "ts" },
    );
    expect(file.diagnostics).toEqual([]);
    const indexes: TSIndexSignature[] = [];
    walk(file.program, {
      enter(node) {
        if (node.type === "TSIndexSignature") indexes.push(node);
      },
    });
    expect(indexes).toHaveLength(3);
    for (const index of indexes) {
      expect(Object.hasOwn(index, "decoratorOrModifiers")).toBe(false);
      expect(Object.hasOwn(index, "decorators")).toBe(false);
    }
    expect(indexes.map((index) => [index.static, index.readonly])).toEqual([
      [true, true],
      [false, true],
      [false, true],
    ]);
    expect(prefixNodeCounts(file.program)).toEqual({ Modifier: 0, ExportMarker: 0 });
  });

  test("recovered both-sided export keeps source order through class-header words", () => {
    const source = "@a export /*gap*/ @b abstract declare class C { @d x(){} }";
    const file = parse(source, { lang: "ts", sourceType: "module", attachComments: true });
    const cls = classFrom(file);
    expect(labels(cls)).toEqual(["@a", "ExportMarker", "@b", "abstract", "declare"]);
    expect(cls.decoratorOrModifiers?.filter((item) => item.type === "Modifier").map((item) => [
      source.slice(item.start, item.end),
      item.name,
    ])).toEqual([["abstract", "abstract"], ["declare", "declare"]]);
    expect(cls.abstract).toBe(true);
    expect(cls.declare).toBe(true);
    expect(cls.decorators).toHaveLength(1);
    expect(file.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
      [
        "Decorators may not appear after 'export' or 'export default' if they also appear before 'export'",
        18,
        20,
      ],
    ]);
    expect(print(structuredClone(file.program)).code).toBe(
      "@a\nexport /*gap*/ @b\nabstract declare class C {\n  @d\n  x() {}\n}",
    );
    expect(prefixNodeCounts(file.program)).toEqual({ Modifier: 2, ExportMarker: 1 });
  });

  test("default anonymous and escaped class-header tokens keep their real spans", () => {
    const defaultFile = parse("@a @c export default @b @d abstract declare class {}", {
      lang: "ts",
      sourceType: "module",
    });
    expect(defaultFile.diagnostics).toHaveLength(1);
    expect(labels(classFrom(defaultFile))).toEqual([
      "@a", "@c", "ExportMarker", "@b", "@d", "abstract", "declare",
    ]);

    const source = "@a export /*gap*/ @b \\u0061bstract declare class C {}";
    const escaped = parse(source, { lang: "ts", sourceType: "module", attachComments: true });
    const cls = classFrom(escaped);
    expect(labels(cls)).toEqual(["@a", "ExportMarker", "@b", "abstract", "declare"]);
    const modifiers = cls.decoratorOrModifiers?.filter((item) => item.type === "Modifier") ?? [];
    expect(modifiers.map((item) => source.slice(item.start, item.end))).toEqual([
      "\\u0061bstract",
      "declare",
    ]);
    expect(print(structuredClone(escaped.program)).code).toContain("abstract declare class C");
  });

  test("cold recovery stops at the real key opener or generator marker, not inside the key", () => {
    const longComment = "/*" + "x".repeat(2048) + "*/";
    const cases: Array<[string, string[], string[]]> = [
      ["class C { async [k]; }", ["async"], []],
      ["class C { @a async [k]; }", ["@a", "async"], ["a"]],
      ["class C { async #x; }", ["async"], []],
      ["class C { async \\u0065x; }", ["async"], []],
      ["class C { async 变量; }", ["async"], []],
      [`class C { async ${longComment} [k]; }`, ["async"], []],
      [`class C { @a ${longComment} public static @b readonly f: number; }`, ["@a", "public", "static", "@b", "readonly"], ["a"]],
      ["class C { @a static @b *m() {} }", ["@a", "static", "@b"], ["a"]],
    ];
    for (const [source, expected, decorators] of cases) {
      const file = parse(source, { lang: "ts", attachComments: true, tokens: true });
      let owner: PropertyDefinition | MethodDefinition | undefined;
      walk(file.program, {
        enter(node) {
          if (!owner && (node.type === "PropertyDefinition" || node.type === "MethodDefinition") &&
              Object.hasOwn(node, "decoratorOrModifiers")) {
            owner = node;
          }
        },
      });
      expect(owner).toBeDefined();
      expect(labels(owner!)).toEqual(expected);
      expect(owner!.decorators.map((item) =>
        item.expression.type === "Identifier" ? item.expression.name : "expr",
      )).toEqual(decorators);
      expect(file.tokens!.length).toBeGreaterThan(0);
    }
  });

  test("the recovered owner decorators view is derived, and clone/JSON do not double-walk", () => {
    const file = parse("class C { @a static @b x; }", { lang: "ts" });
    const cls = classFrom(file);
    const member = cls.body.body[0] as PropertyDefinition;
    expect(labels(member)).toEqual(["@a", "static", "@b"]);
    const view = Object.getOwnPropertyDescriptor(member, "decorators");
    expect(view?.get).toBeTypeOf("function");
    expect(view?.set).toBeUndefined();
    expect(member.decorators).toHaveLength(1);

    const clone = structuredClone(file.program) as typeof file.program;
    const cloned = (clone.body[0] as ClassDeclaration).body.body[0] as PropertyDefinition;
    expect(labels(cloned)).toEqual(["@a", "static", "@b"]);
    expect(Object.getOwnPropertyDescriptor(cloned, "decorators")?.get).toBeUndefined();
    expect(cloned.decorators).toHaveLength(1);
    expect(prefixNodeCounts(clone)).toEqual(prefixNodeCounts(file.program));

    const json = JSON.parse(JSON.stringify(file.program)) as typeof file.program;
    const parsed = (json.body[0] as ClassDeclaration).body.body[0] as PropertyDefinition;
    expect(labels(parsed)).toEqual(["@a", "static", "@b"]);
    expect(Object.getOwnPropertyDescriptor(parsed, "decorators")?.get).toBeUndefined();
    expect(prefixNodeCounts(json)).toEqual(prefixNodeCounts(file.program));
  });

  test("builders keep the legal shape and opt into recovery with one prefix source", () => {
    const decorator = b.Decorator({ expression: b.Identifier({ name: "d" }) });
    const built = b.ClassDeclaration({
      id: b.Identifier({ name: "C" }),
      body: b.ClassBody({ body: [] }),
      decorators: [decorator],
    });
    expect(Object.hasOwn(built, "decoratorOrModifiers")).toBe(false);
    expect(Object.getOwnPropertyDescriptor(built, "decorators")?.get).toBeUndefined();
    expect(print(built).code).toBe("@d\nclass C {}");

    const recovered = b.PropertyDefinition({
      key: b.Identifier({ name: "x" }),
      decoratorOrModifiers: [b.Modifier({ name: "async" })],
    });
    expect(labels(recovered)).toEqual(["async"]);
    expect(Object.getOwnPropertyDescriptor(recovered, "decorators")?.get).toBeTypeOf("function");
    expect(recovered.decorators).toEqual([]);
  });
});
