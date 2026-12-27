import { describe, expect, test } from "bun:test";
import { parse, print, type ParseOptions, type SourceFile } from "yuku";

const js: ParseOptions = { lang: "js", analyze: true, semanticErrors: true };
const jsx: ParseOptions = { lang: "jsx", analyze: true, semanticErrors: true };
const ts: ParseOptions = { lang: "ts", analyze: true, semanticErrors: true };
const tsx: ParseOptions = { lang: "tsx", analyze: true, semanticErrors: true };
const dts: ParseOptions = { lang: "dts", analyze: true, semanticErrors: true };

function messageSpans(file: SourceFile) {
  return file.diagnostics.map((d) => [d.message, d.start, d.end]);
}

function names(file: SourceFile) {
  return file.bindings.map((b) => `${b.name}:${b.scope.kind}`);
}

function withoutPositions(value: unknown) {
  return JSON.parse(
    JSON.stringify(value, (key, val) =>
      ["start", "end", "loc", "range"].includes(key) ? undefined : val,
    ),
  );
}

function expectRecovered(source: string, options: ParseOptions, comma?: number) {
  const at = comma ?? source.indexOf(",", source.indexOf("..."));
  const file = parse(source, options);
  const padded = parse(source.slice(0, at) + " " + source.slice(at + 1), options);
  const deleted = parse(source.slice(0, at) + source.slice(at + 1), options);
  const commaDiagnostics = file.diagnostics.filter(
    (d) =>
      d.message === "A rest parameter cannot have a trailing comma" &&
      d.start === at &&
      d.end === at + 1,
  );
  expect(commaDiagnostics).toHaveLength(1);
  const rest = file.diagnostics.filter((d) => !commaDiagnostics.includes(d));
  expect(rest).toEqual(padded.diagnostics);
  expect(file.program).toEqual(padded.program);
  expect(names(file)).toEqual(names(padded));
  expect(print(file).code).toBe(print(padded).code);
  expect(rest.map((d) => d.message)).toEqual(deleted.diagnostics.map((d) => d.message));
  expect(withoutPositions(file.program)).toEqual(withoutPositions(deleted.program));
  expect(names(file)).toEqual(names(deleted));
  return { file, deleted, at };
}

