import { expect, test } from "bun:test";
import { b, parse, type ParseOptions, print, type PrintOptions, type Program, walk } from "yuku";
import { is } from "yuku/utils";
import { astDiffPath, nodesOf } from "../ast-helpers-for-test";
import { deepChains, gen, INSTANTIATIONS, NON_NULL_CHAINS } from "./helpers";

test("array holes keep their elisions", () => {
  expect(
    gen(`const a = [, ,];\nconst b = [1, , 3];\nconst c = [1, 2, ,];\nconst d = [,];`),
  ).toMatchInlineSnapshot(`
      "const a = [, ,];
      const b = [1, , 3];
      const c = [1, 2, ,];
      const d = [,];"
    `);
});

test("directives are printed verbatim, not re-cooked", () => {
  expect(
    gen(
      String.raw`"\x75se strict";
function f() {
  "use asm";
}`,
    ),
  ).toMatchInlineSnapshot(`
  ""\\x75se strict";
  function f() {
    "use asm";
  }"
`);
});

test("every comment prints by default", () => {
  expect(gen(`// hi\nconst x = 1;`)).toMatchInlineSnapshot(`
    "// hi
    const x = 1;"
  `);
});

test("\"some\" drops a plain comment", () => {
  expect(gen(`// hi\nconst x = 1;`, { comments: "some" })).toMatchInlineSnapshot(`"const x = 1;"`);
});

test("a legal banner comment is kept", () => {
  expect(gen(`/*! ©2025 */\nconst x = 1;`)).toMatchInlineSnapshot(`
    "/*! ©2025 */
    const x = 1;"
  `);
});

test("a pure annotation is kept", () => {
  expect(gen(`const x = /*#__PURE__*/ foo();`)).toMatchInlineSnapshot(
    `"const x = /*#__PURE__*/ foo();"`,
  );
});

test("lone surrogates round-trip in string literals", () => {
  expect(
    gen(
      String.raw`const high = "\uD800";
const low = "\uDC00";
const mixed = "a\uD834b\uDD1Ec";`,
    ),
  ).toMatchInlineSnapshot(`
  "const high = "\\ud800";
  const low = "\\udc00";
  const mixed = "a\\ud834b\\udd1ec";"
`);
});

test("script-close sequences in strings stay literal", () => {
  expect(gen(`const a = "</script>";\nconst b = "<!-- c -->";`)).toMatchInlineSnapshot(`
    "const a = "</script>";
    const b = "<!-- c -->";"
  `);
});

test("template raw text is preserved", () => {
  expect(
    gen(
      "const a = `A\\t\\n`;\nconst b = `head${1}tail`;\nconst c = String.raw`\\d+\\n${2}`;",
    ),
  ).toMatchInlineSnapshot(`
      "const a = \`A\\t\\n\`;
      const b = \`head\${1}tail\`;
      const c = String.raw\`\\d+\\n\${2}\`;"
    `);
});

test("JSX text and attributes keep their raw text", () => {
  expect(
    gen(
      `const a = <a href="&amp;x" title='y' />;\nconst b = <b data-x={"&lt;"}>&lt;b&gt;</b>;`,
      {},
      "input.jsx",
    ),
  ).toMatchInlineSnapshot(`
      "const a = <a href="&amp;x" title='y' />;
      const b = <b data-x={"&lt;"}>&lt;b&gt;</b>;"
    `);
});

const LITERALS = [
  `"use client";`,
  `[1, 010, 08, 0x1_0, 1n, 0x10n, /a/ig, /b/ig, 'q'];`,
  `<a b="&amp;" c="&amp;">&copy;&#10;<i>old</i></a>;`,
].join("\n");
const LITERALS_OPTIONS = { path: "input.jsx", sourceType: "script" } as const;

function valuesOf(program: Program): unknown[] {
  const values: unknown[] = [];
  walk(program, {
    enter(node) {
      if (is.Directive(node)) values.push(node.directive);
      if (is.RegExpLiteral(node)) values.push(node.regex);
      else if (is.BigIntLiteral(node)) values.push(node.bigint);
      else if (node.type === "Literal" || node.type === "JSXText") values.push(node.value);
    },
  });
  return values;
}

test("an edited value wins over its stale raw lexeme", () => {
  const { program } = parse(LITERALS, LITERALS_OPTIONS);
  const [directive] = program.body.filter(is.Directive);
  directive!.directive = "use server";
  directive!.expression.value = "use server";
  const literals = nodesOf(program, "Literal");
  literals.filter(is.NumericLiteral)[0]!.value = 2;
  const [bigint] = literals.filter(is.BigIntLiteral);
  bigint!.value = 2n;
  bigint!.bigint = "2";
  const [first, second] = literals.filter(is.RegExpLiteral);
  first!.regex.pattern = "c";
  second!.regex.flags = "g";
  const attributes = nodesOf(program, "JSXAttribute").map((attribute) => attribute.value);
  attributes.filter(is.StringLiteral)[0]!.value = 'x "y"';
  nodesOf(program, "JSXText")[1]!.value = "a < b { c } & d";

  const { code } = print(program);
  expect(code).toMatchInlineSnapshot(`
    ""use server";
    [2, 010, 08, 0x1_0, 2n, 0x10n, /c/ig, /b/g, 'q'];
    <a b="x &#34;y&#34;" c="&amp;">&copy;&#10;<i>a &#60; b &#123; c &#125; &#38; d</i></a>;"
  `);
  expect(valuesOf(parse(code, LITERALS_OPTIONS).program)).toEqual(valuesOf(program));
});

test("a node without a raw lexeme prints from its value", () => {
  const { program } = parse(LITERALS, LITERALS_OPTIONS);
  walk(program, {
    enter(node) {
      if ("raw" in node) delete node.raw;
    },
  });

  const { code } = print(program);
  expect(code).toMatchInlineSnapshot(`
    ""use client";
    [1, 8, 8, 16, 1n, 16n, /a/gi, /b/gi, "q"];
    <a b="&#38;" c="&#38;">©
    <i>old</i></a>;"
  `);
  expect(valuesOf(parse(code, LITERALS_OPTIONS).program)).toEqual(valuesOf(program));
});

test("an empty regular expression pattern prints as an empty group", () => {
  const regexp = b.Literal({ value: null, regex: { pattern: "", flags: "g" } });
  expect(print(regexp).code).toBe("/(?:)/g");
});

