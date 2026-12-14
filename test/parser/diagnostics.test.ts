import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { Core, parse, Project, type ParseOptions } from "yuku";

const script: ParseOptions = { sourceType: "script" };

function firstSpan(source: string) {
  const [first] = parse(source, script).diagnostics;
  expect(first, source).toBeDefined();
  return [first!.start, first!.end];
}

describe("path", () => {
  test("names the file in each diagnostic and sets lang and sourceType", () => {
    const { diagnostics } = parse(`let x: number = ;`, { path: "src/a.cts" });
    expect(diagnostics.map((d) => d.path)).toEqual(["src/a.cts"]);
    expect(parse(`let x = ;`).diagnostics[0]!.path).toBeNull();
    expect(parse(`return <div />;`, { path: "a.cjs" }).diagnostics).toHaveLength(1);
    expect(parse(`return 1;`, { path: "a.cjs" }).diagnostics).toEqual([]);
  });

  test("an unknown lang or sourceType throws", () => {
    // @ts-expect-error an invalid lang
    expect(() => parse(`x`, { lang: "typescript" })).toThrow("`lang` must be");
    // @ts-expect-error an invalid sourceType
    expect(() => parse(`x`, { sourceType: "esm" })).toThrow("`sourceType` must be");
  });
});

describe("tsRules", () => {
  const methods = `const o = { m() { return 1; }, m() { return 2; } };`;
  const properties = `const o = { a: 1, a: 2 };`;

  test("a JavaScript source follows the language and stays silent", () => {
    const options: ParseOptions = { lang: "js", semanticErrors: true, sourceType: "script" };
    expect(parse(methods, options).diagnostics).toEqual([]);
  });

  test("a JavaScript source carries the duplicate name rule with tsRules on", () => {
    const options: ParseOptions = { lang: "js", semanticErrors: true, sourceType: "script" };
    expect(parse(methods, { ...options, tsRules: "on" }).diagnostics.map((d) => [d.message, d.start])).toEqual([
      ["Duplicate identifier 'm'.", 12],
      ["Duplicate identifier 'm'.", 31],
    ]);
  });

  test("a TypeScript source carries it by default", () => {
    const { diagnostics } = parse(properties, { lang: "ts", semanticErrors: true });
    expect(diagnostics.map((d) => [d.message, d.start])).toEqual([
      ["An object literal cannot have multiple properties with the same name.", 18],
    ]);
  });

  test("tsRules off keeps a TypeScript source quiet", () => {
    const { diagnostics } = parse(properties, { lang: "ts", semanticErrors: true, tsRules: "off" });
    expect(diagnostics).toEqual([]);
  });

  test("tsRules on reports it in a TypeScript source too", () => {
    const { diagnostics } = parse(properties, { lang: "ts", semanticErrors: true, tsRules: "on" });
    expect(diagnostics.map((d) => [d.message, d.start])).toEqual([
      ["An object literal cannot have multiple properties with the same name.", 18],
    ]);
  });

  test("only the constructor signature reports its parameter property", () => {
    const source = "class C { constructor(public x: number); constructor(public y: number) {} }";
    const { diagnostics } = parse(source, { lang: "ts", semanticErrors: true });
    expect(diagnostics.map(({ start, end, message }) => [start, end, message])).toEqual([
      [22, 38, "A parameter property is only allowed in a constructor implementation."],
    ]);
  });

  test("the legal shapes stay silent beside a duplicate in the same literal", () => {
    const source = [
      `const k = "x";`,
      `const b = { c: 2 };`,
      `const o = { get a() { return 1; }, set a(v: number) {}, m() { return 1; }, m() { return 2; }, [k]: 1, [k]: 2, ...b, c: 1 };`,
    ].join("\n");
    const { diagnostics } = parse(source, { lang: "ts", semanticErrors: true });
    expect(diagnostics.map((d) => d.message)).toEqual([
      "Duplicate identifier 'm'.",
      "Duplicate identifier 'm'.",
    ]);
  });
});

