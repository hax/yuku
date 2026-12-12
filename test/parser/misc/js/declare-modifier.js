// tsc: TS8009 -- the modifier is TypeScript only. A body-less function declaration
// also reports TS8017 over the whole signature.
declare var x;
declare let y, z;
declare const w = 1;
declare class C { }
declare function f(): void;
declare function g() { }