test("an element before a subscript keeps its parentheses", () => {
  expect(gen("(<a />).b;\n(<a />)();\n(<></>)`t`;\n<a />.b;", {}, "input.jsx")).toMatchInlineSnapshot(`
    "(<a />).b;
    (<a />)();
    (<></>)\`t\`;
    (<a />).b;"
  `);
});

test("TS definite assignment assertions", () => {
  expect(gen(`let x!: number;\nclass C {\n  y!: string;\n}`)).toMatchInlineSnapshot(`
    "let x!: number;
    class C {
      y!: string;
    }"
  `);
});

test("TS leading union and intersection operators", () => {
  expect(
    gen(
      `type A = | string;\ntype B = & number;\ntype C = string | number;\ntype D = A & B;`,
    ),
  ).toMatchInlineSnapshot(`
      "type A = | string;
      type B = & number;
      type C = string | number;
      type D = A & B;"
    `);
});

test("an empty type-only import keeps its braces", () => {
  const source = "import type {} from 'a';\nimport {} from 'b';\nexport type {} from 'c';";
  expect(gen(source)).toMatchInlineSnapshot(`
    "import type {} from 'a';
    import 'b';
    export type {} from 'c';"
  `);
  expect(gen(source, { format: "compact" })).toMatchInlineSnapshot(
    `"import type{} from'a';import'b';export type{} from'c'"`,
  );
});

test("an export default value keeps the parens that stop it reading as a declaration", () => {
  const source = [
    "export default (function () {})();",
    "export default (class {}).name;",
    "export default (async function () {})();",
    "export default (function f() {});",
    "export default { a: 1 };",
  ].join("\n");
  expect(gen(source, {}, "input.js", { preserveParens: false })).toMatchInlineSnapshot(`
    "export default (function() {})();
    export default (class {}).name;
    export default (async function() {})();
    export default (function f() {});
    export default { a: 1 };"
  `);
});

test("a missing default export prints its placeholder and reparses", () => {
  const source = "export default ;\nconst after = 1;";
  const file = parse(source, { lang: "js", sourceType: "module", semanticErrors: true });
  const printed = print(file.program).code;
  expect(printed).toBe(source);
  const reparsed = parse(printed, { lang: "js", sourceType: "module", semanticErrors: true });
  expect(reparsed.diagnostics.map((d) => d.message)).toEqual([
    "Expected an expression, but found ';'",
  ]);
  expect(reparsed.program.body.map((node) => node.type)).toEqual([
    "ExportDefaultDeclaration",
    "VariableDeclaration",
  ]);
  const exported = reparsed.program.body[0]!;
  if (exported.type !== "ExportDefaultDeclaration") throw new Error("expected an export default");
  const declaration = exported.declaration as any;
  expect(declaration.type).toBe("Identifier");
  expect(declaration.name).toBe("");
  expect(declaration.start).toBe(declaration.end);

  const commented = parse("export default /*c*/ ;", {
    lang: "js",
    sourceType: "module",
    semanticErrors: true,
    attachComments: true,
  });
  expect(print(commented).code).toBe("export default /*c*/ ;");
});

test("an async function as a new callee or class heritage prints without parens", () => {
  const source = [
    "new (async function () {})();",
    "class C extends (async function () {}) {}",
  ].join("\n");
  expect(gen(source, {}, "input.js", { preserveParens: false })).toMatchInlineSnapshot(`
    "new async function() {}();
    class C extends async function() {} {}"
  `);
});

test("an `in` inside a for-init arrow body or yield keeps its parens", () => {
  const source = [
    "for (let f = () => (a in b); ; );",
    "for (g = async (x) => (a in b); ; );",
    "function* h() {",
    "  for (let x = yield (a in b); ; );",
    "}",
  ].join("\n");
  expect(gen(source, {}, "input.js", { preserveParens: false })).toMatchInlineSnapshot(`
    "for (let f = () => (a in b);;) ;
    for (g = async (x) => (a in b);;) ;
    function* h() {
      for (let x = yield (a in b);;) ;
    }"
  `);
});

test("compact output keeps the trailing space of JSX text", () => {
  const source = `const a = <p>hello {name}</p>;\nconst b = <p>a <b /> c </p>;`;
  expect(gen(source, { format: "compact" }, "input.jsx")).toMatchInlineSnapshot(
    `"const a=<p>hello {name}</p>;const b=<p>a <b/> c </p>"`,
  );
});

test("an arrow's lone type parameter keeps a trailing comma", () => {
  expect(
    gen(`<T>(x: T) => x;\n<T = U>() => 0;\n<T extends U>() => 0;\nfunction f<T>() {}`),
  ).toMatchInlineSnapshot(`
    "<T,>(x: T) => x;
    <T = U,>() => 0;
    <T extends U>() => 0;
    function f<T>() {}"
  `);
});

test("compact output keeps a type argument closer apart from `>` and `=` operators", () => {
  expect(
    gen(`f<T> == x;\nx as A<T> > y;\nx as A<T> >= y;\na.b<T> === c;`, { format: "compact" }),
  ).toMatchInlineSnapshot(`"f<T> ==x;x as A<T> >y;x as A<T> >=y;a.b<T> ===c"`);
});

test("an instantiation expression keeps the parens that end its type arguments", () => {
  const parseOptions: ParseOptions = { lang: "ts", preserveParens: false };
  const layouts: PrintOptions[] = [{ format: "compact" }, { minify: true }];
  for (const source of INSTANTIATIONS) {
    expect(gen(source, {}, "input.ts", { preserveParens: false })).toBe(source);
    const { program } = parse(source, parseOptions);
    for (const options of layouts) {
      const code = print(program, options).code;
      const reparsed = parse(code, parseOptions);
      expect(reparsed.diagnostics, code).toEqual([]);
      expect(astDiffPath(program, reparsed.program), code).toBeNull();
      expect(print(reparsed.program, options).code, code).toBe(code);
    }
  }
});

