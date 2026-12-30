import { describe, expect, test } from "bun:test";
import { parse, print, type ParseOptions, type SourceFile } from "yuku";

const js: ParseOptions = { lang: "js", analyze: true, semanticErrors: true };
const jsx: ParseOptions = { lang: "jsx", analyze: true, semanticErrors: true };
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
  return { file, control, comma };
}

describe("rest trailing comma on committed JS cover arrows", () => {
  test("orders the comma before a body diagnostic and matches the comma-deleted tree", () => {
    const { file } = expectCommaDeletedOracle("const f=(...xs,)=>x[];\nlet y;", js);
    expect(messageSpans(file)).toEqual([
      ["A rest parameter cannot have a trailing comma", 14, 15],
      ["Expected an expression, but found ']'", 20, 21],
    ]);
    expect(names(file)).toEqual(["f:module", "xs:function", "y:module"]);
    expect(print(file).code).toBe("const f = (...xs) => x[];\nlet y;");
  });

  test("keeps a clean xs.length body, binding, reference, and sibling declaration", () => {
    const { file } = expectCommaDeletedOracle(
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

  test("does not rewind a failed concise body; the following declaration remains", () => {
    for (const source of [
      "const f=(...xs,) => (\nlet y;",
      "const f=(...xs,)=>[1,2\nlet y;",
      "const f=(...xs,)=> ;\nlet y;",
      "const f=(...xs,)=>",
    ]) {
      const { file } = expectCommaDeletedOracle(source, js);
      expect(file.diagnostics[0]!.message).toBe("A rest parameter cannot have a trailing comma");
    }
  });

  test("legal rest binding patterns and comments match the oracle", () => {
    for (const source of [
      "const f=(/*a*/ ...xs, /*b*/) /*c*/ => xs;\nconst after=1;",
      "const f=(...{a},)=>a;",
      "const f=(...[a],)=>a;",
    ]) {
      expectCommaDeletedOracle(source, js);
    }
  });

  test("JSX embedded expression containers and attributes recover", () => {
    for (const source of [
      "const f = (...xs,) => <X/>;\nconst after=1;",
      "const el = <X a={(...xs,)=>xs} />;\nconst after=1;",
      "const el = <div>{((...xs,)=>xs)}</div>;\nconst after=1;",
      "const el = <>{((...xs,)=>xs)}</>;\nconst after=1;",
    ]) {
      expectCommaDeletedOracle(source, jsx);
    }
  });

  test("JSX async fallback and async call/nested parent paths stay distinct", () => {
    const fallback = expectCommaDeletedOracle(
      "const f = async (a) => (...xs,) => <X/>;\nconst after=1;",
      jsx,
    );
    expect(names(fallback.file)).toEqual(["f:module", "a:function", "xs:function", "after:module"]);

    const call = parse("async(a, (...xs,) => xs);\nconst after=1;", jsx);
    expect(messageSpans(call)).toEqual([
      ["A rest parameter cannot have a trailing comma", 10, 15],
    ]);
    expect(names(call)).toEqual(["after:module"]);

    const nested = parse(
      "const f=async(a)=>{ const inner=(...xs,)=>xs; };\nconst after=1;",
      jsx,
    );
    expect(messageSpans(nested)).toEqual([
      ["A rest parameter cannot have a trailing comma", 33, 38],
    ]);
    expect(names(nested)).toEqual(["f:module", "a:function", "after:module"]);

    const defaultNested = parse("const f=async(a=(...xs,)=>xs)=>a;", jsx);
    expect(messageSpans(defaultNested)).toEqual([
      ["A rest parameter cannot have a trailing comma", 17, 22],
    ]);
    expect(defaultNested.bindings).toEqual([]);
  });

  test("JS async nested trial, call, and fallback boundaries are unchanged", () => {
    const nested = parse("const x = async (a) => { const inner = (...xs,) => xs; };", js);
    expect(messageSpans(nested)).toEqual([
      ["A rest parameter cannot have a trailing comma", 40, 45],
    ]);
    expect(names(nested)).toEqual(["x:module", "a:function"]);

    const call = parse("async(a, (...xs,) => xs);\nconst after=1;", js);
    expect(messageSpans(call)).toEqual([
      ["A rest parameter cannot have a trailing comma", 10, 15],
    ]);
    expect(names(call)).toEqual(["after:module"]);

    const defaultNested = parse("const f = async (a = (...xs,) => xs) => a;", js);
    expect(messageSpans(defaultNested)).toEqual([
      ["A rest parameter cannot have a trailing comma", 22, 27],
    ]);
    expect(defaultNested.bindings).toEqual([]);

    const fallback = expectCommaDeletedOracle(
      "const f=async(a)=>(...xs,) => xs;\nconst after=1;",
      js,
    );
    expect(names(fallback.file)).toEqual(["f:module", "a:function", "xs:function", "after:module"]);

    const invalidFallback = expectCommaDeletedOracle(
      "const f=async(a)=>(function(){ const inner=(...xs,)=>xs; }) + ;\nconst after=1;",
      js,
    );
    expect(names(invalidFallback.file)).toEqual(["after:module"]);
  });

  test("restores trial state so the next independent committed JS arrow recovers", () => {
    const file = parse(
      "const a=async(x,...xs,)=>xs;\nconst g=(...ys,)=>ys.length;",
      js,
    );
    expect(messageSpans(file)).toEqual([
      ["A rest parameter cannot have a trailing comma", 16, 22],
      ["A rest parameter cannot have a trailing comma", 43, 44],
    ]);
    expect(names(file)).toEqual(["g:module", "ys:function"]);
  });

  test("TS/TSX keep all rest-comma arrow recovery parent, including the type-call counterexample", () => {
    for (const options of [ts, tsx]) {
      const hardStop = parse('p<import("pkg",{with:{k:(...xs,)=>xs}})>(0)', options);
      expect(hardStop.program).toEqual({
        type: "Program",
        start: 0,
        end: 43,
        sourceType: "module",
        hashbang: null,
        body: [],
      });
      expect(messageSpans(hardStop)).toEqual([
        ["A rest parameter cannot have a trailing comma", 25, 31],
      ]);
      expect(hardStop.bindings).toEqual([]);
      expect(print(hardStop).code).toBe("");

      const yes = parse("const f=(...xs,)=>x[];\nlet y;", options);
      expect(messageSpans(yes)).toEqual([
        ["A rest parameter cannot have a trailing comma", 9, 15],
      ]);
      expect(names(yes)).toEqual(["y:module"]);

      const maybe = parse("const f=(a,...xs,)=>xs;\nlet y;", options);
      expect(messageSpans(maybe)).toEqual([
        ["A rest parameter cannot have a trailing comma", 11, 16],
      ]);
      expect(names(maybe)).toEqual(["y:module"]);

      const asyncArrow = parse("const f=async(...xs,)=>xs;\nlet y;", options);
      expect(messageSpans(asyncArrow)).toEqual([
        ["A rest parameter cannot have a trailing comma", 14, 20],
      ]);
      expect(names(asyncArrow)).toEqual(["y:module"]);

      // In TSX `<T>` is JSX, so only the TS grammar has this generic form.
      if (options === ts) {
        const generic = parse("const f=<T>(...xs,)=>xs;\nlet y;", options);
        expect(messageSpans(generic)).toEqual([
          ["A parenthesized expression cannot have a trailing comma", 11, 19],
        ]);
        expect(names(generic)).toEqual(["y:module"]);
      }
    }
  });

  test("JS/JSX keep JS grammar for the same angle form, unlike TS/TSX", () => {
    for (const options of [js, jsx]) {
      const source = 'p<import("pkg",{with:{k:(...xs,)=>xs}})>(0)';
      const { file } = expectCommaDeletedOracle(source, options);
      expect(file.program.body[0]?.type).toBe("ExpressionStatement");
      expect((file.program.body[0] as any).expression.type).toBe("BinaryExpression");
    }
  });

  test("JS blocks, newlines, missing arrows, and parameter errors stay parent", () => {
    const cases: [string, ParseOptions, string[]][] = [
      ["const f=(...xs,)=>{return xs;};", js, ["A rest parameter cannot have a trailing comma"]],
      ["const f=(...xs,)\n=>xs;", js, ["A parenthesized expression cannot have a trailing comma"]],
      ["const f=(...xs,);", js, ["A parenthesized expression cannot have a trailing comma"]],
      ["const f=(...xs,):void=>{};", ts, ["A rest parameter cannot have a trailing comma"]],
      ["type F=(...xs,)=>void;", ts, ["A rest parameter cannot have a trailing comma"]],
      ["interface I { m(...xs,): void }", ts, ["A rest parameter cannot have a trailing comma"]],
    ];
    for (const [source, options, messages] of cases) {
      const file = parse(source, options);
      expect(file.program.body, source).toEqual([]);
      expect(file.diagnostics.map((d) => d.message), source).toEqual(messages);
    }

    const another = parse("const f=(a=obj[], ...xs,)=>xs;", js);
    expect(messageSpans(another)).toEqual([
      ["Expected an expression, but found ']'", 15, 16],
      ["A rest parameter cannot have a trailing comma", 18, 23],
    ]);
    expect(another.program.body).toEqual([]);
    expect(another.bindings).toEqual([]);
  });

  test("uses UTF-16 spans and accepts a real comma deletion with sibling semantics", () => {
    for (const options of [js, jsx]) {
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
      expect(print(reparsed).code).toBe('const s = "😀";\nconst f = (...xs) => xs;');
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

  test("TS/TSX heritage-call arrows keep pristine 67f3 behavior with and without the rest comma", () => {
    const withComma = "interface I extends makeBase((...xs,)=>xs) {}\nenum E { #p = 1 }\nconst after = 1;";
    const withoutComma = "interface I extends makeBase((...xs)=>xs) {}\nenum E { #p = 1 }\nconst after = 1;";
    for (const options of [ts, tsx]) {
      const failed = parse(withComma, options);
      expect(messageSpans(failed)).toEqual([
        ["A rest parameter cannot have a trailing comma", 30, 36],
        ["An enum member cannot be named with a private identifier.", 55, 57],
      ]);
      expect(failed.program.body.map((node) => node.type)).toEqual([
        "TSEnumDeclaration",
        "VariableDeclaration",
      ]);
      expect(names(failed)).toEqual(["E:module", "after:module"]);
      expect(failed.references).toEqual([]);
      expect(print(failed).code).toBe("enum E {\n  #p = 1\n}\nconst after = 1;");

      const valid = parse(withoutComma, options);
      expect(messageSpans(valid)).toEqual([
        [
          "An interface can only extend an identifier/qualified-name with optional type arguments.",
          20,
          41,
        ],
        ["An enum member cannot be named with a private identifier.", 54, 56],
      ]);
      expect(valid.program.body.map((node) => node.type)).toEqual([
        "TSInterfaceDeclaration",
        "TSEnumDeclaration",
        "VariableDeclaration",
      ]);
      expect(names(valid)).toEqual(["I:module", "xs:function", "E:module", "after:module"]);
      expect(valid.references.map((reference) => reference.name)).toEqual(["makeBase", "xs"]);
      expect(print(valid).code).toBe(
        "interface I extends makeBase((...xs) => xs) {}\nenum E {\n  #p = 1\n}\nconst after = 1;",
      );
    }
  });

  test("a JS class heritage-call arrow matches its comma-deleted oracle and keeps body diagnostics and successors", () => {
    for (const options of [js, jsx]) {
      const { file } = expectCommaDeletedOracle(
        "class C extends makeBase((...xs,)=>xs) {}\nconst after = 1;",
        options,
      );
      expect(messageSpans(file)).toEqual([["A rest parameter cannot have a trailing comma", 31, 32]]);
      expect(names(file)).toEqual(["C:module", "xs:function", "after:module"]);
      expect(file.references.map((reference) => reference.name)).toContain("xs");
    }

    const arrowBodyError = expectCommaDeletedOracle(
      "class C extends makeBase((...xs,)=>x[]) {}\nconst after = 1;",
      js,
    );
    expect(messageSpans(arrowBodyError.file)).toEqual([
      ["A rest parameter cannot have a trailing comma", 31, 32],
      ["Expected an expression, but found ']'", 37, 38],
    ]);
    expect(names(arrowBodyError.file)).toEqual(["C:module", "xs:function", "after:module"]);

    const classBodyError = expectCommaDeletedOracle(
      "class C extends makeBase((...xs,)=>xs) { m( }\nconst after = 1;",
      js,
    );
    expect(messageSpans(classBodyError.file)).toEqual([
      ["A rest parameter cannot have a trailing comma", 31, 32],
      ["Expected an identifier or a destructuring pattern, but found '}'", 44, 45],
      ["Expected ')' to close the parameter list, but found '}'", 44, 45],
    ]);
    expect(names(classBodyError.file)).toEqual(["after:module"]);
  });
});