describe("strict identifiers in TypeScript types", () => {
  test("checks type references in both single files and projects", () => {
    const source = `async function f(): await {}\nfunction* g(): yield {}`;
    const options = { lang: "ts", semanticErrors: true } as const;
    const path = "a.ts";
    const file = parse(source, { ...options, path, analyze: true });
    const projectFile = new Project().set(path, source, options);
    expect(projectFile.diagnostics).toEqual(file.diagnostics);
    expect(file.diagnostics.map(({ start, end, message }) => [start, end, message])).toEqual([
      [44, 49, "Identifier expected. 'yield' is a reserved word in strict mode."],
    ]);
    expect(file.references.map((ref) => [ref.name, ref.space, ref.inTypePosition])).toEqual([
      ["await", "type", true],
      ["yield", "type", true],
    ]);
  });

  test("does not treat qualified property names as identifier references", () => {
    const source = `class C { f(): NS.public {} }`;
    const file = parse(source, { lang: "ts", semanticErrors: true, analyze: true });
    expect(file.diagnostics).toEqual([]);
    const cls = file.program.body[0];
    if (cls?.type !== "ClassDeclaration") throw new Error("expected a class");
    const method = cls.body.body[0];
    if (method?.type !== "MethodDefinition") throw new Error("expected a method");
    expect(method.value.returnType?.typeAnnotation).toMatchObject({
      type: "TSTypeReference",
      typeName: { type: "TSQualifiedName", right: { type: "Identifier", name: "public" } },
    });
    expect(file.references.map((ref) => ref.name)).toEqual(["NS"]);
  });
});

