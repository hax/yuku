import { expect, test } from "bun:test";
import { parse, print, type ParseOptions, type SourceFile } from "yuku";

const ts: ParseOptions = { lang: "ts", analyze: true, semanticErrors: true };

function tokenSnapshot(file: SourceFile) {
  return Array.from({ length: file.tokens.length }, (_, i) => ({
    kind: file.tokens.kind(i),
    text: file.tokens.text(i),
    start: file.tokens.start(i),
    end: file.tokens.end(i),
  }));
}

/** The wire serializer writes every allocated tree node and extra, reachable or not. */
function serializedCounts(file: SourceFile): [number, number] {
  const internal = file as unknown as {
    _core: { backend(): { run(entry: "parse", source: string, flags: number, options: number): ArrayBuffer } };
    flags: number;
  };
  const buffer = internal._core.backend().run("parse", file.source, internal.flags, 0);
  const header = new Uint32Array(buffer, 0, 2);
  return [header[0]!, header[1]!];
}

test("a plain generator computed name keeps the method and drops only its type annotation", () => {
  const source = `let x = 1;
class C {
  *[x: string](a: number): Iterable<number> {
    yield a;
    yield x;
  }
  tail = 2;
}
let after = 3;`;
  const file = parse(source, ts);
  const colon = source.indexOf(": string");
  expect(file.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
    ["A computed property name cannot have a type annotation", colon, colon + 1],
  ]);

  const cls = file.program.body[1] as any;
  const method = cls.body.body[0];
  expect(method.type).toBe("MethodDefinition");
  expect(method.computed).toBe(true);
  expect(method.value.generator).toBe(true);
  expect(method.key.name).toBe("x");
  expect(method.key.typeAnnotation).toBeNull();
  expect(method.value.params.map((p: any) => p.name)).toEqual(["a"]);
  expect(method.value.returnType.type).toBe("TSTypeAnnotation");
  expect(method.value.body.body.map((s: any) => s.type)).toEqual([
    "ExpressionStatement",
    "ExpressionStatement",
  ]);
  expect((method.value.body.body[1] as any).expression.type).toBe("YieldExpression");
  expect(cls.body.body[1].type).toBe("PropertyDefinition");
  expect(cls.body.body[1].key.name).toBe("tail");
  expect((file.program.body[2] as any).declarations[0].id.name).toBe("after");

  expect(file.bindings.map((b) => [b.name, b.scope.kind])).toEqual([
    ["x", "module"],
    ["C", "module"],
    ["a", "function"],
    ["after", "module"],
  ]);
  const x = file.bindings.filter((b) => b.name === "x");
  expect(x).toHaveLength(1);
  expect(x[0]!.scope.kind).toBe("module");
  const xs = file.references.filter((r) => r.name === "x");
  expect(xs.map((r) => r.binding?.name ?? null)).toEqual(["x", "x"]);
  expect(xs.map((r) => r.node.start).sort((a, b) => a - b)).toEqual(
    [source.indexOf("*[x") + 2, source.indexOf("yield x") + "yield ".length].sort((a, b) => a - b),
  );
});

test("the discarded annotation is not in the serialized tree and leaves no type references", () => {
  const source = `let Foo = 0;
class C { *[x: Promise<Foo[]>]() {} }`;
  const file = parse(source, { ...ts, tokens: true });
  const colon = source.indexOf(": Promise");
  expect(file.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
    ["A computed property name cannot have a type annotation", colon, colon + 1],
  ]);
  expect(file.references.map((r) => r.name)).not.toContain("Promise");
  expect(file.references.map((r) => r.name)).not.toContain("Foo");

  const cls = file.program.body[1] as any;
  const close = source.lastIndexOf("]", cls.body.body[0].value.start);
  const oracle =
    source.slice(0, colon) + " ".repeat(close - colon) + source.slice(close);
  const control = parse(oracle, { ...ts, tokens: true });
  expect(file.program).toEqual(control.program);
  expect(file.bindings.map((b) => [b.name, b.scope.kind])).toEqual(
    control.bindings.map((b) => [b.name, b.scope.kind]),
  );
  expect(file.references.map((r) => r.name)).toEqual(control.references.map((r) => r.name));
  expect(serializedCounts(file)).toEqual(serializedCounts(control));

  // Raw tokens are not rolled back or cleared: the annotation tokens remain.
  const kept = tokenSnapshot(file).filter((t) => t.end <= colon || t.start >= close);
  expect(kept).toEqual(tokenSnapshot(control).filter((t) => t.end <= colon || t.start >= close));
  const droppedRange = tokenSnapshot(file).filter((t) => t.start >= colon && t.end <= close);
  expect(droppedRange.map((t) => t.text).slice(0, 2)).toEqual([":", "Promise"]);
});

test("comments in the discarded annotation stay in the comment list", () => {
  const source = `class C { *[x /*a*/ : /*b*/ string /*c*/]() {} }`;
  const file = parse(source, { ...ts, attachComments: true, tokens: true });
  const colon = source.indexOf(": /*b*/");
  expect(file.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
    ["A computed property name cannot have a type annotation", colon, colon + 1],
  ]);
  expect(file.comments.map((c) => c.value)).toEqual(["a", "b", "c"]);
  expect(tokenSnapshot(file).some((t) => t.text === "string")).toBe(true);
});


