import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import {
  b,
  parse,
  print,
  walk,
  type AccessorProperty,
  type ClassDeclaration,
  type Decorator,
  type ExportDefaultDeclaration,
  type ExportNamedDeclaration,
  type Identifier,
  type MethodDefinition,
  type Node,
  type PropertyDefinition,
  type TSIndexSignature,
} from "yuku";

function labels(node: Node): string[] {
  const items =
    (node as unknown as { decoratorOrModifiers?: readonly { type: string; name?: string; expression?: Node }[] })
      .decoratorOrModifiers ?? [];
  return items.map((item) => {
    if (item.type === "Decorator") {
      const expression = item.expression;
      return "@" + (expression?.type === "Identifier" ? (expression as Identifier).name : "expr");
    }
    if (item.type === "Modifier") return item.name ?? "";
    return item.type;
  });
}

function classOf(source: string, sourceType: "script" | "module" = "module") {
  const file = parse(source, { lang: "ts", sourceType, attachComments: true });
  const first = file.program.body[0]!;
  const cls = (first.type === "ExportNamedDeclaration" || first.type === "ExportDefaultDeclaration"
    ? (first as ExportNamedDeclaration | ExportDefaultDeclaration).declaration
    : first) as ClassDeclaration;
  return { file, cls };
}

function withoutSpans(node: Node): unknown {
  return JSON.parse(
    JSON.stringify(node, (key, value) => (key === "start" || key === "end" ? undefined : value)),
  );
}

function diagnosticKind(message: string): string {
  return message.split(", but found ")[0]!;
}

// Compile-time acceptance: both the property and the returned array are readonly.
// Decorator expressions themselves stay ordinary mutable nodes.
function readonlyDecoratorContainersAreTypeErrors(
  cls: ClassDeclaration,
  method: MethodDefinition,
  field: PropertyDefinition,
  index: TSIndexSignature,
) {
  // @ts-expect-error decorators is a readonly property
  cls.decorators = [];
  // @ts-expect-error a readonly array has no push
  cls.decorators.push();
  // @ts-expect-error a readonly array cannot be indexed for assignment
  cls.decorators[0] = cls.decorators[0]!;

  // @ts-expect-error decorators is a readonly property
  method.decorators = [];
  // @ts-expect-error a readonly array has no splice
  method.decorators.splice(0, 1);

  // @ts-expect-error decorators is a readonly property
  field.decorators = [];
  // @ts-expect-error a readonly array cannot be indexed for assignment
  field.decorators[0] = field.decorators[0]!;

  // @ts-expect-error decorators is a readonly property
  index.decorators = [];
  // @ts-expect-error a readonly array has no push
  index.decorators.push();
  // @ts-expect-error a readonly array cannot be indexed for assignment
  index.decorators[0] = index.decorators[0]!;
}
void readonlyDecoratorContainersAreTypeErrors;