describe("overloads", () => {
  const ts: ParseOptions = { lang: "ts", semanticErrors: true };
  const missing =
    "Function implementation is missing or not immediately following the declaration.";

  /** Each report as the line and column of its span, its width, and its message. */
  function reported(source: string, options: ParseOptions = ts) {
    return parse(source, options).diagnostics.map((d) => {
      const line = source.slice(0, d.start).split("\n").length;
      const column = d.start - source.lastIndexOf("\n", d.start - 1);
      return `${line}:${column} (${d.end - d.start}) ${d.message}`;
    });
  }

  test("a TypeScript source carries the overload rules by default", () => {
    // as tsc does: `.auto` follows the language, so a TypeScript source needs no
    // `tsRules` of its own, while `tsRules` off takes the rules away from it
    const source = "function f(a: string): void;\nfunction f(a: number): void;";
    expect(reported(source, { lang: "ts", semanticErrors: true })).toEqual([`2:10 (1) ${missing}`]);
    expect(reported(source, { lang: "ts" })).toEqual([]);
    expect(reported(source, { lang: "ts", semanticErrors: true, tsRules: "off" })).toEqual([]);
  });

  test("a signature without an implementation is reported at the last name", () => {
    expect(reported("function f(a: string): void;\nfunction f(a: number): void;")).toEqual([
      `2:10 (1) ${missing}`,
    ]);
    // every signature before the last one is followed by the next, so only it is reported
    const three = [
      "function f(a: string): void;",
      "function f(a: number): void;",
      "function f(a: boolean): void;",
    ].join("\n");
    expect(reported(three)).toEqual([`3:10 (1) ${missing}`]);
    // an implementation of another name leaves the signature without one
    expect(reported("function f(a: string): void;\nconst x = 1;\nfunction g(a: any): void {}")).toEqual([
      `1:10 (1) ${missing}`,
    ]);
    // a body-less signature after its implementation is the one left over
    expect(reported("function f(a: any): void {}\nfunction f(a: string): void;")).toEqual([
      `2:10 (1) ${missing}`,
    ]);
  });

  test("an implementation must repeat its signature's name", () => {
    expect(reported("function f(a: string): void;\nfunction g(a: any): void {}")).toEqual([
      "2:10 (1) Function implementation name must be 'f'.",
    ]);
  });

  test("only trivia stands between a signature and its implementation", () => {
    const apart = [
      "function f(a: string): void;",
      "// a line comment",
      "/* a block comment",
      "   across lines */",
      "",
      "function f(a: any): void {}",
    ].join("\n");
    expect(reported(apart)).toEqual([]);

    // an empty statement is a statement, so the pair is no longer adjacent
    expect(reported("function f(a: string): void;\n;\nfunction f(a: any): void {}")).toEqual([
      `1:10 (1) ${missing}`,
    ]);
  });

  test("a class body holds the declarations of its own overload sets", () => {
    expect(reported("class C {\n  m(a: string): void;\n}")).toEqual([`2:3 (1) ${missing}`]);
    expect(reported("class C {\n  m(a: string): void;\n  n(a: any): void {}\n}")).toEqual([
      "3:3 (1) Function implementation name must be 'm'.",
    ]);
    // a field, and a stray ';', both stand between the pair
    expect(reported("class C {\n  m(a: string): void;\n  x = 1;\n  m(a: any): void {}\n}")).toEqual([
      `2:3 (1) ${missing}`,
    ]);
    expect(reported("class C {\n  m(a: string): void;\n  ;\n  m(a: any): void {}\n}")).toEqual([
      `2:3 (1) ${missing}`,
    ]);
    // a class expression holds one just the same
    expect(reported("const C = class {\n  m(a: string): void;\n};")).toEqual([`2:3 (1) ${missing}`]);
  });

  test("each container reports its own declarations", () => {
    const namespaces = [
      "namespace A {",
      "  function f(a: string): void;",
      "}",
      "namespace B {",
      "  function f(a: string): void;",
      "}",
    ].join("\n");
    expect(reported(namespaces)).toEqual([`2:12 (1) ${missing}`, `5:12 (1) ${missing}`]);

    // a body, a block, and a static block hold their own declarations
    expect(reported("function outer() {\n  function f(a: string): void;\n  function f(a: number): void;\n}")).toEqual([
      `3:12 (1) ${missing}`,
    ]);
    expect(reported("{\n  function f(a: string): void;\n  function f(a: number): void;\n}")).toEqual([
      `3:12 (1) ${missing}`,
    ]);
    expect(reported("class C {\n  static {\n    function f(a: string): void;\n    function f(a: number): void;\n  }\n}")).toEqual([
      `4:14 (1) ${missing}`,
    ]);

    // a nested container is no neighbour of the enclosing one
    expect(reported("function f(a: string): void;\n{\n  function f(a: any): void {}\n}")).toEqual([
      `1:10 (1) ${missing}`,
    ]);
  });

  test("a switch holds its clauses' declarations in one scope", () => {
    const oneClause = [
      "switch (x) {",
      "  case 1:",
      "    function f(a: string): void;",
      "    function f(a: number): void;",
      "}",
    ].join("\n");
    expect(reported(oneClause)).toEqual([`4:14 (1) ${missing}`]);

    // the clauses share the name, so an implementation in a later clause answers it,
    // while adjacency still holds inside a clause alone
    const twoClauses = [
      "switch (x) {",
      "  case 1:",
      "    function f(a: string): void;",
      "    break;",
      "  case 2:",
      "    function f(a: any): void {}",
      "}",
    ].join("\n");
    expect(reported(twoClauses)).toEqual([]);
  });

  test("a declaration tsc expects no implementation after stays silent", () => {
    // the declared signature and the plain method share one class body, so both reach the
    // same scan: the parser reports the misplaced modifier, the ambient signature is no
    // implementation expected, and the plain one is reported
    expect(reported("class C {\n  declare d(a: string): void;\n  m(a: string): void;\n}")).toEqual([
      "2:3 (7) 'declare' modifier cannot appear on class elements of this kind.",
      `3:3 (1) ${missing}`,
    ]);
    // an abstract method, and an optional one
    expect(reported("abstract class C {\n  abstract a(x: string): void;\n  m(x: string): void;\n}")).toEqual([
      `3:3 (1) ${missing}`,
    ]);
    expect(reported("class C {\n  o?(x: string): void;\n  m(x: string): void;\n}")).toEqual([
      `3:3 (1) ${missing}`,
    ]);
    // an ambient program, whose plain neighbour in another namespace still reports
    const ambient = [
      "declare function d(a: string): void;",
      "declare function d(a: number): void;",
      "declare namespace A {",
      "  function f(a: string): void;",
      "}",
      "namespace B {",
      "  function f(a: string): void;",
      "}",
    ].join("\n");
    expect(reported(ambient)).toEqual([`7:12 (1) ${missing}`]);
  });

  test("missing and duplicate implementations are distinct rules", () => {
    // 合法重载与无体构造器不触发 TS2391；重复实现由 TS2393 单独报告。
    expect(reported("class C {\n  m(x: string): void;\n  m(x: any): void {}\n  n(x: string): void;\n}")).toEqual([
      `4:3 (1) ${missing}`,
    ]);
    expect(reported("class C {\n  constructor(x: string);\n  m(x: string): void;\n}")).toEqual([
      `3:3 (1) ${missing}`,
    ]);
    expect(reported("function f(a: any): void {}\nfunction f(a: any): void {}\nfunction g(a: string): void;")).toEqual([
      "1:10 (1) Duplicate function implementation.",
      "2:10 (1) Duplicate function implementation.",
      `3:10 (1) ${missing}`,
    ]);
    // a computed key names nothing this pass resolves, so the pair says nothing
    expect(reported("class C {\n  [k](x: string): void;\n  [k](x: any): void {}\n  m(x: string): void;\n}")).toEqual([
      `4:3 (1) ${missing}`,
    ]);
  });
});

