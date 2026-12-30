// Illegal parameter-property modifiers are kept as ordered recovery records
// on the parameter pattern, without giving them TSParameterProperty meaning.
function one(private x: number) {}
function two(public readonly x: number) {}
function ordered(readonly public x: number) {}
function repeated(private private x: number) {}
function defaulted(private x = 1) {}
function destructured(private { a }: { a: number }) {}
function rest(readonly ...args: number[]) {}

// Legal names and legal constructor parameter properties stay unchanged.
function named(readonly: number) {}
function alsoNamed(private = 1) {}
class C {
  constructor(private x: number) {}
}

// TS `this` is a special parameter, not an ordinary binding: a modifier run
// followed by it falls back to the parent parse and diagnostics.
function thisParam(private this: T) {}
function thisMulti(public readonly this: T) {}
declare function declaredThis(private this: T): void;
class D {
  get value(private this: T) {}
}
class E {
  constructor(private this: T) {}
}
function thisPlain(this: T) {}
function missingBinding(private ...) {}
function restThis(private ...this: T[]) {}

// A binding that was already read survives a bad annotation/default; no type
// placeholder is invented. A real `=` with an empty RHS reuses the existing
// zero-width missing-expression placeholder.
function missingType(private x: ) {}
function missingDefault(private x = ) {}
function missingTypedDefault(private x: number = ) {}
function missingDefaultNext(private x: number = , y: string) {}
function partialDefault(private x = a + ) {}