test("a restored heritage chain prints in full and survives detached printing", () => {
  const cases: [source: string, printed: string][] = [
    ["interface I extends makeBase() { x: number }", "interface I extends makeBase() {\n  x: number;\n}"],
    ["class C implements ns?.B { m() {} }", "class C implements ns?.B {\n  m() {}\n}"],
    ["class C implements A, makeBase(), B { m() {} }", "class C implements A, makeBase(), B {\n  m() {}\n}"],
    ["interface I extends makeBase()().x { x: number }", "interface I extends makeBase()().x {\n  x: number;\n}"],
    ["interface I extends ns?.B.c { x: number }", "interface I extends ns?.B.c {\n  x: number;\n}"],
  ];
  for (const [source, printed] of cases) {
    const file = parse(source, { lang: "ts" });
    expect(print(file).code).toBe(printed);
    expect(print(structuredClone(file.program)).code).toBe(printed);
    expect(print(parse(printed, { lang: "ts" })).code).toBe(printed);
  }
});

test("casts in destructuring targets keep their parentheses", () => {
  const parseOptions: ParseOptions = { lang: "ts", preserveParens: false };
  const layouts: PrintOptions[] = [{}, { format: "compact" }, { minify: true }];
  const cases: [string, string][] = [];
  for (const cast of ["x as T", "x satisfies T", "<T>x"]) {
    cases.push(
      [`({ a: (${cast}) = c } = b);`, `({ a: (${cast}) = c } = b);`],
      [`([(${cast}) = c] = b);`, `[(${cast}) = c] = b;`],
      [`({ a: ${cast} } = b);`, `({ a: (${cast}) } = b);`],
      [`([${cast}] = b);`, `[(${cast})] = b;`],
    );
  }
  cases.push(["({ a: x = [y as T] } = b);", "({ a: x = [y as T] } = b);"]);
  for (const [source, expected] of cases) {
    const { program, diagnostics } = parse(source, parseOptions);
    expect(diagnostics, source).toEqual([]);
    expect(print(program).code, source).toBe(expected);
    for (const options of layouts) {
      const code = print(program, { ...options, comments: "all" }).code;
      const reparsed = parse(code, parseOptions);
      expect(reparsed.diagnostics, code).toEqual([]);
      expect(astDiffPath(program, reparsed.program), code).toBeNull();
    }
  }
});

test("non-null assertions preserve optional chain boundaries", () => {
    // compare ASTs without original parens across both sides of the chain boundary
    const parseOptions: ParseOptions = { lang: "ts", preserveParens: false };
    const layouts: PrintOptions[] = [{}, { format: "compact" }, { minify: true }];
    for (const source of NON_NULL_CHAINS) {
        const { program, diagnostics } = parse(source, parseOptions);
        expect(diagnostics, source).toEqual([]);
        expect(gen(source, {}, "input.ts", parseOptions)).toBe(source);
        for (const options of layouts) {
            const code = print(program, options).code;
            const reparsed = parse(code, parseOptions);
            expect(reparsed.diagnostics, code).toEqual([]);
            expect(astDiffPath(program, reparsed.program), code).toBeNull();
        }
    }
});

test("each switch case statement starts on its own line, and compact keeps them inline", () => {
  const source = [
    "switch (x) {",
    "  case 0: a();",
    "  case 1: b(); break;",
    "  case 2:",
    "  case 3: { c(); }",
    "  default: switch (y) { case 4: d(); }",
    "}",
  ].join("\n");
  expect(gen(source, {}, "input.js")).toMatchInlineSnapshot(`
    "switch (x) {
    case 0:
      a();
    case 1:
      b();
      break;
    case 2:
    case 3:
      {
        c();
      }
    default:
      switch (y) {
      case 4:
        d();
      }
    }"
  `);
  expect(gen(source, { format: "compact" }, "input.js")).toMatchInlineSnapshot(
    `"switch(x){case 0:a();case 1:b();break;case 2:case 3:{c()}default:switch(y){case 4:d()}}"`,
  );
});

test("chains past the recursion budget print as written", () => {
  for (const { source, lang } of deepChains()) {
    expect(gen(source, {}, `input.${lang}`)).toBe(source);
    expect(gen(source, {}, `input.${lang}`, { preserveParens: false })).toBe(source);
  }
});

test("a member of a bare integer keeps the space before its dot", () => {
  const source = "a = 1 .x; b = 1.0 .y; c = 0x1.z; d = 1..w; e = 1?.v;";
  expect(gen(source, {}, "input.js")).toMatchInlineSnapshot(`
    "a = 1 .x;
    b = 1.0.y;
    c = 0x1.z;
    d = 1..w;
    e = 1?.v;"
  `);
  expect(gen(source, { minify: true }, "input.js")).toMatchInlineSnapshot(
    `"a=1 .x;b=1 .y;c=0x1.z;d=1 .w;e=1?.v"`,
  );
});

test("line breaks in template text and JSDoc print as LF", () => {
  const source = "x = `a\r\nb\rc`;\r\n/**\r\n * doc\r\n */\r\nfunction f() {}\r\n";
  expect(gen(source, { comments: "all" }, "input.js")).toMatchInlineSnapshot(`
    "x = \`a
    b
    c\`;
    /**
     * doc
     */
    function f() {}"
  `);
});

test("decorators print on the side of `export` they were written on", () => {
  const source = [
    "@a export class A {}",
    "@b export default class B {}",
    "export @c class C {}",
    "export default @d class D {}",
  ].join("\n");
  expect(gen(source)).toMatchInlineSnapshot(`
    "@a
    export class A {}
    @b
    export default class B {}
    export @c
    class C {}
    export default @d
    class D {}"
  `);
  expect(gen(source, { format: "compact" })).toMatchInlineSnapshot(
    `"@a export class A{}@b export default class B{}export@c class C{}export default@d class D{}"`,
  );
});

test("a parameter's decorators stay on its line", () => {
  const source = [
    "class A {",
    "  constructor(@Inject() private a: A, @Optional() b?: B) {}",
    "  m(@d x, @e @f [y], @g { z } = {}, @h ...rest) {}",
    "  @m n() {}",
    "}",
  ].join("\n");
  expect(gen(source)).toMatchInlineSnapshot(`
    "class A {
      constructor(@Inject() private a: A, @Optional() b?: B) {}
      m(@d x, @e @f [y], @g { z } = {}, @h ...rest) {}
      @m
      n() {}
    }"
  `);
  expect(gen(source, { format: "compact" })).toMatchInlineSnapshot(
    `"class A{constructor(@Inject() private a:A,@Optional() b?:B){}m(@d x,@e@f[y],@g{z}={},@h...rest){}@m n(){}}"`,
  );
});