describe("decoratorOrModifiers", () => {
  test("keeps decorators and modifier words in source order for classes and members", () => {
    const { file, cls } = classOf(
      "class C { @a public static readonly x: number = 1; @b async m() {} @c get g() { return 1; } @d accessor p = 0; }",
    );
    expect(file.diagnostics).toEqual([]);
    const [field, method, getter, accessor] = cls.body.body as [
      PropertyDefinition,
      MethodDefinition,
      MethodDefinition,
      AccessorProperty,
    ];
    expect(labels(field)).toEqual(["@a", "public", "static", "readonly"]);
    expect(labels(method)).toEqual(["@b", "async"]);
    expect(labels(getter)).toEqual(["@c", "get"]);
    expect(labels(accessor)).toEqual(["@d", "accessor"]);
    expect(field.decorators).toEqual([field.decoratorOrModifiers[0] as Decorator]);
    expect(method.decorators).toEqual([method.decoratorOrModifiers[0] as Decorator]);
    expect(method.value.async).toBe(true);
    expect(getter.kind).toBe("get");
    expect(accessor.type).toBe("AccessorProperty");
  });

  test("prints a legal modifier prefix in source order instead of the old canonical order", () => {
    const { file, cls } = classOf("class C { readonly static public x: number; }");
    expect(file.diagnostics).toEqual([]);
    expect(labels(cls.body.body[0] as PropertyDefinition)).toEqual(["readonly", "static", "public"]);
    expect(print(file.program).code).toBe("class C {\n  readonly static public x: number;\n}");
  });

  test("records class declaration modifiers consumed before the class keyword", () => {
    const cases = [
      ["abstract class C {}", "module", ["abstract"], true, false],
      ["abstract class C {}", "script", ["abstract"], true, false],
      ["declare class C {}", "module", ["declare"], false, true],
      ["declare abstract class C {}", "module", ["declare", "abstract"], true, true],
      ["abstract declare class C {}", "script", ["abstract", "declare"], true, true],
      ["export abstract class C {}", "module", ["abstract"], true, false],
      ["export default abstract class C {}", "module", ["abstract"], true, false],
      ["@d abstract class C {}", "module", ["@d", "abstract"], true, false],
    ] as const;
    for (const [source, sourceType, expected, isAbstract, isDeclare] of cases) {
      const { file, cls } = classOf(source, sourceType);
      expect(file.diagnostics).toEqual([]);
      expect(labels(cls)).toEqual([...expected]);
      expect(cls.abstract ?? false).toBe(isAbstract);
      expect(cls.declare ?? false).toBe(isDeclare);
      for (const item of cls.decoratorOrModifiers) {
        if (item.type !== "Modifier") continue;
        const start = source.indexOf(item.name);
        expect([item.start, item.end]).toEqual([start, start + item.name.length]);
      }
    }
  });

  test("does not attach TS declaration modifiers to non-class declarations or after a line break", () => {
    for (const source of [
      "declare function f(): void;",
      "declare interface I {}",
      "declare const x: number;",
      "abstract\nclass C {}",
      "declare\nclass C {}",
    ]) {
      const file = parse(source, { lang: "ts" });
      let modifiers = 0;
      walk(file.program, {
        enter(node) {
          if (node.type === "Modifier") modifiers++;
        },
      });
      expect(modifiers).toBe(0);
    }
  });

  test("keeps class modifier spans through comments, escapes and source order", () => {
    const commented = classOf("declare /*c*/ abstract class C {}", "module");
    expect(commented.file.diagnostics).toEqual([]);
    expect(labels(commented.cls)).toEqual(["declare", "abstract"]);
    expect(commented.cls.decoratorOrModifiers.map((item) => [item.start, item.end])).toEqual([
      [0, 7],
      [14, 22],
    ]);
    expect(commented.file.comments).toHaveLength(1);

    const escaped = classOf("decl\\u0061re class C {}", "module");
    expect(escaped.file.diagnostics.map((d) => d.message)).toEqual([
      "Keywords cannot contain escape characters",
    ]);
    expect(labels(escaped.cls)).toEqual(["declare"]);
    expect(escaped.cls.decoratorOrModifiers.map((item) => [item.start, item.end])).toEqual([[0, 12]]);
  });

  test("keeps class prefix order editable and the old boolean flags authoritative", () => {
    const { file, cls } = classOf("abstract declare class C {}");
    expect(labels(cls)).toEqual(["abstract", "declare"]);
    expect(print(file.program).code).toBe("abstract declare class C {}");

    const reordered = structuredClone(file.program) as typeof file.program;
    const reorderedClass = reordered.body[0] as ClassDeclaration;
    const [first, second] = reorderedClass.decoratorOrModifiers;
    reorderedClass.decoratorOrModifiers[0] = second!;
    reorderedClass.decoratorOrModifiers[1] = first!;
    expect(print(reordered).code).toBe("declare abstract class C {}");

    const noAbstract = structuredClone(file.program) as typeof file.program;
    (noAbstract.body[0] as ClassDeclaration).abstract = false;
    expect(print(noAbstract).code).toBe("declare class C {}");

    const noDeclare = structuredClone(file.program) as typeof file.program;
    (noDeclare.body[0] as ClassDeclaration).declare = false;
    expect(print(noDeclare).code).toBe("abstract class C {}");

    const exported = classOf("export declare class C {}", "module");
    expect((exported.file.program.body[0] as ExportNamedDeclaration).exportKind).toBe("type");
    expect(exported.cls.declare).toBe(true);
  });

  test("decorators is a live leading-prefix view and becomes a snapshot after structuredClone", () => {
    const { file, cls } = classOf("class C { @a static @b x; }");
    const member = cls.body.body[0] as PropertyDefinition;
    expect(labels(member)).toEqual(["@a", "static", "@b"]);
    expect(member.decorators).toEqual([member.decoratorOrModifiers[0] as Decorator]);
    expect(Object.getOwnPropertyDescriptor(member, "decorators")?.get).toBeTypeOf("function");

    const clone = structuredClone(file.program) as typeof file.program;
    const cloned = (clone.body[0] as ClassDeclaration).body.body[0] as PropertyDefinition;
    expect(cloned.decorators).toEqual([cloned.decoratorOrModifiers[0] as Decorator]);
    expect(Object.getOwnPropertyDescriptor(cloned, "decorators")?.get).toBeUndefined();
  });

  test("builder nodes expose the same derived decorators view and track in-place prefix changes", () => {
    const { cls } = classOf("class C { @a static x; }");
    const parsed = cls.body.body[0] as PropertyDefinition;
    const shared = parsed.decoratorOrModifiers;
    const built = b.PropertyDefinition({
      key: b.Identifier({ name: "x" }),
      decoratorOrModifiers: shared,
    });
    expect(built.decorators).toEqual(parsed.decorators);
    expect(parsed.decorators).toHaveLength(1);
    expect(Object.getOwnPropertyDescriptor(built, "decorators")?.get).toBeTypeOf("function");
    const clonedBuilt = structuredClone(built) as typeof built;
    expect(clonedBuilt.decorators).toEqual(built.decorators);
    expect(Object.getOwnPropertyDescriptor(clonedBuilt, "decorators")?.get).toBeUndefined();

    const extra = b.Decorator({ expression: b.Identifier({ name: "z" }) });
    shared.push(extra);
    expect(built.decorators).toEqual(parsed.decorators);
    expect(labels(built)).toEqual(["@a", "static", "@z"]);

    shared.unshift(b.Modifier({ name: "public" }));
    expect(built.decorators).toEqual([]);
    expect(built.decorators).toEqual(parsed.decorators);
    expect(labels(built)).toEqual(["public", "@a", "static", "@z"]);

    const fresh = b.ClassDeclaration({
      id: b.Identifier({ name: "C" }),
      body: b.ClassBody({ body: [] }),
      decoratorOrModifiers: [extra],
    });
    expect(labels(fresh)).toEqual(["@z"]);
    expect(fresh.decorators).toEqual([extra]);
    fresh.decoratorOrModifiers.unshift(b.Modifier({ name: "abstract" }));
    expect(fresh.decorators).toEqual([]);

    const indexFile = parse("class C { [k:string]: number }", { lang: "ts" });
    const index = (indexFile.program.body[0] as ClassDeclaration).body.body[0] as TSIndexSignature;
    const builtIndex = b.TSIndexSignature({
      parameters: index.parameters,
      typeAnnotation: index.typeAnnotation,
      decoratorOrModifiers: [extra],
    });
    expect(labels(builtIndex)).toEqual(["@z"]);
    expect(builtIndex.decorators).toEqual([extra]);
    builtIndex.decoratorOrModifiers.push(b.Modifier({ name: "readonly" }));
    expect(builtIndex.decorators).toEqual([extra]);
    expect(labels(builtIndex)).toEqual(["@z", "readonly"]);
  });

  test("prints an unedited invalid prefix from its ordered array and keeps the original diagnostic", () => {
    const { file, cls } = classOf("class C { @a static @b static m() {} }");
    const member = cls.body.body[0] as MethodDefinition;
    expect(labels(member)).toEqual(["@a", "static", "@b", "static"]);
    expect(member.decorators).toHaveLength(1);
    expect(file.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
      ["Expected ';' after the class field, but found '@'", 20, 21],
    ]);
    const code = print(structuredClone(file.program)).code;
    expect(code).toBe("class C {\n  @a\n  static @b\n  static m() {}\n}");
    expect(code.indexOf("@a")).toBeLessThan(code.indexOf("static"));
    expect(code.indexOf("@b")).toBeLessThan(code.lastIndexOf("static"));
  });

  test("keeps async as a written word on an ordinary field without giving it async semantics", () => {
    const { file, cls } = classOf("class C { async x; y; }");
    const [field, tail] = cls.body.body as [PropertyDefinition, PropertyDefinition];
    expect(labels(field)).toEqual(["async"]);
    expect(field.value).toBeNull();
    expect(tail.key.type === "Identifier" && tail.key.name).toBe("y");
    expect(file.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
      ["Expected '(' to start the method parameters, but found ';'", 17, 18],
    ]);
    expect(print(structuredClone(file.program)).code).toBe("class C {\n  async x;\n  y;\n}");
  });

  test("keeps duplicate and misplaced modifier occurrences from the source", () => {
    const cases: [string, string[], number[]][] = [
      ["class C { async async x; }", ["async", "async"], [22, 23]],
      ["class C { static static x; }", ["static", "static"], [24, 25]],
      ["class C { public @a readonly @b x: number; }", ["public", "@a", "readonly", "@b"], [17, 18]],
    ];
    for (const [source, expected, span] of cases) {
      const { file, cls } = classOf(source);
      expect(labels(cls.body.body[0]!)).toEqual(expected);
      expect([file.diagnostics[0]!.start, file.diagnostics[0]!.end]).toEqual(span);
      const code = print(structuredClone(file.program)).code;
      for (const part of expected) {
        if (!part.startsWith("@")) expect(code).toContain(part);
        else expect(code).toContain(part);
      }
    }
  });

  test("uses intervening trivia to keep legal owner boundaries", () => {
    const { file, cls } = classOf(
      "class C { static\n@a m() {} static /*x\n*/ @b n() {} readonly\nq; get\n*gen() { yield 1; } static\n{} tail() {} }",
    );
    expect(file.diagnostics).toEqual([]);
    const body = cls.body.body;
    expect(body.map((n) => n.type)).toEqual([
      "PropertyDefinition",
      "MethodDefinition",
      "PropertyDefinition",
      "MethodDefinition",
      "PropertyDefinition",
      "PropertyDefinition",
      "PropertyDefinition",
      "MethodDefinition",
      "StaticBlock",
      "MethodDefinition",
    ]);
    expect(labels(body[0]!)).toEqual([]);
    expect(labels(body[1]!)).toEqual(["@a"]);
    expect(labels(body[2]!)).toEqual([]);
    expect(labels(body[3]!)).toEqual(["@b"]);
    expect(labels(body[4]!)).toEqual([]);
    expect(labels(body[5]!)).toEqual([]);
    expect(labels(body[6]!)).toEqual([]);
    expect(labels(body[7]!)).toEqual([]);
    expect((body[7] as MethodDefinition).value.generator).toBe(true);
    expect(labels(body[9]!)).toEqual([]);
  });

  test("keeps the old key-and-ASI members when a conflicting modifier word is followed by a line break", () => {
    const cases = [
      {
        source: "class C{static static\nx=1;}",
        firstType: "PropertyDefinition",
        firstLabels: ["static"],
        firstStatic: true,
        secondType: "PropertyDefinition",
      },
      {
        source: "class C{static static /*\n*/ work(){}}",
        firstType: "PropertyDefinition",
        firstLabels: ["static"],
        firstStatic: true,
        secondType: "MethodDefinition",
      },
      {
        source: "class C{static static\n[x:string]:number}",
        firstType: "PropertyDefinition",
        firstLabels: ["static"],
        firstStatic: true,
        secondType: "TSIndexSignature",
      },
      {
        source: "class C{static static\n[x](){}}",
        firstType: "PropertyDefinition",
        firstLabels: ["static"],
        firstStatic: true,
        secondType: "MethodDefinition",
      },
      {
        source: "class C{accessor static\nx=1;}",
        firstType: "AccessorProperty",
        firstLabels: ["accessor"],
        firstStatic: false,
        secondType: "PropertyDefinition",
      },
      {
        source: "class C{accessor get\nwork(){}}",
        firstType: "AccessorProperty",
        firstLabels: ["accessor"],
        firstStatic: false,
        secondType: "MethodDefinition",
      },
    ] as const;
    for (const item of cases) {
      const file = parse(item.source, { lang: "ts" });
      expect(file.diagnostics).toEqual([]);
      const cls = file.program.body[0] as ClassDeclaration;
      const body = cls.body.body;
      expect(body.map((m) => m.type)).toEqual([item.firstType, item.secondType]);
      expect(labels(body[0]!)).toEqual([...item.firstLabels]);
      expect(labels(body[1]!)).toEqual([]);
      expect((body[0] as { static?: boolean }).static).toBe(item.firstStatic);
      expect((body[1] as { static?: boolean }).static ?? false).toBe(false);
    }
  });

  test("index signatures keep their real modifier and decorator prefix in source order", () => {
    const cases = [
      {
        source: "class C{static [k:string]:number}",
        prefix: ["static"],
        static: true,
        readonly: false,
        decorators: 0,
        diagnostics: [],
      },
      {
        source: "class C{readonly [k:string]:number}",
        prefix: ["readonly"],
        static: false,
        readonly: true,
        decorators: 0,
        diagnostics: [],
      },
      {
        source: "class C{static readonly [k:string]:number}",
        prefix: ["static", "readonly"],
        static: true,
        readonly: true,
        decorators: 0,
        diagnostics: [],
      },
      {
        source: "class C{readonly static [k:string]:number}",
        prefix: ["readonly", "static"],
        static: true,
        readonly: true,
        decorators: 0,
        diagnostics: [],
      },
      {
        source: "class C{public static readonly [k:string]:number}",
        prefix: ["public", "static", "readonly"],
        static: true,
        readonly: true,
        decorators: 0,
        diagnostics: [],
      },
      {
        source: "class C{@a static [k:string]:number}",
        prefix: ["@a", "static"],
        static: true,
        readonly: false,
        decorators: 1,
        diagnostics: ["Decorators cannot be applied to index signatures"],
      },
      {
        source: "class C{static @a [k:string]:number}",
        prefix: ["static", "@a"],
        static: true,
        readonly: false,
        decorators: 0,
        diagnostics: [
          "Expected ';' after the class field, but found '@'",
          "Decorators cannot be applied to index signatures",
        ],
      },
      {
        source: "class C{@a static @b [k:string]:number}",
        prefix: ["@a", "static", "@b"],
        static: true,
        readonly: false,
        decorators: 1,
        diagnostics: [
          "Expected ';' after the class field, but found '@'",
          "Decorators cannot be applied to index signatures",
        ],
      },
    ] as const;
    for (const item of cases) {
      const file = parse(item.source, { lang: "ts" });
      const cls = file.program.body[0] as ClassDeclaration;
      const signature = cls.body.body[0] as TSIndexSignature;
      expect(signature.type).toBe("TSIndexSignature");
      expect(labels(signature)).toEqual([...item.prefix]);
      expect(signature.decorators).toHaveLength(item.decorators);
      expect(signature.static).toBe(item.static);
      expect(signature.readonly).toBe(item.readonly);
      expect(file.diagnostics.map((d) => d.message)).toEqual([...item.diagnostics]);
    }

    const publicFile = parse("class C{public static readonly [k:string]:number}", {
      lang: "ts",
    });
    const publicSignature = (publicFile.program.body[0] as ClassDeclaration).body.body[0] as TSIndexSignature;
    publicSignature.static = false;
    expect(print(publicFile.program).code).toContain("public readonly [k: string]: number;");
  });

  test("interface and type-literal index signatures carry the shared prefix field", () => {
    const interfaceFile = parse(
      "interface I { readonly [k:string]:number; [k:string]:number; }",
      { lang: "ts" },
    );
    expect(interfaceFile.diagnostics).toEqual([]);
    const interfacePublic = interfaceFile.program.body[0] as {
      body: { body: TSIndexSignature[] };
    };
    expect(labels(interfacePublic.body.body[0]!)).toEqual(["readonly"]);
    expect(labels(interfacePublic.body.body[1]!)).toEqual([]);
    expect(interfacePublic.body.body.map((s) => [s.static, s.readonly])).toEqual([
      [false, true],
      [false, false],
    ]);

    const typeFile = parse(
      "type T = { readonly [k:string]:number; [k:string]:number };",
      { lang: "ts" },
    );
    expect(typeFile.diagnostics).toEqual([]);
    const signatures: TSIndexSignature[] = [];
    walk(typeFile.program, {
      enter(node) {
        if (node.type === "TSIndexSignature") signatures.push(node as TSIndexSignature);
      },
    });
    expect(signatures.map(labels)).toEqual([["readonly"], []]);
    expect(signatures.map((s) => [s.static, s.readonly])).toEqual([
      [false, true],
      [false, false],
    ]);
  });

  test("existing static and readonly newline boundaries around index signatures stay unchanged", () => {
    const staticIndex = parse("class C{static\n[n:number]:number}", { lang: "ts" });
    expect(staticIndex.diagnostics).toEqual([]);
    const staticBody = (staticIndex.program.body[0] as ClassDeclaration).body.body;
    expect(staticBody.map((m) => m.type)).toEqual(["TSIndexSignature"]);
    expect(labels(staticBody[0]!)).toEqual(["static"]);
    expect((staticBody[0] as TSIndexSignature).static).toBe(true);

    const classSplit = parse("class C{readonly\n[s:string]:number}", { lang: "ts" });
    expect(classSplit.diagnostics).toEqual([]);
    const classBody = (classSplit.program.body[0] as ClassDeclaration).body.body;
    expect(classBody.map((m) => m.type)).toEqual(["PropertyDefinition", "TSIndexSignature"]);
    expect(labels(classBody[0]!)).toEqual([]);
    expect(labels(classBody[1]!)).toEqual([]);
    expect((classBody[0] as PropertyDefinition).static).toBe(false);
    expect((classBody[1] as TSIndexSignature).readonly).toBe(false);

    const interfaceSplit = parse("interface I{readonly\n[s:string]:number}", {
      lang: "ts",
    });
    expect(interfaceSplit.diagnostics).toEqual([]);
    const interfacePublic = interfaceSplit.program.body[0] as {
      body: { body: { type: string }[] };
    };
    expect(interfacePublic.body.body.map((m) => m.type)).toEqual([
      "TSPropertySignature",
      "TSIndexSignature",
    ]);
  });

  test("StaticBlock stays outside the prefix-owning owners", () => {
    const decoratedBlock = parse("class C{@a static {}}", { lang: "ts" });
    expect(decoratedBlock.diagnostics.map((d) => d.message)).toEqual([
      "Decorators cannot be applied to static blocks",
    ]);
    const block = (decoratedBlock.program.body[0] as ClassDeclaration).body.body[0]!;
    expect(block.type).toBe("StaticBlock");
    expect("decoratorOrModifiers" in block).toBe(false);

    const escapedBlock = parse("class C{@a st\\u0061tic {}}", { lang: "ts" });
    expect(escapedBlock.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
      ["Decorators cannot be applied to static blocks", 8, 10],
      ["Keywords cannot contain escape characters", 11, 22],
    ]);
    const escaped = (escapedBlock.program.body[0] as ClassDeclaration).body.body[0]!;
    expect(escaped.type).toBe("StaticBlock");
    expect("decoratorOrModifiers" in escaped).toBe(false);

    for (const source of [
      "class C{static @a {}}",
      "class C{static @a static {}}",
      "class C{static @a x {}}",
    ]) {
      const file = parse(source, { lang: "ts" });
      expect(file.diagnostics.map((d) => d.message)).toEqual([
        "Expected ';' after the class field, but found '@'",
      ]);
      expect(file.program.body).toEqual([]);
    }
  });

  test("keeps the old async failure when the next token opens a block-like context", () => {
    const cases = [
      ["class C{async static {}}", 21],
      ["class C{async x {}}", 16],
    ] as const;
    for (const [source, start] of cases) {
      const file = parse(source, { lang: "ts" });
      expect(file.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
        ["Expected '(' to start the method parameters, but found '{'", start, start + 1],
      ]);
      expect(file.program.body).toEqual([]);
    }
  });

  test("describes a decorated export inside the class list while the outer wrapper prints it once", () => {
    const source = "@a @c export /*x*/ default @b @d class {}";
    const file = parse(source, { lang: "ts", sourceType: "module", attachComments: true });
    const outer = file.program.body[0] as ExportDefaultDeclaration;
    const cls = outer.declaration as ClassDeclaration;
    expect(outer.type).toBe("ExportDefaultDeclaration");
    expect(labels(cls)).toEqual(["@a", "@c", "ExportMarker", "@b", "@d"]);
    expect(cls.decorators).toHaveLength(2);
    expect(file.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
      [
        "Decorators may not appear after 'export' or 'export default' if they also appear before 'export'",
        27,
        29,
      ],
    ]);
    const code = print(structuredClone(file.program)).code;
    expect(code).toBe("@a\n@c\nexport default /*x*/ @b\n@d\nclass {}");
    expect(code.match(/\bexport\b/g)).toHaveLength(1);
  });

  test("legal exports put the marker only after a leading decorator and print no duplicate export", () => {
    for (const source of [
      "@a @c export class C {}",
      "@a @c export default class {}",
      "export @a @c class C {}",
      "export default @a @c class {}",
    ]) {
      const file = parse(source, { lang: "ts", sourceType: "module" });
      expect(file.diagnostics).toEqual([]);
      const outer = file.program.body[0] as ExportNamedDeclaration | ExportDefaultDeclaration;
      const cls = outer.declaration as ClassDeclaration;
      const names = labels(cls);
      expect(names.filter((x) => x === "ExportMarker")).toHaveLength(
        source.startsWith("@") ? 1 : 0,
      );
      expect(names.filter((x) => x.startsWith("@"))).toHaveLength(2);
      expect(print(structuredClone(file.program)).code.match(/\bexport\b/g)).toHaveLength(1);
    }
  });

  test("legal boolean/enum edits filter or synthesize modifiers and survive clone and JSON", () => {
    const original = "class C { @a static readonly x: number; }";
    const file = parse(original, { lang: "ts" });
    const clone = structuredClone(file.program) as typeof file.program;
    const cloned = (clone.body[0] as ClassDeclaration).body.body[0] as PropertyDefinition;
    cloned.static = false;
    expect(print(clone).code).toBe("class C {\n  @a\n  readonly x: number;\n}");
    cloned.static = true;
    cloned.readonly = false;
    cloned.override = true;
    expect(print(clone).code).toContain("static override");

    const added = structuredClone(file.program) as typeof file.program;
    const target = (added.body[0] as ClassDeclaration).body.body[0] as PropertyDefinition;
    target.static = false;
    target.readonly = false;
    target.accessibility = "private";
    target.readonly = true;
    expect(print(added).code).toContain("private readonly x");
    expect(print(JSON.parse(JSON.stringify(file.program))).code).toBe(print(file.program).code);

    const reordered = structuredClone(file.program) as typeof file.program;
    const items = ((reordered.body[0] as ClassDeclaration).body.body[0] as PropertyDefinition)
      .decoratorOrModifiers;
    items.splice(1, 2, items[2]!, items[1]!);
    expect(print(reordered).code).toContain("readonly static");
  });

  test("reanalyze accepts both surviving and synthesized modifier words", () => {
    const file = parse("class C { static x; m() {} }", { lang: "ts", analyze: true });
    const cls = file.program.body[0] as ClassDeclaration;
    (cls.body.body[0] as PropertyDefinition).static = false;
    (cls.body.body[1] as MethodDefinition).override = true;
    file.reanalyze();
    expect(print(file.program).code).toContain("override m()");
    expect(print(file.program).code).not.toContain("static x");
  });

  test("legacy builders and decorators-only hand-built nodes still print", () => {
    const decorator = b.Decorator({ expression: b.Identifier({ name: "d" }) });
    const built = b.ClassDeclaration({
      id: b.Identifier({ name: "C" }),
      body: b.ClassBody({ body: [] }),
      decorators: [decorator],
    });
    expect(built.decoratorOrModifiers).toHaveLength(1);
    expect(built.decorators).toEqual([decorator]);
    expect(print(built).code).toBe("@d\nclass C {}");

    const file = parse("class C { @a static x; }", { lang: "ts" });
    const clone = structuredClone(file.program) as typeof file.program;
    const member = (clone.body[0] as ClassDeclaration).body.body[0] as PropertyDefinition;
    delete (member as unknown as Record<string, unknown>).decoratorOrModifiers;
    expect(print(clone).code).toBe("class C {\n  @a\n  static x;\n}");
  });

  test("owner hierarchy stays intact through nested classes and parameter decorators", () => {
    const { file, cls } = classOf(
      "@top\nclass Top {\n  @a static field = class Inner { @b m() {} };\n  @c method() { class Local { @d accessor value = 0; } }\n  constructor(@e x: number) {}\n}",
    );
    expect(file.diagnostics).toEqual([]);
    const owners: string[] = [];
    walk(file.program, {
      enter(node) {
        if ("decoratorOrModifiers" in node) owners.push(`${node.type}:${labels(node).join(", ")}`);
      },
    });
    expect(owners).toEqual([
      "ClassDeclaration:@top",
      "PropertyDefinition:@a, static",
      "ClassExpression:",
      "MethodDefinition:@b",
      "MethodDefinition:@c",
      "ClassDeclaration:",
      "AccessorProperty:@d, accessor",
      "MethodDefinition:",
    ]);
    const ctor = cls.body.body[2] as MethodDefinition;
    const parameter = ctor.value.params[0] as Identifier;
    expect(parameter.decorators).toHaveLength(1);
    expect("decoratorOrModifiers" in parameter).toBe(false);
    expect(labels(ctor)).toEqual([]);
  });

  test("walk visits every decorator once and sees the new prefix nodes", () => {
    const { file } = classOf(
      "@a @b class C { @c public static f = init(); @d m(x) { return body(x); } }",
    );
    const decorators: string[] = [];
    const counts: Record<string, number> = {};
    walk(file.program, {
      enter(node) {
        counts[node.type] = (counts[node.type] ?? 0) + 1;
        if (node.type === "Decorator") {
          decorators.push((node.expression as Identifier).name);
        }
      },
    });
    expect(decorators).toEqual(["a", "b", "c", "d"]);
    expect(counts.Decorator).toBe(4);
    expect(counts.Modifier).toBe(2);
  });

  test("walk visits an index signature's prefix once in source order", () => {
    const file = parse("class C { @a static [k:string]: number; }", { lang: "ts" });
    const seen: string[] = [];
    let decorators = 0;
    let modifiers = 0;
    walk(file.program, {
      enter(node) {
        if (node.type === "TSIndexSignature") seen.push("index");
        if (node.type === "Decorator") {
          decorators++;
          seen.push("@a");
        }
        if (node.type === "Modifier") {
          modifiers++;
          seen.push(node.name);
        }
      },
    });
    expect(seen).toEqual(["index", "@a", "static"]);
    expect(decorators).toBe(1);
    expect(modifiers).toBe(1);
  });

  test("pretty and compact reparses preserve hierarchy, events, and diagnostic kinds", () => {
    const fixtures = [
      "class-decorator-or-modifiers.module.ts",
      "class-decorator-or-modifiers-recovery.ts",
      "class-decorator-or-modifiers-both-sides.module.ts",
      "index-signature-decorator-or-modifiers.ts",
    ].map((name) => readFileSync(new URL(`../parser/misc/ts/${name}`, import.meta.url), "utf8"));
    const cases = [
      ...fixtures,
      "class C { @a static @b static m() {} }",
      "class C { public @a readonly @b x: number; }",
      "class C { async x; @a async y; }",
      "class C { async async x; }",
      "class C { static static x; }",
      "class C { @a x; static\n@b m() {} readonly\nq; get\n*gen() { yield 1; } }",
      "class C{static static\nx=1;}",
      "class C{static static /*\n*/ work(){}}",
      "class C{static static\n[x:string]:number}",
      "class C{accessor static\nx=1;}",
      "class Outer { x = class Inner { @a static m() {} }; m() { class Local { @b x; } } }",
      "@a export @b class C {}",
      "@a @c export default @b @d class {}",
    ];
    for (const source of cases) {
      const original = parse(source, { lang: "ts", sourceType: "module" });
      for (const format of ["pretty", "compact"] as const) {
        const printed = print(original.program, { format }).code;
        const reparsed = parse(printed, { lang: "ts", sourceType: "module" });
        expect(withoutSpans(reparsed.program)).toEqual(withoutSpans(original.program));
        expect(reparsed.diagnostics.map((d) => diagnosticKind(d.message))).toEqual(
          original.diagnostics.map((d) => diagnosticKind(d.message)),
        );
        // Compact can omit the final class-field semicolon, so a second invalid
        // async field reports "found '}'" instead of "found ';'" after reparsing.
        // The diagnostic kind and count, AST, prefix events, and code are equal.
        if (format === "pretty") {
          expect(reparsed.diagnostics.map((d) => d.message)).toEqual(
            original.diagnostics.map((d) => d.message),
          );
        }
        expect(print(reparsed.program, { format }).code).toBe(printed);
      }
    }
  });
});