describe("allowOptionalChainingAssignment", () => {
  const writes = `a?.b = 1;\na?.b += 1;\na?.[k] = 1;\na?.b.c = 1;\na?.b++;\n--a?.b;\n(a?.b)++;\n`;
  const options: ParseOptions = { lang: "ts", sourceType: "script" };

  test("is off by default, so an optional chain is still a write error", () => {
    const { diagnostics, program } = parse(writes, options);
    expect(diagnostics.map((d) => [d.start, d.end])).toEqual([
      [0, 4],
      [10, 14],
      [21, 27],
      [33, 39],
      [45, 49],
      [55, 59],
      [61, 67],
    ]);
    // the nodes stay, so the statements that follow still parse
    expect(program.body).toHaveLength(7);
  });

  test("accepts every write shape when on", () => {
    const { diagnostics, program } = parse(writes, { ...options, allowOptionalChainingAssignment: true });
    expect(diagnostics).toEqual([]);
    expect(program.body).toHaveLength(7);
  });

  test("still rejects a chain inside a destructuring target", () => {
    // the proposal covers a write to a chain, not a chain as an element target
    const source = `[a?.b] = xs;\ndelete a?.b;\n(a?.b).c = 1;\na.b = 1;\na.b++;\n`;
    const off = parse(source, options).diagnostics;
    expect(off.map((d) => [d.message, d.start, d.end])).toEqual([
      ["The left-hand side of an assignment expression may not be an optional property access.", 1, 5],
    ]);
    expect(parse(source, { ...options, allowOptionalChainingAssignment: true }).diagnostics).toEqual(off);
  });
});

