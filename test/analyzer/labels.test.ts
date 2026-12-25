import { describe, expect, test } from "bun:test";
import { parse } from "yuku";

describe("private break/continue labels", () => {
  test("break #x keeps # and does not resolve an ordinary x label", () => {
    const file = parse(`x: { break #x; }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    const statement = (file.program.body[0] as any).body.body[0];
    expect(statement.label).toMatchObject({ type: "Identifier", name: "#x" });
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers are not allowed outside class bodies.",
      "Cannot find label '#x'",
    ]);
    expect(file.bindings).toHaveLength(0);
    expect(file.references).toHaveLength(0);
  });

  test("continue #x keeps # and does not resolve an ordinary x label", () => {
    const file = parse(`x: { continue #x; }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    const statement = (file.program.body[0] as any).body.body[0];
    expect(statement.label).toMatchObject({ type: "Identifier", name: "#x" });
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers are not allowed outside class bodies.",
      "Cannot find label '#x'",
    ]);
    expect(file.bindings).toHaveLength(0);
    expect(file.references).toHaveLength(0);
  });

  test("ordinary labels and ASI keep their behavior", () => {
    const file = parse(
      `x: { break x; }\nouter: for (;;) { continue outer; }\nouter: for (;;) { break\n#x; }`,
      { path: "input.ts", analyze: true, semanticErrors: true },
    );
    expect(file.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Private identifiers are only allowed in class bodies and may only be used as part of a class member declaration, property access, or on the left-hand-side of an 'in' expression",
    ]);
    const first = (file.program.body[0] as any).body.body[0];
    expect(first.label).toMatchObject({ type: "Identifier", name: "x" });
    const asi = (file.program.body[2] as any).body.body.body[0];
    expect(asi.label).toBeNull();
  });

  test("escaped private label and private label definition stay parent behavior", () => {
    const escaped = parse(`x: { break #\\u0078; }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    const escapedLabel = (escaped.program.body[0] as any).body.body[0].label;
    expect(escapedLabel.name).toBe("x");
    expect(escaped.diagnostics.map((diagnostic) => diagnostic.message)).toEqual([
      "Expected an identifier, but found '#\\u0078'",
    ]);

    const definition = parse(`#x: { break #x; }`, {
      path: "input.ts",
      analyze: true,
      semanticErrors: true,
    });
    expect(definition.program.body[0]?.type).toBe("ExpressionStatement");
    expect(definition.bindings).toHaveLength(0);
  });
});
