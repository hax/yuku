// tsc: TS8009 -- the modifier is TypeScript only. The shapes below also make tsc
// report TS8010 and TS8017 for the TypeScript-only syntax, which are not modelled.
declare var x;
declare let y, z;
declare const w = 1;
declare class C { }
declare function f(): void;
declare function g() { }
