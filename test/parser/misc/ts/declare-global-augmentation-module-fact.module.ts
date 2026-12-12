// A file with an import or export is an external module, so a top level
// `declare module "x"` is a module augmentation rather than an ambient module
// declaration: a `global` directly inside it reports TS2669, and a nested module
// declaration reports TS2435.
//
// tsc also reports TS2664 (whether the augmented module exists), which needs the
// program, so these cases do not carry it.
import "side-effect";

// tsc: TS2669 -- anchored on `global`
declare module "m" {
  global { }
}

// tsc: TS2435 -- the quoted name of the nested block
declare module "a" {
  module "b" { }
}
