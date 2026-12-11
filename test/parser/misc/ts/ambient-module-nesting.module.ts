// An ambient module declaration belongs at the top level of a file, and a module
// block below it reports TS2435 on the quoted name.
//
// tsc also reports TS2664 on the top level declarations here, which needs the
// program to tell whether the module exists, so these cases do not carry it.
export { }

// tsc: TS1038 and TS2435
declare module "outerZ" {
  declare module "ambZ" { }
}

// tsc: TS1038 and TS2435
declare namespace NSX {
  declare module "ambN" { }
}

// tsc: TS1038 and TS2435
declare global {
  declare module "ambG" { }
}

// tsc: TS2435 -- the enclosing block need not be ambient
namespace N {
  declare module "m" { }
}

// tsc: TS2664 and TS1038 and TS2435 and TS1038 and TS2435 -- every block below the
// top level reports its own, the innermost name last
declare module "chain" {
  declare module "inner" {
    declare module "innermost" { }
  }
}

// tsc: TS1038 and TS1038 and TS2435 -- the innermost name is the anchor
declare namespace A {
  declare namespace B {
    declare module "c" { }
  }
}

// tsc: TS2664 and TS2668 and TS1038 and TS2435 -- `export` keeps it in the block
declare module "wrapped" {
  export declare module "exported" { }
}

// tsc: TS2664 and TS2435 -- a namespace between the blocks does not lift the rule
declare module "outer" {
  namespace Mid {
    declare module "deep" { }
  }
}

// tsc: TS1234 -- a function body is not a module block, so this is not TS2435
function body() {
  declare module "inFunction" { }
}
