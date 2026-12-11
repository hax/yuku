// Every declaration here is legal for tsc, so the statements that reach the
// TS2435 rule below the top level stay silent.

// tsc: no diagnostic -- a namespace may nest in a namespace
declare namespace Legal {
  namespace Inner { }
}

// tsc: no diagnostic from this rule -- a module declaration with an identifier
// name is TS1540, which is another rule
declare namespace Named {
  module Named2 { }
}

// tsc: no diagnostic -- the top level of a file is where an ambient module belongs
declare module "top-level" { }

// tsc: no diagnostic -- in a script tsc reads a module directly inside the top
// level ambient module declaration as a module augmentation, and that one may nest
declare module "outer" {
  module "inner" { }
}
