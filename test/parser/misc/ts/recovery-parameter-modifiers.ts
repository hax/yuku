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