test("a hashbang is reprinted verbatim", () => {
  expect(gen("#!/usr/bin/env node --flag \nx;", { format: "compact" }, "input.js")).toBe(
    "#!/usr/bin/env node --flag \nx",
  );
});

test("ambient module import attributes print, including an empty clause", () => {
  const source = `declare module "*" with { type: "css" } {}
declare module "*.empty" with {} {}`;
  expect(gen(source)).toMatchInlineSnapshot(`
    "declare module "*" with { type: "css" } {}
    declare module "*.empty" with {} {}"
  `);
  expect(gen(source, { format: "compact" })).toMatchInlineSnapshot(
    `"declare module"*" with {type:"css"}{}declare module"*.empty" with {}{}"`,
  );
});

test("a chain of any depth prints", () => {
  const chains: [ParseOptions["lang"], string][] = [
    ["js", `a${".b".repeat(100_000)}`],
    ["ts", `type T=A${"[]".repeat(100_000)}`],
    ["ts", `type T=A${"[K]".repeat(100_000)}`],
    ["ts", `type T=A${".B".repeat(100_000)}`],
    ["ts", `type T=A${"!".repeat(100_000)}`],
    ["jsx", `<a${".b".repeat(100_000)}/>`],
  ];
  for (const [lang, source] of chains) {
    expect(print(parse(source, { lang }), { format: "compact" }).code).toBe(source);
  }
});

test("nesting past the encoder's recursion prints", () => {
  const sources = [
    `x=${"{a:".repeat(200)}1${"}".repeat(200)}`,
    `x=${"[...".repeat(200)}a${"]".repeat(200)}`,
  ];
  for (const source of sources) {
    const printed = print(parse(source).program, { format: "compact" });
    expect(printed.diagnostics).toEqual([]);
    expect(printed.code.replace(/\s/g, "")).toBe(source);
  }
});

test("code nested as deeply as the parser reads prints", () => {
  const shapes: [ParseOptions["lang"], (n: number) => string][] = [
    ["ts", (n) => `type T=${"{a:".repeat(n)}A${"}".repeat(n)}`],
    ["ts", (n) => `type T=${"{m(a:".repeat(n)}A${"[]):void}".repeat(n)}`],
    ["jsx", (n) => `${"<a b=".repeat(n)}<c/>${"/>".repeat(n)}`],
  ];
  for (const [lang, nest] of shapes) {
    const parses = (n: number) => parse(nest(n), { lang }).diagnostics.length === 0;
    const deepest = [...Array(256).keys()].findLast(parses)!;
    expect(deepest).toBeGreaterThan(250);
    expect(print(parse(nest(deepest), { lang })).diagnostics).toEqual([]);
  }
});

test("a tree too deep to print is a diagnostic", () => {
  let node: any = { type: "Identifier", name: "a", start: 0, end: 1 };
  for (let i = 0; i < 300_000; i++) {
    node = { type: "ArrayExpression", elements: [node], start: 0, end: 1 };
  }
  expect(print(node).diagnostics.map((d) => d.message)).toContain(
    "Code is nested too deeply to print",
  );
});

test("a node containing itself throws", () => {
  const node: any = { type: "UnaryExpression", operator: "!", prefix: true, start: 0, end: 1 };
  node.argument = node;
  expect(() => print(node)).toThrow("A node cannot contain itself");
});

test("a tree the parser could not build is rejected", () => {
  const file = parse("a;");
  (file.program.body[0] as any).expression = { type: "Program", body: [], start: 0, end: 0 };
  expect(() => print(file)).toThrow();

  const rooted = parse("a;");
  Object.assign(rooted.program, { type: "EmptyStatement" });
  expect(() => rooted.reanalyze()).toThrow();
});

test("misplaced tuple element markers print where the source put them", () => {
  expect(gen(`type A = [a: string?, b: ...T[]];`)).toMatchInlineSnapshot(
    `"type A = [a: string?, b: ...T[]];"`,
  );
  // 合法的 `...rest: T[]` 与错位的 `b: ...T[]` 保持可区分
  expect(gen(`type B = [...rest: T[], bad: ...U[]];`)).toMatchInlineSnapshot(
    `"type B = [...rest: T[], bad: ...U[]];"`,
  );
  expect(gen(`type C = [...rest?: T[]];`)).toMatchInlineSnapshot(`"type C = [...rest?: T[]];"`);

  const once = gen(`type A = [a: string?, b: ...T[]];`);
  expect(gen(once)).toBe(once);
});

test("an unnamed class declaration keeps its body through print", () => {
  expect(gen(`class { m() {} }\nconst after = 1;`)).toMatchInlineSnapshot(`
      "class {
        m() {}
      }
      const after = 1;"
    `);
  const once = gen(`class { m() {} }\nconst after = 1;`);
  expect(gen(once)).toBe(once);
});

test("an unnamed enum declaration keeps its members through print", () => {
  const source = `enum { A, B = A }\nconst after = 1;`;
  expect(gen(source)).toMatchInlineSnapshot(`
      "enum  {
        A,
        B = A
      }
      const after = 1;"
    `);
  const once = gen(source);
  expect(gen(once)).toBe(once);
});

test("an unnamed enum declaration keeps its comments through print", () => {
  const source = `enum /*c*/ { A }\nconst after = 1;`;
  expect(gen(source)).toMatchInlineSnapshot(`
      "enum  /*c*/ {
        A
      }
      const after = 1;"
    `);
  const once = gen(source);
  expect(gen(once)).toBe(once);
});

test("a detached private enum member name prints # and reparses", () => {
  const file = parse(`enum E { x = 1, y = 2 }`, { path: "input.ts" });
  const detached = structuredClone(file.program);
  const declaration = detached.body[0] as any;
  const member = declaration.body.members[0];
  member.id = {
    type: "PrivateIdentifier",
    name: "x",
    start: member.id.start,
    end: member.id.end,
  };

  const code = print(detached).code;
  expect(code).toContain("#x = 1");
  expect(code).toContain("y = 2");
  const again = parse(code, { path: "input.ts" });
  expect(again.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
    "An enum member cannot be named with a private identifier.",
  ]);
});

test("a missing initializer keeps its equals and commas through print", () => {
  const source = `let x = ;\nlet y = , z = 1;\nlet plain;`;
  expect(gen(source)).toMatchInlineSnapshot(`
      "let x = ;
      let y = , z = 1;
      let plain;"
    `);
  const once = gen(source);
  expect(gen(once)).toBe(once);
});

