import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { Core, parse, print, type ParseOptions } from "yuku";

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

describe("await operand recovery", () => {
  test("reports at await once without a module reserved-word duplicate", () => {
    for (const sourceType of ["script", "module"] as const) {
      const source = "function f() { return await work(); }";
      const file = parse(source, { sourceType });
      expect(file.diagnostics, sourceType).toHaveLength(1);
      const diagnostic = file.diagnostics[0]!;
      expect(diagnostic.message).toBe(
        "'await' cannot be used as an operator in this context",
      );
      expect([diagnostic.start, diagnostic.end]).toEqual([
        source.indexOf("await"),
        source.indexOf("await") + 5,
      ]);
    }
  });
});

describe("rest parameter trailing comma recovery", () => {
  const commaAfterRest = (source: string) => {
    const rest = source.indexOf("...xs");
    return source.indexOf(",", rest);
  };
  const coverInitMessage =
    "An '=' can only follow a property name when the containing object literal is part of a destructuring pattern";

  test("keeps TS and JS functions, their bodies, outer code, and bindings", () => {
    for (const lang of ["js", "ts"] as const) {
      const source =
        lang === "ts"
          ? 'function f(a = "😀", ...xs: number[],) { return xs; }\nafter();'
          : 'function f(a = "😀", ...xs,) { return xs; }\nafter();';
      const file = parse(source, { lang, analyze: true });
      const comma = commaAfterRest(source);
      expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), lang).toEqual([
        [comma, comma + 1, "A rest parameter cannot have a trailing comma"],
      ]);
      expect(file.program.body.map((node) => node.type), lang).toEqual([
        "FunctionDeclaration",
        "ExpressionStatement",
      ]);
      const fn = file.program.body[0] as any;
      expect(fn.body.body.map((node: any) => node.type), lang).toEqual(["ReturnStatement"]);
      expect(fn.params.map((param: any) => param.type), lang).toEqual([
        "AssignmentPattern",
        "RestElement",
      ]);
      expect(file.bindings.map((binding) => binding.name), lang).toEqual(["f", "a", "xs"]);
      expect(
        file.references.find((reference) => reference.name === "xs")?.binding?.name,
        lang,
      ).toBe("xs");
    }
  });

  test("anchors the comma through astral text, comments, newlines, and tokens on or off", () => {
    for (const lang of ["js", "ts"] as const) {
      const source =
        lang === "ts"
          ? 'const f = (a: "😀", ...xs: number[], // trailing\n) => xs;\nafter();'
          : 'const f = (a = "😀", ...xs, // trailing\n) => xs;\nafter();';
      const comma = commaAfterRest(source);
      for (const tokens of [false, true] as const) {
        const file = parse(source, { lang, tokens });
        expect(
          file.diagnostics.map((d) => [d.start, d.end, d.message]),
          `${lang} tokens=${tokens}`,
        ).toEqual([[comma, comma + 1, "A rest parameter cannot have a trailing comma"]]);
        expect(
          file.comments.map((comment) => comment.value),
          `${lang} tokens=${tokens}`,
        ).toEqual([" trailing"]);
        expect(file.program.body, `${lang} tokens=${tokens}`).toHaveLength(2);
        expect(
          (file.program.body[0] as any).declarations[0].init.type,
          `${lang} tokens=${tokens}`,
        ).toBe("ArrowFunctionExpression");
      }
    }
  });

  test("keeps parent failures for non-last rest and non-arrow parentheses", () => {
    const failures: [string, "js" | "ts", string, "rest" | "element" | "cover"][] = [
      [
        "function f(...xs, y) { return y; }",
        "ts",
        "A rest parameter must be last in a parameter list",
        "rest",
      ],
      [
        "function f(...xs, ...ys) {}",
        "ts",
        "A rest parameter must be last in a parameter list",
        "rest",
      ],
      [
        "function f(...xs, y,) { return y; }",
        "ts",
        "A rest parameter must be last in a parameter list",
        "rest",
      ],
      [
        "const f = (...xs, y) => y;",
        "js",
        "A rest parameter cannot have a trailing comma",
        "element",
      ],
      [
        "const f = (...xs, y, z) => z;",
        "js",
        "A rest parameter must be last in a parameter list",
        "element",
      ],
      [
        "const f = (...xs, ...ys) => ys;",
        "js",
        "A rest parameter cannot have a trailing comma",
        "element",
      ],
      [
        "const f = (...xs: number[], y: number) => y;",
        "ts",
        "A rest parameter must be last in a parameter list",
        "rest",
      ],
      ["(...xs,);", "js", "A parenthesized expression cannot have a trailing comma", "cover"],
      ["(...xs, y);", "js", "A parenthesized expression cannot have a trailing comma", "cover"],
    ];
    for (const [source, lang, message, kind] of failures) {
      const file = parse(source, { lang });
      const rest = source.indexOf("...xs");
      const start = kind === "cover" ? source.indexOf("(") : rest;
      const end =
        kind === "cover"
          ? source.lastIndexOf(")") + 1
          : kind === "rest"
            ? source.indexOf(",", rest) + 1
            : rest + "...xs".length;
      expect(file.program.body, source).toHaveLength(0);
      expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual([
        [start, end, message],
      ]);
    }
  });

  test("keeps parent diagnostics for invalid rest targets, destructuring, and earlier errors", () => {
    const cases: [string, "js" | "ts", [number, number, string][]][] = [
      [
        "const f = (...if,) => 1;",
        "js",
        [
          [14, 16, "'if' is a reserved word and cannot be used as an identifier"],
          [11, 16, "A rest parameter cannot have a trailing comma"],
        ],
      ],
      [
        "const f = (a = obj[], ...xs,) => xs;",
        "js",
        [
          [19, 20, "Expected an expression, but found ']'"],
          [22, 27, "A rest parameter cannot have a trailing comma"],
        ],
      ],
      [
        "const f = (1, ...xs,) => xs;",
        "js",
        [
          [11, 12, "Binding patterns can only contain identifiers and nested patterns"],
          [14, 19, "A rest parameter cannot have a trailing comma"],
        ],
      ],
      [
        "const f = (...1,) => 1;",
        "js",
        [
          [14, 15, "Binding patterns can only contain identifiers and nested patterns"],
          [11, 15, "A rest parameter cannot have a trailing comma"],
        ],
      ],
      [
        "const f = (...a = [],) => a;",
        "js",
        [
          [11, 20, "A rest element cannot have an initializer"],
          [11, 20, "A rest parameter cannot have a trailing comma"],
        ],
      ],
      [
        "const f = (...(a),) => a;",
        "js",
        [
          [14, 17, "Parentheses are not allowed in binding patterns"],
          [11, 17, "A rest parameter cannot have a trailing comma"],
        ],
      ],
      [
        "const f = (...a.b,) => a;",
        "js",
        [
          [14, 17, "Member expressions are not allowed in binding patterns"],
          [11, 17, "A rest parameter cannot have a trailing comma"],
        ],
      ],
      [
        "const f = (...[a],) => a;",
        "js",
        [[11, 17, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "const f = (...{a},) => a;",
        "js",
        [[11, 17, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "function f(...[a.b],) {}",
        "ts",
        [
          [15, 18, "Member expressions are not allowed in binding patterns"],
          [11, 20, "A rest parameter cannot have a trailing comma"],
        ],
      ],
      [
        "function f([a.b], ...xs,) {}",
        "ts",
        [
          [12, 15, "Member expressions are not allowed in binding patterns"],
          [18, 24, "A rest parameter cannot have a trailing comma"],
        ],
      ],
      [
        "function f(...[a],) {}",
        "ts",
        [[11, 18, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "function f(...{a},) {}",
        "ts",
        [[11, 18, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "function f(...1,) {}",
        "ts",
        [
          [14, 15, "Expected an identifier or a destructuring pattern, but found '1'"],
          [14, 15, "Expected ')' to close the parameter list, but found '1'"],
        ],
      ],
      [
        "function f(...a = [],) {}",
        "ts",
        [[16, 17, "Expected ')' to close the parameter list, but found '='"]],
      ],
    ];
    for (const [source, lang, expected] of cases) {
      const file = parse(source, { lang });
      expect(file.program.body, source).toHaveLength(0);
      expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual(expected);
    }
  });

  test("keeps parent behavior for deferred cover-initialized-name diagnostics", () => {
    const source = "(a={x=1},...xs,)=>xs";
    const file = parse(source, { lang: "js" });
    expect(file.program.body, source).toHaveLength(0);
    expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual([
      [9, 14, "A rest parameter cannot have a trailing comma"],
      [
        4,
        7,
        coverInitMessage,
      ],
    ]);
  });

  test("does not let a pending outer cover-init diagnostic suppress a later recoverable rest comma", () => {
    const source = "({x=1});\nconst f = (...xs,) => xs;";
    const file = parse(source, { lang: "js" });
    const comma = commaAfterRest(source);
    expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual([
      [comma, comma + 1, "A rest parameter cannot have a trailing comma"],
      [
        2,
        5,
        coverInitMessage,
      ],
    ]);
    expect(file.program.body.map((node) => node.type), source).toEqual([
      "ExpressionStatement",
      "VariableDeclaration",
    ]);
  });

  test("allows recovery after local destructuring defaults consume cover-init names", () => {
    const source = "const f = ({x=1}, ...xs,) => xs;";
    const file = parse(source, { lang: "js" });
    const comma = commaAfterRest(source);
    expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual([
      [comma, comma + 1, "A rest parameter cannot have a trailing comma"],
    ]);
    expect(file.program.body, source).toHaveLength(1);
  });

  test("keeps parent behavior for formal delayed cover-initialized-name diagnostics", () => {
    const cases: [string, [number, number, string][], number][] = [
      [
        "function f(a={x=1},...xs,) {}",
        [
          [19, 25, "A rest parameter cannot have a trailing comma"],
          [14, 17, coverInitMessage],
        ],
        0,
      ],
      ["function f(a={x=1},...xs) {}", [[14, 17, coverInitMessage]], 1],
    ];
    for (const [source, expected, body] of cases) {
      const file = parse(source, { lang: "ts" });
      expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual(expected);
      expect(file.program.body, source).toHaveLength(body);
    }
  });

  test("does not let a pending outer cover-init diagnostic suppress a later formal rest comma", () => {
    const source = "({x=1});\nfunction f(...xs,) {}";
    const file = parse(source, { lang: "ts" });
    const comma = commaAfterRest(source);
    expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual([
      [comma, comma + 1, "A rest parameter cannot have a trailing comma"],
      [2, 5, coverInitMessage],
    ]);
    expect(file.program.body.map((node) => node.type), source).toEqual([
      "ExpressionStatement",
      "FunctionDeclaration",
    ]);
  });

  test("allows formal recovery after local destructuring defaults consume cover-init names", () => {
    const source = "function f({x=1},...xs,) {}";
    const file = parse(source, { lang: "ts" });
    const comma = commaAfterRest(source);
    expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual([
      [comma, comma + 1, "A rest parameter cannot have a trailing comma"],
    ]);
    expect(file.program.body, source).toHaveLength(1);
  });

  test("does not let an earlier diagnostic suppress a later recoverable rest comma", () => {
    const cases = [
      [
        "js",
        "const bad = ;\nconst f = (...xs,) => xs;",
        ["VariableDeclaration", "VariableDeclaration"],
      ],
      [
        "ts",
        "const bad = ;\nfunction f(...xs,) { return xs; }",
        ["VariableDeclaration", "FunctionDeclaration"],
      ],
    ] as const;
    for (const [lang, source, body] of cases) {
      const file = parse(source, { lang });
      const firstSemicolon = source.indexOf(";");
      const comma = commaAfterRest(source);
      expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual([
        [firstSemicolon, firstSemicolon + 1, "Expected an expression, but found ';'"],
        [comma, comma + 1, "A rest parameter cannot have a trailing comma"],
      ]);
      expect(file.program.body.map((node) => node.type), source).toEqual([...body]);
    }
  });

  test("recovers confirmed TS/TSX arrow commas, including async and generic", () => {
    const cases = [
      ["const f = (...xs,) => xs;", "ts"],
      ["const f = (...xs,) => xs;", "tsx"],
      ["const f = async (...xs,) => xs;", "ts"],
      ["const f = async (...xs,) => xs;", "tsx"],
      ["const f = <T>(...xs,) => xs;", "ts"],
      ["const f = <T,>(...xs,) => xs;", "tsx"],
      ["const f = async (...xs: number[],) => xs;", "ts"],
      ["const f = <T>(...xs: T[],) => xs;", "ts"],
      ["const f = (...xs, /*\n*/) => xs;", "ts"],
      ["const f = (...xs, // c\n) => xs;", "ts"],
    ] as const;
    for (const [source, lang] of cases) {
      const file = parse(source, { lang });
      const comma = commaAfterRest(source);
      expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual([
        [comma, comma + 1, "A rest parameter cannot have a trailing comma"],
      ]);
      expect(file.program.body, source).toHaveLength(1);
    }
  });

  test("recovers declared function and method lists", () => {
    const cases = [
      "const f = function (...xs,) {};",
      "class C { m(...xs,) {} }",
      "const o = { m(...xs,) {} };",
    ];
    for (const source of cases) {
      const file = parse(source, { lang: "ts" });
      const comma = commaAfterRest(source);
      expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual([
        [comma, comma + 1, "A rest parameter cannot have a trailing comma"],
      ]);
      expect(file.program.body, source).toHaveLength(1);
    }
  });

  test("keeps parent failures for unconfirmed TS arrows, incomplete lists, and return types", () => {
    const cases: [string, [number, number, string][]][] = [
      [
        "const f = (...xs,)\n=> xs;",
        [[11, 17, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "const f = (...xs,) /*\n*/ => xs;",
        [[11, 17, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "const f = (...xs: number[],);",
        [[11, 27, "A rest parameter cannot have a trailing comma"]],
      ],
      ["const f = (...xs,);", [[11, 17, "A rest parameter cannot have a trailing comma"]]],
      [
        "const f = (...xs,): number => 1;",
        [[11, 17, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "const f = async (...xs,): Promise<number> => 1;",
        [[24, 25, "Expected ';' after the statement, but found ':'"]],
      ],
      [
        "const f = <T>(...xs,): T => xs;",
        [[13, 21, "A parenthesized expression cannot have a trailing comma"]],
      ],
      [
        "const f = async (...xs: number[],): Promise<number> => 1;",
        [[22, 23, "Expected an expression, but found ':'"]],
      ],
      [
        "const f = <T>(...xs: T[],): T => xs;",
        [[19, 20, "Expected an expression, but found ':'"]],
      ],
      [
        "const f = (...xs,",
        [[11, 17, "A rest parameter must be last in a parameter list"]],
      ],
    ];
    for (const [source, expected] of cases) {
      const file = parse(source, { lang: "ts", analyze: true });
      expect(file.program.body, source).toHaveLength(0);
      expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual(expected);
      expect(file.bindings, source).toEqual([]);
      expect(file.scopes.map((scope) => scope.kind), source).toEqual(["global", "module"]);
    }
  });

  test("keeps parent failures for signature parameter lists", () => {
    const cases: [string, [number, number, string][]][] = [
      [
        "type F = (...xs: number[],) => void;",
        [[10, 26, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "interface I { m(...xs: number[],): void; }",
        [[16, 32, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "interface I { (...xs: number[],): void; }",
        [[15, 31, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "type C = new (...xs: number[],) => object;",
        [[14, 30, "A rest parameter cannot have a trailing comma"]],
      ],
    ];
    for (const [source, expected] of cases) {
      const file = parse(source, { lang: "ts", analyze: true });
      expect(file.program.body, source).toHaveLength(0);
      expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual(expected);
      expect(file.bindings, source).toEqual([]);
      expect(file.scopes.map((scope) => scope.kind), source).toEqual(["global", "module"]);
    }
  });

  test("keeps parent behavior for bodyless, unclosed, and invalid-body rest lists", () => {
    const cases: [string, "js" | "ts", [number, number, string][]][] = [
      [
        "function f(...xs,); after();",
        "js",
        [[11, 17, "A rest parameter cannot have a trailing comma"]],
      ],
      ["function f(...xs,)", "js", [[11, 17, "A rest parameter cannot have a trailing comma"]]],
      ["function f(...xs,) {", "js", [[11, 17, "A rest parameter cannot have a trailing comma"]]],
      [
        "const f = function (...xs,); after();",
        "js",
        [[20, 26, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "const f = function (...xs,)",
        "js",
        [[20, 26, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "const f = function (...xs,) {",
        "js",
        [[20, 26, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "class C { m(...xs,); }",
        "ts",
        [[12, 18, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "abstract class C { abstract m(...xs,); }",
        "ts",
        [[30, 36, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "abstract class C { abstract m(...xs,) {} }",
        "ts",
        [[30, 36, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "function f(...xs,): number {}",
        "ts",
        [[11, 17, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "function f(...xs,): number;",
        "ts",
        [[11, 17, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "class C { m(...xs,) }",
        "js",
        [[12, 18, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "const o = { m(...xs,) };",
        "js",
        [[14, 20, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "const f = (...xs,) => ;",
        "ts",
        [[11, 17, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "const f = (...xs,) => ;",
        "js",
        [[11, 16, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "const f = (...xs,) => {",
        "ts",
        [[11, 17, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "const f = (...xs,) => {",
        "js",
        [[11, 16, "A rest parameter cannot have a trailing comma"]],
      ],
      [
        "const f = async (...xs,) => ;",
        "ts",
        [[17, 23, "A rest parameter cannot have a trailing comma"]],
      ],
    ];
    for (const [source, lang, expected] of cases) {
      const file = parse(source, { lang, analyze: true });
      expect(file.diagnostics.map((d) => [d.start, d.end, d.message]), source).toEqual(expected);
      expect(file.program.body, source).toHaveLength(0);
      expect(file.bindings, source).toEqual([]);
      expect(file.scopes.map((scope) => scope.kind), source).toEqual(["global", "module"]);
      expect(print(file).code, source).toBe("");
    }
  });

  test("keeps ambient rest trailing commas valid", () => {
    for (const source of [
      "declare function f(...xs: string[],): void;",
      "declare const f: (...xs: number[],) => void;",
    ]) {
      const file = parse(source, { lang: "ts" });
      expect(file.diagnostics, source).toEqual([]);
      expect(file.program.body, source).toHaveLength(1);
    }
  });

  test("#96 drops the rejected comma when printing and reparses clean", () => {
    const cases = [
      ["js", "function f(...xs,) { return xs; }", "function f(...xs) {\n  return xs;\n}"],
      [
        "ts",
        "function f(...xs: number[],) { return xs; }",
        "function f(...xs: number[]) {\n  return xs;\n}",
      ],
      ["js", "const f = (...xs,) => xs;", "const f = (...xs) => xs;"],
    ] as const;
    for (const [lang, source, expected] of cases) {
      const file = parse(source, { lang });
      expect(file.diagnostics, source).toHaveLength(1);
      const printed = print(file);
      expect(printed.code, source).toBe(expected);
      expect(parse(printed.code, { lang }).diagnostics, source).toEqual([]);
    }
  });
});
