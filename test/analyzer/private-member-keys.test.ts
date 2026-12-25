import { describe, expect, test } from "bun:test";
import { parse, print } from "yuku";

const privateMemberMessage = "Private identifiers are not allowed outside class bodies";

describe("TS interface private member keys", () => {
  test("property anchors its key and method anchors its full signature", () => {
    const source = `interface I { #p: number; #m<T>(x: T): T; x: number; }`;
    const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      privateMemberMessage,
      privateMemberMessage,
    ]);
    const pStart = source.indexOf("#p");
    const mStart = source.indexOf("#m");
    const mEnd = source.indexOf(";", mStart) + 1;
    expect(file.diagnostics.map((diagnostic) => [diagnostic.start, diagnostic.end])).toEqual([
      [pStart, pStart + 2],
      [mStart, mEnd],
    ]);
    const members = (file.program.body[0] as any).body.body;
    expect(members[0].key).toMatchObject({ type: "PrivateIdentifier", name: "p" });
    expect(members[1].key).toMatchObject({ type: "PrivateIdentifier", name: "m" });
    expect(members[2].key).toMatchObject({ type: "Identifier", name: "x" });
    expect(file.bindings.map((binding) => binding.name)).toEqual(["I", "T", "x"]);
    expect(file.bindings.map((binding) => binding.name)).not.toContain("p");
    expect(file.bindings.map((binding) => binding.name)).not.toContain("#p");
    expect(file.references.map((reference) => reference.name)).not.toContain("p");
  });

  test("readonly private entries stay parent failures", () => {
    for (const source of [
      `interface I { readonly #p: number; }`,
      `interface I { readonly #m(): void; }`,
      `interface I { readonly #\\u0070: number; }`,
    ]) {
      const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
      expect(file.program.body).toHaveLength(0);
      expect(file.diagnostics.some((diagnostic) => diagnostic.message === privateMemberMessage))
        .toBe(false);
    }
  });

  test("type literals, object literals, destructuring and accessors stay parent failures", () => {
    for (const source of [
      `type T = { #p: number; x: number };`,
      `const o = {#x: 1, y: 2};`,
      `const o = {#m() { return 1; }, y: 2};`,
      `const {#x: local} = obj;`,
      `interface I { get #g(): number; set #s(v: number); }`,
      `interface I { #\\u0070: number; x: number; }`,
    ]) {
      const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
      expect(file.program.body).toHaveLength(0);
      expect(file.diagnostics.some((diagnostic) => diagnostic.message === privateMemberMessage))
        .toBe(false);
    }
  });

  test("computed private expressions and class private members stay baseline", () => {
    const computed = parse(`interface I { [#x]: number; x: number; }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(computed.program.body).toHaveLength(1);
    expect(computed.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers are only allowed in class bodies and may only be used as part of a" +
        " class member declaration, property access, or on the left-hand-side of an 'in'" +
        " expression",
    ]);
    expect((computed.program.body[0] as any).body.body[0]).toMatchObject({
      computed: true,
      key: { type: "PrivateIdentifier", name: "x" },
    });

    const classFile = parse(`class C { #x = 1; #m() {} }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(classFile.diagnostics).toHaveLength(0);
    expect(classFile.bindings.map((binding) => binding.name)).toEqual(["C"]);
    expect(print(classFile).code).toBe(`class C {\n  #x = 1;\n  #m() {}\n}`);
  });

  test("#96 unclosed type parameters keep interface/successor and original diagnostics, print drops <T", () => {
    const source = `interface I { #m<T(): void; y: number }`;
    const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(file.diagnostics.map((diagnostic) => [diagnostic.start, diagnostic.end, diagnostic.message]))
      .toEqual([
        [18, 19, "Expected '>' to close the type parameter list, but found '('"],
        [14, 27, privateMemberMessage],
      ]);
    expect(file.program.body).toHaveLength(1);
    const members = (file.program.body[0] as any).body.body;
    expect(members).toHaveLength(2);
    expect(members[0]).toMatchObject({
      type: "TSMethodSignature",
      key: { type: "PrivateIdentifier", name: "m" },
      typeParameters: null,
      params: [],
      returnType: { type: "TSTypeAnnotation" },
    });
    expect(members[1]).toMatchObject({ type: "TSPropertySignature", key: { name: "y" } });
    expect(file.bindings.map((binding) => binding.name)).toEqual(["I"]);
    expect(file.references).toHaveLength(0);

    const printed = print(file).code;
    expect(printed).toBe(`interface I {\n  #m(): void;\n  y: number;\n}`);
    const reparsed = parse(printed, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(reparsed.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      privateMemberMessage,
    ]);

    const ordinary = parse(`interface I { m<T(): void; y: number }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(ordinary.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Expected '>' to close the type parameter list, but found '('",
    ]);
    expect(print(ordinary).code).toBe(`interface I {\n  m(): void;\n  y: number;\n}`);
    expect(
      parse(print(ordinary).code, { path: "input.ts", analyze: true, semanticErrors: true })
        .diagnostics,
    ).toHaveLength(0);
  });

  test("detached interface key edits print and reparse without new bindings", () => {
    const file = parse(`interface I { "#p": number; "#m"(): void; x: number; }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(file.diagnostics).toHaveLength(0);
    const detached = structuredClone(file.program);
    const members = (detached.body[0] as any).body.body;
    for (const [index, name] of [[0, "p"], [1, "m"]] as const) {
      const key = members[index].key;
      members[index].key = { type: "PrivateIdentifier", name, start: key.start, end: key.end };
    }
    file.program.body[0] = detached.body[0]!;
    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual(["I"]);
    expect(file.references.map((reference) => reference.name)).toEqual([]);
    const printed = print(file).code;
    expect(printed).toBe(`interface I {\n  #p: number;\n  #m(): void;\n  x: number;\n}`);
    const reparsed = parse(printed, { path: "input.ts", analyze: true, semanticErrors: true });
    expect(reparsed.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      privateMemberMessage,
      privateMemberMessage,
    ]);
    expect(reparsed.bindings.map((binding) => binding.name)).toEqual(["I"]);
  });
});