test("a missing initializer keeps a leading comment through print", () => {
  const source = `let x = /*c*/ ;`;
  expect(gen(source)).toMatchInlineSnapshot(`"let x = /*c*/ ;"`);
  const once = gen(source);
  expect(gen(once)).toBe(once);
});

test("a missing initializer at a block end keeps the block through print", () => {
  const source = `function f() { let x = }\nconst after = 1;`;
  expect(gen(source)).toMatchInlineSnapshot(`
      "function f() {
        let x = ;
      }
      const after = 1;"
    `);
  const once = gen(source);
  expect(gen(once)).toBe(once);
});

test("empty parentheses keep their ParenthesizedExpression in both paren modes", () => {
  const sources = [
    `let x = ();`,
    `f(());`,
    `[()];`,
    `const f = () => 1;`,
    `const x = (a, b);`,
  ];
  for (const preserveParens of [true, false]) {
    for (const source of sources) {
      expect(gen(source, {}, "input.js", { preserveParens })).toBe(source);
    }
  }
  const source = `let x = ();\nf(());\n[()];\nconst f = () => 1;\nconst sequence = (a, b);`;
  for (const preserveParens of [true, false]) {
    const file = parse(source, { path: "input.js", preserveParens });
    expect(print(structuredClone(file.program)).code).toBe(source);
  }
});

test("empty parentheses in TSX keep their expression container in both paren modes", () => {
  const source = `const x = <div>{()}</div>;`;
  for (const preserveParens of [true, false]) {
    expect(gen(source, {}, "input.tsx", { preserveParens })).toBe(source);
  }
});

test("a missing throw argument prints its placeholder and reparses", () => {
  const source = `throw ;\nconst after = 1;`;
  const file = parse(source, { path: "input.ts", semanticErrors: true });
  expect(print(file).code).toBe(source);
  const thrown = file.program.body[0] as any;
  expect(thrown.type).toBe("ThrowStatement");
  expect(thrown.argument).toMatchObject({ type: "Identifier", name: "", start: 6, end: 6 });

  const reparsed = parse(print(file).code, { path: "input.ts", semanticErrors: true });
  expect(reparsed.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
    "Expected an expression, but found ';'",
  ]);
  expect(reparsed.program.body.map((node) => node.type)).toEqual([
    "ThrowStatement",
    "VariableDeclaration",
  ]);
});

test("a missing comma operand keeps its sequence in both paren modes", () => {
  const sources: [string, string][] = [
    [`let x = (a,);`, `let x = (a, );`],
    [`let x = (a, b,);`, `let x = (a, b, );`],
    [`(a,);`, `(a, );`],
    [`function f() { return (a,); }`, `function f() {\n  return (a, );\n}`],
    [`if ((a,)) {}`, `if ((a, )) {}`],
    [`function f([(a,)]) {}`, `function f([(a, )]) {}`],
    [`function f(x = (a,)) {}`, `function f(x = (a, )) {}`],
    [`f((a,));`, `f((a, ));`],
    [`[(a,)];`, `[(a, )];`],
  ];
  for (const preserveParens of [true, false]) {
    for (const [source, expected] of sources) {
      expect(gen(source, {}, "input.js", { preserveParens })).toBe(expected);
    }
  }
});

test("legal trailing comma lists do not become missing comma operands", () => {
  const source = `f(a,);\nconst arrow = (a,) => a;\nconst array = [a,];\nconst real = (a, b);`;
  for (const preserveParens of [true, false]) {
    expect(gen(source, {}, "input.js", { preserveParens })).toBe(
      `f(a);\nconst arrow = (a) => a;\nconst array = [a];\nconst real = (a, b);`,
    );
  }
});

test("a long trailing-comma list keeps its missing operand", () => {
  const names = Array.from({ length: 64 }, (_, index) => `value${index}`);
  const source = `let x = (${names.join(", ")},);`;
  const expected = `let x = (${names.join(", ")}, );`;
  for (const preserveParens of [true, false]) {
    expect(gen(source, {}, "input.js", { preserveParens })).toBe(expected);
    const file = parse(source, { path: "input.js", preserveParens, semanticErrors: true });
    const declaration = file.program.body[0] as any;
    const sequence = declaration.declarations[0].init.expression;
    expect(sequence.type).toBe("SequenceExpression");
    expect(sequence.expressions).toHaveLength(65);
    expect(sequence.expressions[64]).toMatchObject({ type: "Identifier", name: "" });
  }
});

test("a confirmed arrow keeps a typed parameter with a missing default", () => {
  const sources = [
    `const f = (a, x: number = ) => x;`,
    `const g = (x: number = ) => x;`,
    `const h = async (a, x: number = ) => x;`,
  ];
  for (const preserveParens of [true, false]) {
    for (const source of sources) {
      expect(gen(source, {}, "input.ts", { preserveParens })).toBe(source);
    }
  }
});

test("a missing arrow default keeps its attached comment", () => {
  expect(gen(`const f = (a, x: number = /*c*/) => x;`)).toBe(
    `const f = (a, x: number = /*c*/ ) => x;`,
  );
});

test("a confirmed arrow keeps a direct parameter with a missing type", () => {
  const sources: [string, string][] = [
    [`const f = (x:) => x;`, `const f = (x: ) => x;`],
    [`const f = (a, x:) => x;`, `const f = (a, x: ) => x;`],
    [`const f = (x?:) => x;`, `const f = (x?: ) => x;`],
    [`const f = async (x:) => x;`, `const f = async (x: ) => x;`],
    [`const f = <T>(x:) => x;`, `const f = <T,>(x: ) => x;`],
    [`const f = (a, x: /*c*/) => x;`, `const f = (a, x: /*c*/ ) => x;`],
  ];
  for (const preserveParens of [true, false]) {
    for (const [source, expected] of sources) {
      expect(gen(source, {}, "input.ts", { preserveParens })).toBe(expected);
    }
  }
});

test("a missing arrow parameter type does not widen to its controls", () => {
  expect(gen(`const f = (x:): T => x;`)).toBe(`const f = (): T => x;`);
  expect(gen(`function f(x:) {}`)).toBe(`function f() {}`);
  expect(gen(`const f = ({ x }: ) => x;`)).toBe(`const f = () => x;`);
  expect(gen(`const f = (...x:) => x;`)).toBe(`const f = () => x;`);
  expect(gen(`const f = (x: A<) => x;`)).toBe(`const f = (x: A) => x;`);
});

