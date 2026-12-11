// TS1038 reports a `declare` modifier only on a statement directly inside an
// ambient module block. A block, a function body, and a class body inherit the
// ambient flag without being one, so a `declare` there reports TS1234 (plus
// TS1036 or TS1183) and nothing on the modifier.
declare namespace Ambient {
  declare module "direct" { }            // tsc: TS1038 and TS2435
  { declare module "inBlock" { } }       // tsc: TS1036 and TS1234
  function inFunction() {
    declare module "inFunction" { }      // tsc: TS1183 and TS1234
    { declare module "inNestedBlock" { } } // tsc: TS1234
  }
  class InClass {
    method() {
      declare module "inMethod" { }      // tsc: TS1183 and TS1234
    }
  }
  declare var direct: number;            // tsc: TS1038
  declare namespace DirectNamespace { }  // tsc: TS1038
}

namespace Plain {
  declare module "inNamespace" { }       // tsc: TS2435
  { declare module "inPlainBlock" { } }  // tsc: TS1234
}