test("escaped key names and string-pool prefix states match the delete-only oracle", () => {
  const escaped = [
    ["no prefix", String.raw`class C { *[x: "\u0061"]() {} }`],
    ["warm same decoded string", String.raw`const warm = "\u0061"; class C { *[x: "\u0061"]() {} }`],
    ["different decoded string", String.raw`const warm = "\u0062"; class C { *[x: "\u0061"]() {} }`],
    ["same value from unescaped literal", String.raw`const warm = "a"; class C { *[x: "\u0061"]() {} }`],
    ["later reuse of decoded string", String.raw`class C { *[x: "\u0061"]() {} } const later = "\u0061";`],
    ["escaped key plus later reuse", String.raw`let x = 0; class C { *[\u0078: "\u0061"]() {} } const later = "\u0061";`],
  ] as const;
  for (const [label, source] of escaped) {
    const file = parse(source, { ...ts, tokens: true });
    const colon = source.indexOf(":", source.indexOf("*["));
    expect(file.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
      ["A computed property name cannot have a type annotation", colon, colon + 1],
    ]);
    const classNode = (file.program.body as any[]).find((node) => node.type === "ClassDeclaration");
    const method = classNode.body.body[0];
    expect(method.type).toBe("MethodDefinition");
    expect(method.computed).toBe(true);
    expect(method.key.name).toBe("x");
    expect(method.key.typeAnnotation).toBeNull();
    const close = source.lastIndexOf("]", method.value.start);
    const oracle = source.slice(0, colon) + " ".repeat(close - colon) + source.slice(close);
    const control = parse(oracle, { ...ts, tokens: true });
    expect(control.diagnostics).toEqual([]);
    expect(file.program).toEqual(control.program);
    expect(file.bindings.map((b) => [b.name, b.scope.kind])).toEqual(
      control.bindings.map((b) => [b.name, b.scope.kind]),
    );
    expect(file.references.map((r) => r.name)).toEqual(control.references.map((r) => r.name));
    expect(serializedCounts(file)).toEqual(serializedCounts(control));
    expect(tokenSnapshot(file).some((t) => t.start === colon && t.text === ":")).toBe(true);
  }
});

test("the regular generator index signature and all nearby 650 forms are not recolored", () => {
  const retained = parse(`class C { *[x: string]: number; tail = 2 } let after = 3;`, ts);
  expect(retained.diagnostics.map((d) => [d.message, d.start, d.end])).toEqual([
    ["Index signatures only accept 'readonly', 'static', and accessibility modifiers", 10, 12],
  ]);
  expect((retained.program.body[0] as any).body.body.map((m: any) => m.type)).toEqual([
    "TSIndexSignature",
    "PropertyDefinition",
  ]);
  expect(retained.bindings.map((b) => b.name)).toEqual(["C", "x", "after"]);

  for (const source of [
    "class C { *[x: string() {} }",
    "class C { *[x: string[]() {} }",
    "class C { *[x: ]() {} }",
    "class C { static *[x: string]() {} }",
    "class C { async *[x: string]() {} }",
    "class C { @dec *[x: string]() {} }",
    "class C { *[x, y: T]() {} }",
    "class C { *[x: [a?: string, b: number]]() {} }",
    "class C { *[x: { [y: string](): void }]() {} }",
    "class C { *[this: string]() {} }",
    "class C { *[super.x: string]() {} }",
    "class C { *[x.y: string]() {} }",
    "class C { *[x + y: string]() {} }",
    "class C { *[1: string]() {} }",
  ]) {
    expect(parse(source, ts).program.body).toHaveLength(0);
  }

  for (const source of [
    "class C { [x: string]: number; tail = 1 }",
    "class C { *[x]() { yield x; } }",
    "class C { *[x ? y : z]() { yield y; } }",
    "class C { *[{a: 1}]() {} }",
  ]) {
    expect(parse(source, ts).diagnostics).toEqual([]);
    expect(parse(source, ts).program.body).toHaveLength(1);
  }

  // Context-sensitive binding failures are proven by the same BindingIdentifier
  // check (not a tag lookup), so they stay on the 650 path.
  const contextYields = [
    parse("function* g() { class C { *[yield: string]() {} } }", ts),
    parse("async function f() { class C { *[await: string]() {} } }", ts),
  ];
  for (const file of contextYields) {
    expect(file.diagnostics.some((d) => d.message.includes("cannot be used as a binding identifier"))).toBe(true);
    expect(JSON.stringify(file.program)).not.toContain('"MethodDefinition"');
  }

  const js = parse("class C { *[x: string]() {} }", { lang: "js" });
  expect(js.program.body).toHaveLength(0);
  expect(js.diagnostics.length).toBeGreaterThan(0);
});

test("TSX uses the same slice and detached edits reparse without an assertion or ghost type", () => {
  const source = `let x = 1;
let y = 2;
class C { *[x: string]() { yield x; } tail = 2; }
let after = 3;`;
  const file = parse(source, { ...ts, lang: "tsx" });
  expect(file.diagnostics).toHaveLength(1);
  const jsx = parse(`class C { *[x: string]() { yield <X />; } }`, { ...ts, lang: "tsx" });
  expect(jsx.diagnostics).toHaveLength(1);
  expect((jsx.program.body[0] as any).body.body[0].type).toBe("MethodDefinition");
  const printed = print(file.program).code;
  expect(printed).toContain("*[x]()");
  expect(printed).not.toContain("as ");
  expect(printed).not.toContain(": string");

  const detached = structuredClone(file.program) as any;
  const method = detached.body[2].body.body[0];
  expect(method.key.typeAnnotation).toBeNull();
  method.key.name = "y";
  const edited = print(detached).code;
  expect(edited).toContain("*[y]()");
  const reparsed = parse(edited, ts);
  expect(reparsed.diagnostics).toEqual([]);
  expect(reparsed.bindings.some((b) => b.name === "y" && b.scope.kind === "module")).toBe(true);
  expect(reparsed.references.some((r) => r.name === "y" && r.binding?.name === "y")).toBe(true);
});
