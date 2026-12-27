import { describe, expect, test } from "bun:test";
import { parse, print, type ParseOptions, type SourceFile } from "yuku";

const js: ParseOptions = { lang: "js", analyze: true, semanticErrors: true };
const ts: ParseOptions = { lang: "ts", analyze: true, semanticErrors: true };

function messageSpans(file: SourceFile) {
  return file.diagnostics.map((d) => [d.message, d.start, d.end]);
}

function names(file: SourceFile) {
  return file.bindings.map((b) => `${b.name}:${b.scope.kind}`);
}

function commaDeletedControl(source: string, options: ParseOptions) {
  const comma = source.indexOf(",", source.indexOf("..."));
  return parse(source.slice(0, comma) + " " + source.slice(comma + 1), options);
}

function expectCommaDeletedOracle(source: string, options: ParseOptions) {
  const file = parse(source, options);
  const comma = source.indexOf(",", source.indexOf("..."));
  const control = commaDeletedControl(source, options);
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

describe("rest trailing comma on confirmed expression-bodied arrows", () => {
  test("orders the comma before a body diagnostic and matches the comma-deleted tree", () => {
    const file = expectCommaDeletedOracle("const f=(...xs,)=>x[];\nlet y;", js);
    expect(messageSpans(file)).toEqual([
      ["A rest parameter cannot have a trailing comma", 14, 15],
      ["Expected an expression, but found ']'", 20, 21],
    ]);
    expect(names(file)).toEqual(["f:module", "xs:function", "y:module"]);
    expect(print(file).code).toBe("const f = (...xs) => x[];\nlet y;");
  });

  test("keeps a clean xs.length body and its following statement", () => {
    const file = expectCommaDeletedOracle(
      "const f=(...xs,)=>xs.length;\nconst after=1;",
      js,
    );
    expect(messageSpans(file)).toEqual([
      ["A rest parameter cannot have a trailing comma", 14, 15],
    ]);
    expect(names(file)).toEqual(["f:module", "xs:function", "after:module"]);
    expect(print(file).code).toBe("const f = (...xs) => xs.length;\nconst after = 1;");
  });

  test("does not rewind a failed concise body and keep the comma diagnostic", () => {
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

  test("keeps TS .yes and .maybe arrows, including their body diagnostics", () => {
    const spreadFirst = expectCommaDeletedOracle(
      "const f=(...xs,)=>x[];\nlet y;",
      ts,
    );
    expect(messageSpans(spreadFirst)).toEqual([
      ["A rest parameter cannot have a trailing comma", 14, 15],
      ["Expected an expression, but found ']'", 20, 21],
    ]);

    const maybe = expectCommaDeletedOracle(
      "const f=(a,...xs,)=>x[];\nlet y;",
      ts,
    );
    expect(messageSpans(maybe)).toEqual([
      ["A rest parameter cannot have a trailing comma", 16, 17],
      ["Expected an expression, but found ']'", 22, 23],
    ]);
    expect(names(maybe)).toEqual(["f:module", "a:function", "xs:function", "y:module"]);

    const failedMaybe = expectCommaDeletedOracle(
      "const f=(a,...xs,) => (\nlet y;",
      ts,
    );
    expect(failedMaybe.program.body).toEqual([]);
    expect(failedMaybe.diagnostics).toHaveLength(2);

    for (const source of [
      "const f=(a = 1, ...xs,) => xs;\nlet y;",
      "const f=(a, b: number, ...xs,) => xs;\nlet y;",
      "const f=({a}, ...xs,) => a;\nlet y;",
      "const f=(/*a*/ ...xs, /*b*/) /*c*/ => xs;\nlet y;",
    ]) {
      expectCommaDeletedOracle(source, ts);
    }
  });

  test("keeps async concise arrows and their failed-body diagnostics", () => {
    const ok = expectCommaDeletedOracle("const f=async(...xs,)=>xs;\nlet after=1;", js);
    expect(ok.diagnostics).toHaveLength(1);
    expect(names(ok)).toEqual(["f:module", "xs:function", "after:module"]);

    const failed = expectCommaDeletedOracle("const f=async(...xs,) => (\nlet y;", js);
    expect(failed.program.body).toEqual([]);
    expect(failed.diagnostics).toHaveLength(2);
  });

  test("stops at block bodies, unconfirmed arrows, return types, type parameters, signatures and ambient", () => {
    const cases: [string, ParseOptions, string[]][] = [
      ["const f=(...xs,)=>{return xs;}", js, ["A rest parameter cannot have a trailing comma"]],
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

  test("another parameter-list diagnostic keeps the parent failure and its diagnostics", () => {
    const file = parse("const f=(a=obj[], ...xs,)=>xs;", js);
    expect(messageSpans(file)).toEqual([
      ["Expected an expression, but found ']'", 15, 16],
      ["A rest parameter cannot have a trailing comma", 18, 23],
    ]);
    expect(file.program.body).toEqual([]);
    expect(names(file)).toEqual([]);
  });

  test("accepts legal destructuring rest targets with only the comma diagnostic", () => {
    for (const source of ["const f=(...{a},)=>a;", "const f=(...[a],)=>a;"]) {
      expectCommaDeletedOracle(source, js);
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
