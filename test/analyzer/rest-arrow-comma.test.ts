import { describe, expect, test } from "bun:test";
import { parse, print, type ParseOptions, type SourceFile } from "yuku";

const js: ParseOptions = { lang: "js", analyze: true, semanticErrors: true };
const ts: ParseOptions = { lang: "ts", analyze: true, semanticErrors: true };
const tsx: ParseOptions = { lang: "tsx", analyze: true, semanticErrors: true };

function messageSpans(file: SourceFile) {
  return file.diagnostics.map((d) => [d.message, d.start, d.end]);
}

function names(file: SourceFile) {
  return file.bindings.map((b) => `${b.name}:${b.scope.kind}`);
}

function expectCommaDeletedOracle(source: string, options: ParseOptions) {
  const file = parse(source, options);
  const comma = source.indexOf(",", source.indexOf("..."));
  const control = parse(source.slice(0, comma) + " " + source.slice(comma + 1), options);
  expect(file.diagnostics[0]).toMatchObject({
    message: "A rest parameter cannot have a trailing comma",
    start: comma,
    end: comma + 1,
  });
  expect(file.diagnostics.slice(1)).toEqual([...control.diagnostics]);
  expect(file.program).toEqual(control.program);
  expect(names(file)).toEqual(names(control));
  expect(print(file).code).toBe(print(control).code);
  return file;
}

