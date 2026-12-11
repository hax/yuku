// A quoted name outside an ambient declaration is TS1035 in an external module
// too, where the name is a module augmentation rather than a new module.
export { };

module "InExternalModule" {}              // tsc: TS1035
namespace Plain {
  module "InNamespace" {}                  // tsc: TS1035 and TS2435
}
declare module "Augmented" {}              // legal, and tsc checks the name (TS2664)
