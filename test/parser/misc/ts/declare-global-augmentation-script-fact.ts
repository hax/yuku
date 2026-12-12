// Without an import or export the file is a script: the top level ambient module
// declaration is exactly the container a global augmentation is allowed in, and a
// module declaration directly inside it may nest. tsc reports nothing here.
declare module "m" {
  global { }
}

declare module "a" {
  module "b" { }
}