test("a zero-width real unknown type still prints", () => {
  const unknown = b.TSUnknownKeyword({});
  expect([unknown.start, unknown.end]).toEqual([0, 0]);
  const annotation = b.TSTypeAnnotation({ typeAnnotation: unknown });
  expect([annotation.start, annotation.end]).toEqual([0, 0]);
  expect(print(annotation).code).toBe(": unknown");
});

test("a partial or untyped arrow default stays on the parent path", () => {
  expect(gen(`const f = (a, x: number = a + ) => x;`)).toBe(`const f = (a) => x;`);
  expect(gen(`const g = (a, x = ) => x;`)).toBe(`const g = (a) => x;`);
});

test("a missing comma operand survives detached print and keeps comments and maps", () => {
  const source = `let x = (a, /*c*/);\nfunction f() { return (a,); }`;
  for (const preserveParens of [true, false]) {
    const file = parse(source, {
      path: "input.ts",
      attachComments: true,
      preserveParens,
      semanticErrors: true,
    });
    const printed = print(structuredClone(file.program)).code;
    expect(printed).toContain("/*c*/");
    expect(printed).toContain("a,");
    const reparsed = parse(printed, {
      path: "input.ts",
      attachComments: true,
      preserveParens,
      semanticErrors: true,
    });
    expect(reparsed.diagnostics.map((diagnostic) => diagnostic.message)).toEqual(
      file.diagnostics.map((diagnostic) => diagnostic.message),
    );
    expect(print(reparsed).code).toBe(printed);
    expect(print(file, { sourceMap: true }).map).not.toBeNull();
  }
});

test("a missing throw argument keeps its attached comments through print", () => {
  expect(gen(`throw /*c*/ ;\nconst after = 1;`)).toMatchInlineSnapshot(`
    "throw /*c*/ ;
    const after = 1;"
  `);
  expect(gen(`throw // c\nnext();`)).toMatchInlineSnapshot(`
    "throw ; // c
    next();"
  `);
});

test("a line-break throw keeps the next statement and prints one normalized throw", () => {
  const source = `function f() {\n  throw\n  @dec class C {}\n  after();\n}`;
  const file = parse(source, { path: "input.ts", semanticErrors: true });
  expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
    "Line break not permitted after 'throw'",
  ]);
  expect(print(file).code).toMatchInlineSnapshot(`
    "function f() {
      throw ;
      @dec
      class C {}
      after();
    }"
  `);
  const reparsed = parse(print(file).code, { path: "input.ts", semanticErrors: true });
  expect(reparsed.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
    "Expected an expression, but found ';'",
  ]);
  const fn = reparsed.program.body[0] as any;
  expect(fn.body.body.map((node: any) => node.type)).toEqual([
    "ThrowStatement",
    "ClassDeclaration",
    "ExpressionStatement",
  ]);
});

test("a real semicolon after a line-break throw normalizes into the statement", () => {
  const source = `function f(){ throw\n;\n after(); }`;
  const file = parse(source, { path: "input.ts", semanticErrors: true });
  expect(print(file).code).toMatchInlineSnapshot(`
    "function f() {
      throw ;
      after();
    }"
  `);
  const fn = file.program.body[0] as any;
  const thrown = fn.body.body[0];
  expect(thrown.type).toBe("ThrowStatement");
  expect(thrown.end).toBe(source.indexOf(";") + 1);
  const reparsed = parse(print(file).code, { path: "input.ts", semanticErrors: true });
  expect(reparsed.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
    "Expected an expression, but found ';'",
  ]);
});

test("a legal throw and an empty return keep their existing print shape", () => {
  const source = `function f(){ throw value; return; }`;
  expect(gen(source)).toMatchInlineSnapshot(`
    "function f() {
      throw value;
      return;
    }"
  `);
});

test("a missing computed index keeps its brackets through print", () => {
  const source = `obj[];\nobj[] = 1;\nobj[]++;\na?.[];\n(obj[]);\n[obj[]];\ntype T = A[];`;
  expect(gen(source)).toMatchInlineSnapshot(`
      "obj[];
      obj[] = 1;
      obj[]++;
      a?.[];
      (obj[]);
      [obj[]];
      type T = A[];"
    `);
  const once = gen(source);
  expect(gen(once)).toBe(once);
});

test("a missing computed index keeps its comment through print", () => {
  const source = `obj[ /*c*/ ];`;
  expect(gen(source)).toMatchInlineSnapshot(`"obj[ /*c*/ ];"`);
  const once = gen(source);
  expect(gen(once)).toBe(once);
});

test("a missing computed index in TSX keeps its expression container", () => {
  const source = `<div>{obj[]}</div>;`;
  expect(gen(source, {}, "input.tsx")).toMatchInlineSnapshot(`"<div>{obj[]}</div>;"`);
  const once = gen(source, {}, "input.tsx");
  expect(gen(once, {}, "input.tsx")).toBe(once);
});

test("a misplaced deferred clause keeps its phase and specifiers through print", () => {
  const shape = (source: string) => {
    const decl = parse(source, { path: "input.ts" }).program.body.filter(is.ImportDeclaration)[0]!;
    return {
      phase: decl.phase,
      specifiers: decl.specifiers.map((s) => [s.type, s.local.name]),
    };
  };
  for (const [source, phase] of [
    [`import defer { foo } from "m";`, "defer"],
    [`import defer bar from "m";`, "defer"],
    [`import defer baz, { a } from "m";`, "defer"],
    [`import defer from from "m";`, "defer"],
    [`import defer from "m";`, null],
  ] as const) {
    const once = gen(source);
    // print 是 reparse 的不动点，且 reparse 仍分辨 defer 相位与原有 specifier
    expect(gen(once)).toBe(once);
    expect(shape(once)).toEqual(shape(source));
    expect(shape(once).phase).toBe(phase);
  }
});

