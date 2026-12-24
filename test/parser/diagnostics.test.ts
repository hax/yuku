import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { Core, parse, type ParseOptions } from "yuku";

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

describe("numeric suffix recovery", () => {
  const numeric =
    "An identifier or keyword cannot immediately follow a numeric literal";
  const ts: ParseOptions = { lang: "ts", sourceType: "script" };

  test("a TypeScript suffix reports TS1351 over the whole identifier", () => {
    for (const [source, start, end] of [
      ["123abc;", 3, 6],
      ["123nfoo;", 4, 7],
      ["1e3foo;", 3, 6],
      ["1.2foo;", 3, 6],
      [".5foo;", 2, 5],
      ["123.abc;", 4, 7],
      ["123π;", 3, 4],
      ["123in x;", 3, 5],
    ] as const) {
      const file = parse(source, ts);
      const suffix = file.diagnostics.find((diagnostic) => diagnostic.message === numeric);
      expect(suffix, source).toBeDefined();
      expect([suffix!.start, suffix!.end], source).toEqual([start, end]);
    }
  });

  test("the parser's own separator diagnostic stays beside TS1351", () => {
    const file = parse("123abc;", ts);
    expect(file.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
      [numeric, 3, 6],
      ["Expected ';' after the statement, but found 'abc'", 3, 6],
    ]);
  });

  test("a radix or legacy suffix keeps the number without TS1351", () => {
    for (const [source, start, end, found] of [
      ["0x10k;", 4, 5, "k"],
      ["01z;", 2, 3, "z"],
      ["01n;", 2, 3, "n"],
      ["08n;", 2, 3, "n"],
      ["0x10nfoo;", 5, 8, "foo"],
      ["0x10π;", 4, 5, "π"],
    ] as const) {
      const file = parse(source, ts);
      expect(file.diagnostics.map((d) => [d.message, d.start, d.end]), source).toEqual([
        [numeric, start, start + 1],
        [`Expected ';' after the statement, but found '${found}'`, start, end],
      ]);
    }
  });

  test("an escaped suffix is a token boundary without TS1351", () => {
    const source = "123\\u0061bc;";
    const file = parse(source, ts);
    expect(file.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
      [numeric, 3, 4],
      ["Expected ';' after the statement, but found '\\u0061bc'", 3, 11],
    ]);
  });

  test("a radix or legacy operator suffix is not silently accepted", () => {
    for (const [source, at] of [
      ["0x1in obj;", 3],
      ["0b1as number;", 3],
      ["0o7instanceof C;", 3],
      ["0x10nin obj;", 5],
      ["01in obj;", 2],
      ["08instanceof C;", 2],
    ] as const) {
      const file = parse(source, ts);
      expect(file.diagnostics.map((d) => [d.message, d.start, d.end]), source).toEqual([
        [numeric, at, at + 1],
      ]);
      // 数字和后缀都保住，后缀按正常 keyword 参与二元表达式
      expect(file.program.body, source).toHaveLength(1);
      expect(file.program.body[0]!.type, source).toBe("ExpressionStatement");
    }
    const escaped = parse("0x1\\u0069n obj;", ts);
    expect(escaped.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
      [numeric, 3, 4],
      ["Keywords cannot contain escape characters", 3, 10],
    ]);
  });

  test("a separated operator is still a legal expression", () => {
    for (const source of [
      "0x10 in obj;",
      "0b11 as number;",
      "0o7 instanceof C;",
      "0x10n in obj;",
      "123 in obj;",
      "123 as number;",
      "123 instanceof C;",
    ]) {
      expect(parse(source, ts).diagnostics, source).toEqual([]);
    }
  });

  test("strict and module keep the number's own diagnostics", () => {
    const module = (source: string) =>
      parse(source, { path: "input.module.ts", sourceType: "module", semanticErrors: true });
    const octal = module("01in obj;");
    expect(octal.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
      [numeric, 2, 3],
      ["Octal literals are not allowed in strict mode", 0, 2],
    ]);
    const leading = module("08instanceof C;");
    expect(leading.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
      [numeric, 2, 3],
      ["Decimals with leading zeros are not allowed in strict mode", 0, 2],
    ]);
    // TS script 里 01in 不是合法表达式，原词法错误保留；非 strict 没有 octal
    const script = parse("01in obj;", ts);
    expect(script.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
      [numeric, 2, 3],
    ]);
  });

  test("Unicode suffixes classify by the number, escape suffixes keep the lexical error", () => {
    for (const [source, start, end] of [
      ["123πx;", 3, 5],
      ["123nπx;", 4, 6],
    ] as const) {
      const file = parse(source, ts);
      expect(file.diagnostics.map((d) => [d.message, d.start, d.end]), source).toEqual([
        [numeric, start, end],
        ["Expected ';' after the statement, but found 'πx'", start, end],
      ]);
    }
    for (const [source, start, end, found] of [
      ["0x1πx;", 3, 5, "πx"],
      ["01πx;", 2, 4, "πx"],
      ["123n\\u0061x;", 4, 11, "\\u0061x"],
    ] as const) {
      const file = parse(source, ts);
      expect(file.diagnostics.map((d) => [d.message, d.start, d.end]), source).toEqual([
        [numeric, start, start + 1],
        [`Expected ';' after the statement, but found '${found}'`, start, end],
      ]);
    }
  });

  test("speculation and type arguments report TS1351 once", () => {
    for (const [source, start, end] of [
      ["(a = 123abc) => a;", 8, 11],
      ["(a = 123abc) + 1;", 8, 11],
      ["f<123abc>(x);", 5, 8],
      ["type T = 123abc;", 12, 15],
    ] as const) {
      const file = parse(source, ts);
      const suffix = file.diagnostics.filter((diagnostic) => diagnostic.message === numeric);
      expect(suffix.map((diagnostic) => [diagnostic.start, diagnostic.end]), source).toEqual([
        [start, end],
      ]);
    }
  });

  test("a malformed suffix keeps unrelated following declarations", () => {
    for (const source of [
      "123a\\u00Q1; const after=2;",
      "123a\\u00Q1;\nconst after=2;",
      "123\\u00Q1; const after=2;",
      "123\\u0061\\u00Q1; const after=2;",
      "0x1aZ\\u00Q1; const after=2;",
      "123nfoo\\u00Q1; const after=2;",
    ]) {
      const file = parse(source, ts);
      expect(file.diagnostics.length, source).toBeGreaterThan(0);
      // 坏后缀内侧的局部诊断/恢复允许与父不同，但无关的 after 声明必须保留
      expect(
        file.program.body.some(
          (node) =>
            node.type === "VariableDeclaration" &&
            node.declarations.some(
              (declarator) =>
                declarator.id.type === "Identifier" && declarator.id.name === "after",
            ),
        ),
        source,
      ).toBe(true);
    }
    // Unicode 起始和 braced 坏转义在父提交里就丢掉同一行声明；这里只要求有诊断
    for (const source of ["123\\u{00Q1}; const after=2;", "123π\\u00Q1; const after=2;"]) {
      const file = parse(source, ts);
      expect(file.diagnostics.length, source).toBeGreaterThan(0);
    }
  });

  test("a line separator or no-break space between numbers is trivia", () => {
    for (const [source, numberText, suffixStart, suffixEnd] of [
      ["1\u2028123abc;", "123", 5, 8],
      ["1\u2029123abc;", "123", 5, 8],
      ["123\u00A0456abc;", "456", 7, 10],
    ] as const) {
      const file = parse(source, { lang: "ts", sourceType: "script", tokens: true });
      const texts = Array.from({ length: file.tokens.length }, (_, i) => file.tokens.text(i));
      expect(texts, JSON.stringify(source)).toContain(numberText);
      expect(texts, JSON.stringify(source)).toContain("abc");
      const suffix = file.diagnostics.find(
        (diagnostic) =>
          diagnostic.message === numeric && diagnostic.start === suffixStart,
      );
      expect(suffix, JSON.stringify(source)).toBeDefined();
      expect([suffix!.start, suffix!.end]).toEqual([suffixStart, suffixEnd]);
    }
    for (const source of ["1\u2028const after=2;", "1\u2029const after=2;"]) {
      const file = parse(source, ts);
      expect(file.diagnostics, JSON.stringify(source)).toEqual([]);
      expect(
        file.program.body.some((node) => node.type === "VariableDeclaration"),
        JSON.stringify(source),
      ).toBe(true);
    }
  });

  test("a malformed suffix does not suppress a following suffix after a semicolon", () => {
    for (const source of [
      "123a\\u00Q1; 456abc;",
      "123a\\u00Q1;\n456abc;",
      "123a\\u00Q1; const after=2; 456abc;",
      "0x1aZ\\u00Q1; 456abc;",
    ]) {
      const file = parse(source, { lang: "ts", sourceType: "script", tokens: true });
      const at = source.indexOf("456abc") + 3;
      const hit = file.diagnostics.find(
        (diagnostic) =>
          diagnostic.message === numeric && diagnostic.start === at && diagnostic.end === at + 3,
      );
      expect(hit, source).toBeDefined();
      const texts = Array.from({ length: file.tokens.length }, (_, i) => file.tokens.text(i));
      expect(texts, source).toContain("456");
      expect(texts, source).toContain("abc");
    }
  });

  test("JavaScript and JSX keep the lexical error and the dropped number", () => {
    for (const path of ["input.js", "input.jsx"]) {
      const file = parse("const x = 123abc;", { path, sourceType: "script" });
      expect(file.diagnostics.map((d) => [d.message, d.start, d.end]), path).toEqual([
        [numeric, 13, 14],
      ]);
    }
    // JavaScript 目前本来就把非 ASCII 后缀拆成两个 token，只是不报 TS1351
    const unicode = parse("123π;", { path: "input.js", sourceType: "script" });
    expect(unicode.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
      ["Expected ';' after the statement, but found 'π'", 3, 4],
    ]);
  });

  test("legal numbers and malformed numbers keep their existing behavior", () => {
    for (const source of [
      "1; 0x10; 0o17; 0b11n; 1_000; 1n;",
      "1_0e1_0; 1e+10; 1e-10; 123.5;",
      "0x10n; 0b11n; 0o17n; 1_000n;",
      "123..toString(); 123 .toString(); 0x10.toString(); 0b10.toString(); 01.toString();",
      "123n.toString(); 123?.toString(); 0x10?.toString(); 123n?.toString(); 123??x;",
    ]) {
      expect(parse(source, ts).diagnostics, source).toEqual([]);
    }
    for (const source of [
      "1__0;",
      "1_;",
      "1_.0;",
      "1._0;",
      "1e_2;",
      "1e+_2;",
      "0x_10;",
      "1e3n;",
      "1.2n;",
    ]) {
      const file = parse(source, ts);
      expect(file.diagnostics.length, source).toBeGreaterThan(0);
      expect(
        file.diagnostics.some((diagnostic) => diagnostic.message === numeric),
        source,
      ).toBe(false);
    }
    // 无效转义没有形成标识符后缀，仍报原来的词法错误
    for (const source of ["123\\x61;", "123\\a;"]) {
      const file = parse(source, ts);
      expect(file.diagnostics[0]!.message, source).toBe(numeric);
      expect([file.diagnostics[0]!.start, file.diagnostics[0]!.end], source).toEqual([3, 4]);
    }
  });
});