describe("diagnostics", () => {
  test("a lexical diagnostic points at the cursor", () => {
    expect(firstSpan("let x = 0x_ab")).toEqual([10, 11]);
    expect(firstSpan("let x =   0x_ab")).toEqual([12, 13]);
    expect(firstSpan("0x_ab")).toEqual([2, 3]);
    expect(firstSpan("let x /* c */ = 0x_ab")).toEqual([18, 19]);
    expect(firstSpan("let x = 0b_1")).toEqual([10, 11]);
    expect(firstSpan("let x = 0o_7")).toEqual([10, 11]);
    expect(firstSpan("let x = 1__2")).toEqual([10, 11]);
    expect(firstSpan("let x = 3in")).toEqual([9, 10]);
    expect(firstSpan("let x = 1_;")).toEqual([9, 10]);
    expect(firstSpan("let x = 1._5")).toEqual([10, 11]);
    expect(firstSpan("let x = 1_")).toEqual([9, 10]);
    expect(firstSpan("let x = 0b1_")).toEqual([11, 12]);
    expect(firstSpan("let x = 1_e5")).toEqual([9, 10]);
    expect(firstSpan("let x = 1_.5")).toEqual([9, 10]);
    expect(firstSpan("let x = 1e5_")).toEqual([11, 12]);
  });

  test("a lexical diagnostic covers the whole character it stops at", () => {
    expect(firstSpan("const 😀 = 1")).toEqual([6, 8]);
    expect(firstSpan("const ·a = 1")).toEqual([6, 7]);
    expect(firstSpan("x = #😀")).toEqual([5, 7]);
  });

  test("a lexical diagnostic at the end of input is zero-width", () => {
    for (const [source, at] of [
      ["let x = 0b", 10],
      ["let x = 0x", 10],
      ["let x = 1e", 10],
      ["let x = 'abc", 12],
      ["let x = `abc", 12],
      ["let x = #", 9],
      ["let x /* c", 10],
      ["let x = 1; /* c", 15],
    ] as const) expect(firstSpan(source), source).toEqual([at, at]);
  });
});

describe("encoding", () => {
  test("bytes that are not UTF-8 read as U+FFFD and report where they start", () => {
    const bytes = new Uint8Array([0x61, 0x3d, 0x22, 0xc3, 0xa9, 0xff, 0x22, 0x3b]);
    const file = parse(bytes, { path: "a.js" });
    expect(file.source).toBe('a="é\uFFFD";');
    expect(file.diagnostics).toEqual([
      {
        severity: "error",
        message: "Invalid UTF-8 sequence",
        path: "a.js",
        start: 4,
        end: 5,
        labels: [],
        help: "Save the file as UTF-8",
      },
    ]);
  });

  test("every malformed sequence starts where Unicode's table 3-7 stops it", () => {
    const offsetOf = (bytes: number[]) => parse(new Uint8Array(bytes)).diagnostics[0]?.start;
    expect(offsetOf([0x61, 0xc0, 0x80])).toBe(1);
    expect(offsetOf([0xe0, 0x80, 0x80])).toBe(0);
    expect(offsetOf([0xed, 0xa0, 0x80])).toBe(0);
    expect(offsetOf([0xf4, 0x90, 0x80, 0x80])).toBe(0);
    expect(offsetOf([0x61, 0xf0, 0x9f, 0x98])).toBe(1);
    expect(offsetOf([0xf0, 0x9f, 0x98, 0x80, 0xf5])).toBe(2);
    expect(offsetOf([0xef, 0xbb, 0xbf, 0x61])).toBeUndefined();
  });

  test("a source that is neither text nor bytes throws", () => {
    expect(() => parse(1 as never)).toThrow("`source` must be a string or UTF-8 bytes");
  });
});

describe("depth", () => {
  test("nested speculations stay fast as deep as the parser reads", () => {
    const nests = [
      ["a ? (x = ", ") : y => y"],
      ["a ? (b): T => ", " : c"],
      ["a ? async (x = ", ") : y => y"],
      ["a ? (r = { [(x = ", ")]: 0 }) : y => y"],
      ["a ? (r = { [(x = ", "): T => x]: 0 }) : y => y"],
      ["a ? (r = [(x = ", "): T => x]) : y => y"],
      ["a < { [(x = ", ")]: 0 } > b"],
      ["(a?.b<{ [(", ")]: 0 }>)"],
      ["(a?.b<{ [(", ")]: 0 }> c)"],
      ["(a<{ [(", ")]: 0 }>)"],
    ];
    const script = `
      const { parse } = await import("yuku");
      for (const [open, close] of ${JSON.stringify(nests)}) {
        const source = open.repeat(40) + "1" + close.repeat(40) + ";";
        const { diagnostics } = parse(source, { lang: "ts", sourceType: "script" });
        if (diagnostics.length > 0) throw new Error(open + diagnostics[0].message);
      }
    `;
    const run = Bun.spawnSync(["bun", "--eval", script], { timeout: 20_000 });
    expect(run.stderr.toString()).toBe("");
    expect(run.exitCode).toBe(0);
  });

  test("a chain of any depth decodes", () => {
    const source = "a" + ".b(/* c */ x)".repeat(1000);
    for (const attachComments of [false, true]) {
      let node: any = (parse(source, { attachComments }).program.body[0] as any).expression;
      let calls = 0;
      for (; node.type === "CallExpression"; node = node.callee.object) calls++;
      expect(calls).toBe(1000);
      expect(node.name).toBe("a");
    }
  });
});