test("an empty deferred clause keeps its clause through print", () => {
  const shape = (source: string) => {
    const decl = parse(source, { path: "input.ts" }).program.body.filter(is.ImportDeclaration)[0]!;
    return {
      phase: decl.phase,
      specifiers: decl.specifiers.map((s) => [s.type, s.local.name]),
    };
  };
  // 空 named clause：print→reparse 保住相位与空 specifiers，不再塌成 side-effect
  expect(gen(`import defer {} from "m";`)).toMatchInlineSnapshot(
    `"import defer {} from \"m\";"`,
  );
  const once = gen(`import defer {} from "m";`);
  expect(gen(once)).toBe(once);
  expect(shape(once)).toEqual({ phase: "defer", specifiers: [] });

  // detached 空 named（无 defer）：print→reparse 的 AST 不变（空 clause 不留节点）
  expect(shape(`import {} from "m";`)).toEqual({ phase: null, specifiers: [] });
  expect(shape(gen(`import {} from "m";`))).toEqual(shape(`import {} from "m";`));

  // 真实 namespace / side-effect 对照：clause 不长出来、side-effect 不变形
  expect(gen(`import defer * as ns from "m";`)).toMatchInlineSnapshot(
    `"import defer * as ns from \"m\";"`,
  );
  expect(shape(gen(`import defer * as ns from "m";`))).toEqual({
    phase: "defer",
    specifiers: [["ImportNamespaceSpecifier", "ns"]],
  });
  expect(gen(`import "m";`)).toBe(`import "m";`);

  // source 相位不收窄打印：builder 构造的 source+空表保持既有输出，不承诺 reparse
  const source = b.Literal({ value: "m", raw: `"m"` });
  if (!is.StringLiteral(source)) throw new Error("expected a string literal");
  expect(
    print(b.ImportDeclaration({ phase: "source", specifiers: [], source })).code,
  ).toBe(`import source "m";`);

  // 真实合法 source 对照：文本与往返均不变
  expect(gen(`import source foo from "m";`)).toBe(`import source foo from "m";`);
  expect(shape(gen(`import source foo from "m";`))).toEqual({
    phase: "source",
    specifiers: [["ImportDefaultSpecifier", "foo"]],
  });
});

test("a recovered empty JSX attribute round-trips through print", () => {
  const parseJsx = (source: string) => parse(source, { path: "input.jsx", attachComments: true });
  const shape = (program: Program) => {
    const containers: string[] = [];
    walk(program, {
      enter(node) {
        if (is.JSXExpressionContainer(node)) containers.push(node.expression.type);
      },
    });
    return containers;
  };
  for (const source of [`<X a={} b="1" />;`, `<X a={/* c */} />;`, `<X>{/* c */}</X>;`]) {
    // detached plain AST：structuredClone 后打印再重解析，不依赖源码侧状态
    const detached = structuredClone(parseJsx(source).program);
    const once = print(detached).code;
    const again = parseJsx(once);
    expect(gen(once, {}, "input.jsx")).toBe(once);
    expect(shape(again.program)).toEqual(shape(detached));
    expect(shape(again.program)).toEqual(["JSXEmptyExpression"]);
    expect(again.diagnostics.length).toBe(parseJsx(source).diagnostics.length);
  }

  // 注释仍在属性的花括号内（文本级），合法子节点注释对照零诊断
  const commented = print(structuredClone(parseJsx(`<X a={/* c */} />;`).program)).code;
  expect(commented).toContain(`a={/* c */}`);
  const child = print(structuredClone(parseJsx(`<X>{/* c */}</X>;`).program)).code;
  expect(child).toContain(`{/* c */}`);
  expect(parseJsx(child).diagnostics).toEqual([]);

  // 缺值/未闭合对照：行为原样，不造空容器节点
  for (const source of [`<X a= />;`, `<X a={`]) {
    const { program, diagnostics } = parseJsx(source);
    expect(diagnostics.length).toBeGreaterThan(0);
    expect(shape(program)).toEqual([]);
  }
});

test("an invalid update operand keeps its tree across parens modes and formats", () => {
  // pp 两档 × pretty/compact/minify：嵌套同异号前后置全形状（operator/prefix/operand/
  // 后继语句）逐一对上，复杂操作数不成另一棵树；句首 object/function/class 括号与
  // cast 合法/非法路线一并核验
  const cases: [string, string, string][] = [
    [`(a++)++;\nconst after = 1;`, `(a++)++;\nconst after = 1;`, `(a++)++;\nconst after = 1;`],
    [`(++a)++;\nconst after = 1;`, `(++a)++;\nconst after = 1;`, `(++a)++;\nconst after = 1;`],
    [`(a--)--;\nconst after = 1;`, `(a--)--;\nconst after = 1;`, `(a--)--;\nconst after = 1;`],
    [`(a++)--;\nconst after = 1;`, `(a++)--;\nconst after = 1;`, `(a++)--;\nconst after = 1;`],
    [`++(a--);\nconst after = 1;`, `++(a--);\nconst after = 1;`, `++a--;\nconst after = 1;`],
    [`++(a++);\nconst after = 1;`, `++(a++);\nconst after = 1;`, `++a++;\nconst after = 1;`],
    [`((a++)++)++;\nconst after = 1;`, `((a++)++)++;\nconst after = 1;`, `((a++)++)++;\nconst after = 1;`],
    [`++(++a);\nconst after = 1;`, `++(++a);\nconst after = 1;`, `++ ++a;\nconst after = 1;`],
    [`(a + b)++;\nconst after = 1;`, `(a + b)++;\nconst after = 1;`, `(a + b)++;\nconst after = 1;`],
    [`++(a, b);\nconst after = 1;`, `++(a, b);\nconst after = 1;`, `++(a, b);\nconst after = 1;`],
    [`obj?.x++;\nconst after = 1;`, `obj?.x++;\nconst after = 1;`, `obj?.x++;\nconst after = 1;`],
    [`f()++;\nconst after = 1;`, `f()++;\nconst after = 1;`, `f()++;\nconst after = 1;`],
    [`1++;\nconst after = 1;`, `1++;\nconst after = 1;`, `1++;\nconst after = 1;`],
    [`(x as T)++;\nconst after = 1;`, `(x as T)++;\nconst after = 1;`, `(x as T)++;\nconst after = 1;`],
    [`(1 as T)++;\nconst after = 1;`, `(1 as T)++;\nconst after = 1;`, `(1 as T)++;\nconst after = 1;`],
    [`({ a: 1 })++;\nconst after = 1;`, `({ a: 1 })++;\nconst after = 1;`, `({ a: 1 })++;\nconst after = 1;`],
    [
      `(function () {})++;\nconst after = 1;`,
      `(function() {})++;\nconst after = 1;`,
      `(function() {})++;\nconst after = 1;`,
    ],
    [`(class {})++;\nconst after = 1;`, `(class {})++;\nconst after = 1;`, `(class {})++;\nconst after = 1;`],
  ];
  const layouts: PrintOptions[] = [{}, { format: "compact" }, { minify: true }];
  // 全形状：operator | pre/postfix | 直接操作数形态（递归嵌套各有独立行）
  const shapesOf = (program: Program) =>
    nodesOf(program, "UpdateExpression").map(
      (u) => `${u.operator}|${u.prefix ? "pre" : "post"}|${u.argument.type}`,
    );
  for (const preserveParens of [true, false]) {
    const parseOptions: ParseOptions = { lang: "ts", preserveParens };
    for (const [source, printedOn, printedOff] of cases) {
      const expected = preserveParens ? printedOn : printedOff;
      const { program } = parse(source, parseOptions);
      expect(print(program).code, source).toBe(expected);
      const shapes = shapesOf(program);
      expect(shapes.length, source).toBeGreaterThan(0);
      for (const options of layouts) {
        const code = print(program, options).code;
        const reparsed = parse(code, parseOptions);
        expect(astDiffPath(program, reparsed.program), code).toBeNull();
        expect(shapesOf(reparsed.program), code).toEqual(shapes);
        expect(reparsed.program.body.at(-1)?.type, code).toBe("VariableDeclaration");
      }
      // 脱离源码：清掉 raw 词法后打印仍从值还原，输出不变
      const detached = structuredClone(program);
      walk(detached, {
        enter(node) {
          const holder = node as { raw?: unknown };
          if (typeof holder.raw === "string") holder.raw = "";
        },
      });
      expect(print(detached).code, source).toBe(expected);
    }
  }
});

