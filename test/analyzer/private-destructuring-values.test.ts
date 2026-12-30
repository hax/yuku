import { describe, expect, test } from "bun:test";
import { parse } from "yuku";

const privateMessage = "Private identifiers are not allowed outside class bodies";

describe("private const destructuring binding values", () => {
  test("recovers #x as its own binding and leaves ordinary x references intact", () => {
    const source = `const [#x] = arr;
const x = 1;
const keep = x;
const after = keep;
`;
    const file = parse(source, { path: "input.ts", analyze: true, semanticErrors: true });

    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([privateMessage]);
    expect(file.diagnostics[0]).toMatchObject({ start: 7, end: 9 });
    expect(file.bindings.map((binding) => binding.name)).toEqual(["#x", "x", "keep", "after"]);
    expect(file.bindings[0]!.declarations[0]!.start).toBe(7);
    expect(file.references.map((reference) => [reference.name, reference.binding?.name])).toEqual([
      ["arr", undefined],
      ["x", "x"],
      ["keep", "keep"],
    ]);

    file.reanalyze();
    expect(file.bindings.map((binding) => binding.name)).toEqual(["#x", "x", "keep", "after"]);
    expect(file.references.map((reference) => [reference.name, reference.binding?.name])).toEqual([
      ["arr", undefined],
      ["x", "x"],
      ["keep", "keep"],
    ]);
  });

  test("does not turn RHS names or computed keys into bindings", () => {
    const rhs = parse(`const [#x=(#z=2),#y]=arr;`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(rhs.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      privateMessage,
      "Private identifiers are only allowed in class bodies and may only be used as part of a class member declaration, property access, or on the left-hand-side of an 'in' expression",
      "The left-hand side of an assignment expression must be a variable or a property access",
      privateMessage,
    ]);
    expect(rhs.bindings.map((binding) => binding.name)).toEqual(["#x", "#y"]);

    const key = parse(`const { [#k]: #v } = obj;`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(key.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers are only allowed in class bodies and may only be used as part of a class member declaration, property access, or on the left-hand-side of an 'in' expression",
      privateMessage,
    ]);
    expect(key.bindings.map((binding) => binding.name)).toEqual(["#v"]);
  });
});
