// The same placement rule inside an external module, where `declare global` is
// the ambient container instead of a script-level module declaration.
export { };

declare global {
  declare var directGlobal: number;       // tsc: TS1038
  { declare var inGlobalBlock: number; }  // tsc: TS1036 and TS1184
  function inGlobalFunction() {
    declare var inFunction: number;       // tsc: TS1183 and TS1184
  }
}

declare namespace Ambient {
  declare module "direct" { }             // tsc: TS1038 and TS2435
  { declare module "inBlock" { } }        // tsc: TS1036 and TS1234
}