describe("nesting", () => {
  const message = "Code is nested too deeply to parse";
  const shipped = readFileSync(new URL("../../npm/wasm/yuku.wasm", import.meta.url));
  const wasm = new Core({ wasm: new WebAssembly.Module(shipped) });
  const bombs: [ParseOptions["lang"], string, string][] = [
    ["js", "", "("],
    ["js", "", "["],
    ["js", "x=", "{a:"],
    ["js", "", "`${"],
    ["js", "", "!"],
    ["js", "", "a?b:"],
    ["js", "", "a=>"],
    ["js", "", "f("],
    ["js", "", "new "],
    ["js", "x=", "class extends "],
    ["js", "", "{"],
    ["js", "", "if(a)"],
    ["js", "", "function f(){"],
    ["js", "let ", "["],
    ["js", "let ", "{a:"],
    ["ts", "", "("],
    ["ts", "", "<T>"],
    ["ts", "", "namespace a{"],
    ["ts", "type T=", "("],
    ["ts", "type T=", "["],
    ["ts", "type T=", "{a:"],
    ["ts", "type T=", "keyof "],
    ["ts", "type T=", "()=>"],
    ["ts", "type T=", "new()=>"],
    ["ts", "type T=", "({a"],
    ["ts", "type T=", "A<"],
    ["ts", "type T=", "A extends B?C:"],
    ["ts", "type T=", "A extends B?"],
    ["ts", "type T=", "A["],
    ["ts", "", "a<"],
    ["jsx", "", "<a>"],
    ["jsx", "", "<a b="],
    ["jsx", "", "<>{"],
  ];

  test.each(bombs)("%s %s%s stops at the same level in every build", (lang, head, opener) => {
    const source = head + opener.repeat(1000);
    const native = parse(source, { lang });
    expect(native.program.body).toEqual([]);
    expect(native.diagnostics.map((d) => d.message)).toEqual([message]);
    expect(parse(source, { lang, core: wasm }).diagnostics).toEqual(native.diagnostics);
  });

  test("code nests 256 levels", () => {
    const parens = (n: number) => `${"(".repeat(n)}1${")".repeat(n)}`;
    expect(parse(parens(254)).diagnostics).toEqual([]);
    expect(parse(parens(255)).diagnostics.map((d) => d.message)).toEqual([message]);
  });

  test("a speculation cannot read code too deep for it another way", () => {
    const nest = (n: number) => `${"(".repeat(n)}f<A<A>>(1)${")".repeat(n)}`;
    const parses = (n: number) => parse(nest(n), { lang: "ts" }).diagnostics.length === 0;
    const deepest = [...Array(256).keys()].findLast(parses)!;
    const call = parse(nest(deepest), { lang: "ts", preserveParens: false }).program.body[0] as any;
    expect(call.expression.typeArguments.params).toHaveLength(1);
    const deeper = parse(nest(deepest + 1), { lang: "ts" });
    expect(deeper.diagnostics.map((d) => d.message)).toEqual([message]);
  });

  test("ordinary nesting parses", () => {
    expect(parse("(".repeat(200) + "1" + ")".repeat(200)).diagnostics).toEqual([]);
  });
});