describe("rest trailing comma on committed non-async expression-bodied arrows", () => {
  test("JS cover: orders the comma before a body diagnostic and matches the comma-deleted tree", () => {
    const file = expectCommaDeletedOracle("const f=(...xs,)=>x[];\nlet y;", js);
    expect(messageSpans(file)).toEqual([
      ["A rest parameter cannot have a trailing comma", 14, 15],
      ["Expected an expression, but found ']'", 20, 21],
    ]);
    expect(names(file)).toEqual(["f:module", "xs:function", "y:module"]);
    expect(print(file).code).toBe("const f = (...xs) => x[];\nlet y;");
  });

  test("JS cover: keeps a clean xs.length body, its binding and following statement", () => {
    const file = expectCommaDeletedOracle(
      "const f=(...xs,)=>xs.length;\nconst after=1;",
      js,
    );
    expect(messageSpans(file)).toEqual([
      ["A rest parameter cannot have a trailing comma", 14, 15],
    ]);
    expect(names(file)).toEqual(["f:module", "xs:function", "after:module"]);
    expect(file.references.map((r) => r.name)).toContain("xs");
    expect(print(file).code).toBe("const f = (...xs) => xs.length;\nconst after = 1;");
  });

  test("JS cover: does not rewind a failed concise body and keep the comma diagnostic", () => {
    for (const source of [
      "const f=(...xs,) => (\nlet y;",
      "const f=(...xs,)=>[1,2\nlet y;",
      "const f=(...xs,)=> ;\nlet y;",
      "const f=(...xs,)=>",
    ]) {
      const file = expectCommaDeletedOracle(source, js);
      expect(file.diagnostics[0]!.message).toBe("A rest parameter cannot have a trailing comma");
    }
  });

  test("TS non-async .yes (including spread-first and typed-first) matches the oracle", () => {
    const spreadFirst = expectCommaDeletedOracle(
      "const f=(...xs,)=>x[];\nlet y;",
      ts,
    );
    expect(messageSpans(spreadFirst)).toEqual([
      ["A rest parameter cannot have a trailing comma", 14, 15],
      ["Expected an expression, but found ']'", 20, 21],
    ]);

    const typedFirst = expectCommaDeletedOracle(
      "const f=(a: number, ...xs,)=>xs;\nlet y;",
      ts,
    );
    expect(messageSpans(typedFirst)).toEqual([
      ["A rest parameter cannot have a trailing comma", 25, 26],
    ]);
    expect(names(typedFirst)).toEqual(["f:module", "a:function", "xs:function", "y:module"]);

    for (const source of [
      "const f=(/*a*/ ...xs, /*b*/) /*c*/ => xs;\nlet y;",
      "const f=(...{a},)=>a;",
      "const f=(...[a],)=>a;",
    ]) {
      expectCommaDeletedOracle(source, ts);
    }

    expectCommaDeletedOracle("const f=(...xs,)=> <X/>;\nlet y;", tsx);
  });

  test("leaves TS .maybe arrows exactly on the parent failure", () => {
    const simple = parse("const f=(a,...xs,)=>xs;\nlet y;", ts);
    expect(messageSpans(simple)).toEqual([
      ["A rest parameter cannot have a trailing comma", 11, 16],
    ]);
    expect(names(simple)).toEqual(["y:module"]);

    const bodyError = parse("const f=(a,...xs,)=>x[];\nlet y;", ts);
    expect(messageSpans(bodyError)).toEqual([
      ["A rest parameter cannot have a trailing comma", 11, 16],
    ]);
    expect(names(bodyError)).toEqual(["y:module"]);

    const typedLater = parse("const f=(a, b: number, ...xs,)=>xs;\nlet y;", ts);
    expect(messageSpans(typedLater)).toEqual([
      ["Expected ',' or ')' in the parenthesized expression, but found ':'", 13, 14],
    ]);
    expect(names(typedLater)).toEqual(["y:module"]);

    const tsxMaybe = parse("const f=(a,...xs,)=> <X x={xs}/>;\nlet y;", tsx);
    expect(messageSpans(tsxMaybe)).toEqual([
      ["A rest parameter cannot have a trailing comma", 11, 16],
    ]);
    expect(names(tsxMaybe)).toEqual(["y:module"]);
  });

  test("leaves async arrows (JS and TS) exactly on the parent failure", () => {
    for (const options of [js, ts]) {
      const clean = parse("const f=async(...xs,)=>xs;\nlet y;", options);
      expect(messageSpans(clean)).toEqual([
        ["A rest parameter cannot have a trailing comma", 14, 20],
      ]);
      expect(names(clean)).toEqual(["y:module"]);

      const failed = parse("const f=async(...xs,)=>(\nlet y;", options);
      expect(messageSpans(failed)).toEqual([
        ["A rest parameter cannot have a trailing comma", 14, 20],
      ]);
      expect(names(failed)).toEqual(["y:module"]);
    }
  });

  test("keeps trials and unsupported headers on the parent behavior", () => {
    const cases: [string, ParseOptions, string[]][] = [
      ["const f=(...xs,)=>{return xs;};", js, ["A rest parameter cannot have a trailing comma"]],
      ["const f=(...xs,)\n=>xs;", js, ["A parenthesized expression cannot have a trailing comma"]],
      ["const f=(...xs,);", js, ["A parenthesized expression cannot have a trailing comma"]],
      ["const f=(...xs,):void=>{};", ts, ["A rest parameter cannot have a trailing comma"]],
      ["const f=<T>(...xs,)=>xs;", ts, ["A parenthesized expression cannot have a trailing comma"]],
      ["const f=<const const T>(...xs,)=>xs;", ts, ["Expected '>' to close the type assertion, but found 'const'"]],
      ["type F=(...xs,)=>void;", ts, ["A rest parameter cannot have a trailing comma"]],
      ["interface I { m(...xs,): void }", ts, ["A rest parameter cannot have a trailing comma"]],
    ];
    for (const [source, options, messages] of cases) {
      const file = parse(source, options);
      expect(file.program.body, source).toEqual([]);
      expect(file.diagnostics.map((d) => d.message), source).toEqual(messages);
    }

    const ambient = parse("declare function f(...xs,):void;", ts);
    expect(ambient.program.body.map((n) => n.type)).toEqual(["TSDeclareFunction"]);
    expect(ambient.diagnostics).toEqual([]);

    const escapedAsync = parse("const f = \\u0061sync (...xs,) => xs;\nlet y;", js);
    expect(messageSpans(escapedAsync)).toEqual([
      ["Keywords cannot contain escape characters", 10, 20],
      ["A rest parameter cannot have a trailing comma", 22, 28],
    ]);
    expect(escapedAsync.program.body).toHaveLength(1);
    expect(names(escapedAsync)).toEqual(["y:module"]);
  });

  test("nested supported arrows stay parent inside TS, generic and async trials", () => {
    const cases: [string, ParseOptions, string, number[]][] = [
      [
        "const x = async (a) => { const inner = (...xs,) => xs; };",
        js,
        "A rest parameter cannot have a trailing comma",
        [40, 45],
      ],
      [
        "const x = (a) => { const inner = (...xs,) => xs; };",
        ts,
        "A rest parameter cannot have a trailing comma",
        [34, 40],
      ],
      [
        "const x = <T>(a) => { const inner = (...xs,) => xs; };",
        ts,
        "A rest parameter cannot have a trailing comma",
        [37, 43],
      ],
    ];
    for (const [source, options, message, span] of cases) {
      const file = parse(source, options);
      expect(file.diagnostics).toHaveLength(1);
      expect(messageSpans(file)).toEqual([[message, span[0]!, span[1]!]]);
      expect(file.bindings.map((b) => b.name)).not.toContain("inner");
    }

    // A committed non-async outer arrow is not a trial: its nested supported
    // arrow recovers, and the outer arrow's binding remains live.
    const jsOuter = parse("const x = (a) => { const inner = (...xs,) => xs; };", js);
    expect(messageSpans(jsOuter)).toEqual([
      ["A rest parameter cannot have a trailing comma", 39, 40],
    ]);
    expect(names(jsOuter)).toEqual(["x:module", "a:function", "inner:functionBody", "xs:function"]);

    const tsOuter = parse("const x = (...a) => { const inner = (...xs,) => xs; };", ts);
    expect(messageSpans(tsOuter)).toEqual([
      ["A rest parameter cannot have a trailing comma", 42, 43],
    ]);
    expect(names(tsOuter)).toEqual(["x:module", "a:function", "inner:functionBody", "xs:function"]);
  });

  test("restores the trial state after a rejected arrow so a later committed arrow recovers", () => {
    const tsFile = parse(
      "const a=(x,...xs,)=>xs;\nconst g=(...ys,)=>ys.length;",
      ts,
    );
    expect(messageSpans(tsFile)).toEqual([
      ["A rest parameter cannot have a trailing comma", 11, 16],
      ["A rest parameter cannot have a trailing comma", 38, 39],
    ]);
    expect(names(tsFile)).toEqual(["g:module", "ys:function"]);

    const jsFile = parse(
      "const a=async(x,...xs,)=>xs;\nconst g=(...ys,)=>ys.length;",
      js,
    );
    expect(messageSpans(jsFile)).toEqual([
      ["A rest parameter cannot have a trailing comma", 16, 22],
      ["A rest parameter cannot have a trailing comma", 43, 44],
    ]);
    expect(names(jsFile)).toEqual(["g:module", "ys:function"]);
  });

  test("a rolled-back outer trial recovers an eligible nested arrow only in the existing fallback", () => {
    const source =
      "const y = c ? (a) => (function(){ const inner = (...xs,) => xs; }) + ; : d;\nconst after=1;";
    const file = expectCommaDeletedOracle(source, ts);
    expect(messageSpans(file)).toEqual([
      ["A rest parameter cannot have a trailing comma", 54, 55],
      ["Expected an expression, but found ';'", 69, 70],
    ]);
    expect(file.program.body.map((n: any) => n.type)).toEqual(["VariableDeclaration"]);
    expect(names(file)).toEqual(["after:module"]);

    const comma = source.indexOf(",", source.indexOf("..."));
    const deleted = source.slice(0, comma) + source.slice(comma + 1);
    expect(messageSpans(parse(deleted, ts))).toEqual([
      ["Expected an expression, but found ';'", 68, 69],
    ]);
    expect(names(parse(deleted, ts))).toEqual(["after:module"]);
  });

  test("another parameter-list diagnostic keeps the parent failure and its diagnostics", () => {
    const file = parse("const f=(a=obj[], ...xs,)=>xs;", js);
    expect(messageSpans(file)).toEqual([
      ["Expected an expression, but found ']'", 15, 16],
      ["A rest parameter cannot have a trailing comma", 18, 23],
    ]);
    expect(file.program.body).toEqual([]);
    expect(names(file)).toEqual([]);
  });

  test("uses UTF-16 spans and accepts a real comma deletion with the same semantics", () => {
    for (const options of [js, ts]) {
      const source = 'const s="😀"; const f=(...xs,)=>xs;';
      const file = parse(source, options);
      const comma = source.indexOf(",");
      expect(messageSpans(file)).toEqual([
        ["A rest parameter cannot have a trailing comma", comma, comma + 1],
      ]);
      expect(names(file)).toEqual(["s:module", "f:module", "xs:function"]);
      expect(file.references.map((r) => r.name)).toContain("xs");

      const edited = source.slice(0, comma) + source.slice(comma + 1);
      const reparsed = parse(edited, options);
      expect(reparsed.diagnostics).toEqual([]);
      expect(names(reparsed)).toEqual(names(file));
      expect(reparsed.references.map((r) => r.name)).toContain("xs");
      expect(print(reparsed).code).toBe("const s = \"😀\";\nconst f = (...xs) => xs;");
    }
  });

  test("a detached edit prints and reparses without the comma diagnostic", () => {
    const file = parse("const f=(...xs,)=>xs.length;\nconst after=1;", js);
    expect(print(file).code).toBe("const f = (...xs) => xs.length;\nconst after = 1;");
    expect(parse(print(file).code, js).diagnostics).toEqual([]);

    const detached = structuredClone(file.program) as any;
    detached.body[0].declarations[0].id.name = "g";
    const edited = print(detached).code;
    expect(edited).toBe("const g = (...xs) => xs.length;\nconst after = 1;");
    const reparsed = parse(edited, js);
    expect(reparsed.diagnostics).toEqual([]);
    expect(reparsed.program.body.map((n: any) => n.type)).toEqual([
      "VariableDeclaration",
      "VariableDeclaration",
    ]);
    expect(names(reparsed)).toEqual(["g:module", "xs:function", "after:module"]);
  });
});