describe("rest trailing comma only on a sole first-spread arrow parameter", () => {
  test("recovers the ordinary specific shape and reports the real comma", () => {
    const { file } = expectRecovered("const f=(...xs,) => xs.length;\nconst after=1;", js);
    expect(messageSpans(file)).toEqual([
      ["A rest parameter cannot have a trailing comma", 14, 15],
    ]);
    expect(names(file)).toEqual(["f:module", "xs:function", "after:module"]);
    expect(file.references.map((r) => r.name)).toContain("xs");
  });

  test("a body diagnostic follows the comma and keeps the sibling declaration", () => {
    const { file } = expectRecovered("const f=(...xs,) => x[];\nlet y;", js);
    expect(messageSpans(file)).toEqual([
      ["A rest parameter cannot have a trailing comma", 14, 15],
      ["Expected an expression, but found ']'", 22, 23],
    ]);
    expect(names(file)).toEqual(["f:module", "xs:function", "y:module"]);
  });

  test("destructuring rest, comments and whitespace still recover", () => {
    for (const source of [
      "const f=(...{a},)=>a;",
      "const f=(...[a],)=>a;",
      "const f=(/*a*/...xs, /*b*/)=>xs;",
      "const f=(...xs /*a*/, /*b*/)=>xs;",
      "const f=(...xs, ) => xs;",
      "const f=(...xs,\n)=>xs;",
    ]) {
      expectRecovered(source, js);
    }
  });

  test("UTF-16 offsets and actual deletion stay byte-accurate", () => {
    const source = 'const s="😀"; const f=(...xs,)=>xs.length;';
    const { file, at } = expectRecovered(source, js);
    expect(at).toBe(28);
    expect(messageSpans(file)).toEqual([
      ["A rest parameter cannot have a trailing comma", 28, 29],
    ]);
    expect(names(file)).toEqual(["s:module", "f:module", "xs:function"]);
  });

  test("JSX expression bodies and embedded arrows use the JS slice", () => {
    expectRecovered("const f=(...xs,) => <X/>;", jsx);
    expectRecovered("const e=<X a={(...xs,)=>xs}/>;", jsx);
    expectRecovered("const e=<div>{((...xs,)=>xs)}</div>;", jsx);
    expectRecovered("const e=<X a={(...xs,)=>xs}/>;\nconst after=1;", jsx);
  });

  test("a non-first, non-final, multiple-spread or block-body arrow stays parent", () => {
    expect(messageSpans(parse("const f=(a,...xs,)=>xs;", js))).toEqual([
      ["A rest parameter cannot have a trailing comma", 11, 16],
    ]);
    expect(messageSpans(parse("const f=(...xs, y)=>xs;", js))).toEqual([
      ["A rest parameter cannot have a trailing comma", 9, 14],
    ]);
    expect(messageSpans(parse("const f=(...xs, y,)=>xs;", js))).toEqual([
      ["A rest parameter cannot have a trailing comma", 9, 14],
    ]);
    expect(messageSpans(parse("const f=(...a,...b,)=>b;", js))).toEqual([
      ["A rest parameter cannot have a trailing comma", 9, 13],
    ]);
    expect(messageSpans(parse("const f=(...xs,)=>{return xs;};", js))).toEqual([
      ["A rest parameter cannot have a trailing comma", 9, 14],
    ]);
    expect(parse("const f=(...xs, y)=>xs;", js).bindings).toEqual([]);
  });

  test("no comma and ordinary parenthesized forms keep their baseline behavior", () => {
    expect(messageSpans(parse("const f=(...xs)=>xs;", js))).toEqual([]);
    expect(messageSpans(parse("const a=(a,b,);", js))).toEqual([
      ["A parenthesized expression cannot have a trailing comma", 8, 14],
    ]);
    expect(messageSpans(parse("const a=(...x,);", js))).toEqual([
      ["A parenthesized expression cannot have a trailing comma", 8, 15],
    ]);
    expect(messageSpans(parse("const f=async(...xs,)=>xs;", js))).toEqual([
      ["A rest parameter cannot have a trailing comma", 14, 20],
    ]);
  });

  test("TS/TSX type-call and rest controls stay exact parent", () => {
    expect(messageSpans(parse("const f=(...xs,)=>x[];\nlet y;", ts))).toEqual([
      ["A rest parameter cannot have a trailing comma", 9, 15],
    ]);
    expect(names(parse("const f=(...xs,)=>x[];\nlet y;", ts))).toEqual(["y:module"]);
    expect(messageSpans(parse("const f=<T>(...xs,)=>xs;\nlet y;", ts))).toEqual([
      ["A parenthesized expression cannot have a trailing comma", 11, 19],
    ]);
    expect(messageSpans(parse("const f=(...xs:number[],)=> <X/>;", tsx))).toEqual([
      ["A rest parameter cannot have a trailing comma", 9, 24],
    ]);
    for (const lang of [ts, tsx]) {
      const file = parse('p<import("pkg",{with:{k:(...xs,)=>xs}})>(0)', lang);
      expect(file.program.body).toEqual([]);
      expect(messageSpans(file)).toEqual([
        ["A rest parameter cannot have a trailing comma", 25, 31],
      ]);
      expect(file.bindings).toEqual([]);
    }
    expect(messageSpans(parse("declare function f(...a:number[],): void;", dts))).toEqual([]);
  });

  test("async trial nesting stays parent while a committed fallback arrow recovers", () => {
    expect(messageSpans(parse("const f=async(a)=>{const inner=(...xs,)=>xs;};", js))).toEqual([
      ["A rest parameter cannot have a trailing comma", 32, 37],
    ]);
    expect(messageSpans(parse("const f=async(a=(...xs,)=>xs)=>a;", js))).toEqual([
      ["A rest parameter cannot have a trailing comma", 17, 22],
    ]);
    expect(messageSpans(parse("async(a, (...xs,)=>xs);", js))).toEqual([
      ["A rest parameter cannot have a trailing comma", 10, 15],
    ]);
    expectRecovered("const f=async(a)=>(...xs,)=>xs;", js);
    expectRecovered("function outer(){ const f=(...xs,)=>xs; }", js);
  });

  test("prior diagnostics survive; a head error blocks the narrow recovery", () => {
    const prior = expectRecovered("let x=;\nconst f=(...xs,)=>xs;", js);
    expect(prior.file.diagnostics.map((d) => d.message)).toEqual([
      "Expected an expression, but found ';'",
      "A rest parameter cannot have a trailing comma",
    ]);
    const bad = parse("const f=(...a.b,)=>1;", js);
    expect(messageSpans(bad)).toEqual([
      ["Member expressions are not allowed in binding patterns", 12, 15],
      ["A rest parameter cannot have a trailing comma", 9, 15],
    ]);
    expect(bad.bindings).toEqual([]);
  });

  test("lexical errors before the spread are not hidden by the late baseline capture", () => {
    for (const source of [
      "const f=(\\u{110000} ...xs,) => xs;",
      "const f=(\u0000...xs,) => xs;",
      "const f=(...xs\\u{110000},) => xs;",
    ]) {
      const file = parse(source, js);
      expect(file.diagnostics.some((d) => d.message.includes("Invalid"))).toBe(true);
      expect(file.diagnostics.some((d) => d.start === source.indexOf(","))).toBe(false);
      expect(names(file)).not.toContain("xs:function");
    }
  });

  test("detached edit prints and reparses without the comma diagnostic", () => {
    const file = parse("const f=(...xs,)=>xs.length;", js);
    const detached = structuredClone(file.program) as any;
    const init = detached.body[0].declarations[0].init;
    init.params[0].argument.name = "ys";
    init.body.object.name = "ys";
    const code = print(detached).code;
    expect(code).toContain("...ys");
    const reparsed = parse(code, js);
    expect(reparsed.diagnostics).toEqual([]);
    expect(names(reparsed)).toEqual(["f:module", "ys:function"]);
  });
});
