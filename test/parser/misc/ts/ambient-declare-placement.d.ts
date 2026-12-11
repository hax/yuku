// A declaration file is ambient from its first token: a namespace body is an
// ambient module block even without `declare`, while a block below it and the
// file's top level are not.
declare namespace Declared {
  declare var a: number;      // tsc: TS1038
}

namespace Plain {
  declare var b: number;      // tsc: TS1038 -- the file is ambient
  { declare var c: number; }  // tsc: TS1036 and TS1184 -- a block is not
}

declare module "m" {
  declare module "n" { }      // tsc: TS1038 and TS2435
}

declare var topLevel: number; // tsc: silent -- the file's top level is not a block