test("an await operand outside async prints at unary precedence", () => {
  expect(
    gen(`function f() {
  return await work<T>() as T;
}`),
  ).toMatchInlineSnapshot(`
    "function f() {
      return await work<T>() as T;
    }"
  `);

  const fallback = `const g = (x = await work()) => x;`;
  expect(gen(fallback, {}, "input.js", { sourceType: "script" })).toMatchInlineSnapshot(`"const g = (x = await work()) => x;"`);
  expect(gen(fallback, { minify: true }, "input.js", { sourceType: "script" })).toMatchInlineSnapshot(`"const g=(x=await work())=>x"`);
});

test("regexp heritage recovery prints without adding parentheses under preserveParens:false", () => {
  const parseOptions: ParseOptions = { lang: "ts", preserveParens: false };
  const cases: [source: string, printed: string, diagnostics: number][] = [
    ["interface I extends /re/ {}", "interface I extends /re/ {}", 1],
    ["interface I extends /re/ { x: number }", "interface I extends /re/ {\n  x: number;\n}", 1],
    ["interface I extends /a\\/b/gi { x: number }", "interface I extends /a\\/b/gi {\n  x: number;\n}", 1],
    ["interface I extends A, /re/, B { x: number }", "interface I extends A, /re/, B {\n  x: number;\n}", 1],
    ["interface I extends /re/?.x {}", "interface I extends /re/?.x {}", 1],
    ["interface I extends /re/! {}", "interface I extends /re/! {}", 1],
    [
      "interface I extends /re/ { x: number }\nconst after = (B);",
      "interface I extends /re/ {\n  x: number;\n}\nconst after = B;",
      1,
    ],
  ];
  for (const [source, expected, diagnostics] of cases) {
    const file = parse(source, parseOptions);
    expect(file.diagnostics.length).toBe(diagnostics);
    expect(print(file).code).toBe(expected);
    expect(print(structuredClone(file.program)).code).toBe(expected);
    const reparsed = parse(expected, parseOptions);
    expect(reparsed.diagnostics.map((d) => d.message)).toEqual(
      file.diagnostics.map((d) => d.message),
    );
    expect(print(reparsed).code).toBe(expected);
  }
});

test("private break/continue labels print # through detached and built AST", () => {
  const source = `x: {
  break #x;
}
x: {
  continue #x;
}`;
  const file = parse(source, { path: "input.ts" });
  expect(print(file).code).toBe(source);
  expect(print(structuredClone(file.program)).code).toBe(source);

  const built = b.Program({
    sourceType: "module",
    body: [
      b.BreakStatement({ label: b.Identifier({ name: "#x" }) }),
      b.ContinueStatement({ label: b.Identifier({ name: "#x" }) }),
    ],
  });
  expect(print(built).code).toBe("break #x;\ncontinue #x;");
});

test("interface private member keys print # through detached AST", () => {
  const source = `interface I {\n  #p: number;\n  #m<T>(x: T): T;\n  x: number;\n}`;
  const file = parse(source, { path: "input.ts" });
  expect(print(file).code).toBe(source);
  expect(print(structuredClone(file.program)).code).toBe(source);
});

test("a partial program function body at EOF prints its closing brace", () => {
  const cases: [source: string, printed: string][] = [
    ["function f() {\n let x=1;", "function f() {\n  let x = 1;\n}"],
    [
      "function f<T>(a: T): T {\n let x=1;",
      "function f<T>(a: T): T {\n  let x = 1;\n}",
    ],
  ];
  for (const [source, printed] of cases) {
    const file = parse(source, { lang: "ts", analyze: true, semanticErrors: true });
    expect(print(file).code).toBe(printed);
    expect(print(structuredClone(file.program)).code).toBe(printed);
    const reparsed = parse(printed, { lang: "ts", analyze: true, semanticErrors: true });
    expect(reparsed.diagnostics).toEqual([]);
    expect(print(reparsed).code).toBe(printed);
  }
});

test("editing a structuredClone of a recovered program function stays printable", () => {
  const file = parse("function f() {\n let x=1;", { lang: "ts", analyze: true, semanticErrors: true });
  const program = structuredClone(file.program);
  const declaration = program.body[0] as any;
  declaration.id.name = "renamed";
  declaration.body.body[0].declarations[0].id.name = "value";
  expect(print(program).code).toBe("function renamed() {\n  let value = 1;\n}");
  expect(print(file).code).toBe("function f() {\n  let x = 1;\n}");
});
