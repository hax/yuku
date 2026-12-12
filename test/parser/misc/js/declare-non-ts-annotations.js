// A declaration that only a `declare` modifier reaches is parsed as TypeScript in
// a JavaScript file, and tsc reports the TypeScript-only parts: TS8010 on each
// type annotation, TS8017 on a body-less signature.
declare const x: number;                  // tsc: TS8010 on `number`
declare function f(a: boolean): void;     // tsc: TS8017 and TS8010 on `boolean`

declare class C {
  m(x: string): void;                     // tsc: TS8017 and TS8010 on `string`
  constructor(public y: number);          // tsc: TS8017, TS8012 and TS8010
}

// tsc reports no TS8010 on a return type annotation
declare function g(): number;
