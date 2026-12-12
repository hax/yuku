// In an ambient context a `const` may keep its initializer only when it is a
// literal (TS1254); a readonly class property is a const too.
declare const literal = 1;
declare const text = "s";
declare const noSubstitution = `t`;
declare const negative = -1;
// tsc: TS1254 -- a call is not a literal
declare const call = foo();

declare namespace D {
  // tsc: TS1254
  const sum = 1 + 2;
}

declare class C {
  static readonly literal = 1;
  static readonly negative = -2;
  readonly text = "s";
  // tsc: TS1254
  static readonly call = foo();
  // tsc: TS1254
  readonly nested = 1 + 2;
}

// tsc: TS1254 on `SomeEnum.A` -- it is not an enum here, and telling that apart
// needs types, so yuku stays silent (a literal enum reference is legal).
declare const reference = SomeEnum.A;
