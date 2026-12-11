// TS1035: a quoted module name says the declaration is an ambient module, so only
// an ambient declaration may use one. tsc anchors it on the name, and a statement
// it already placed is only TS1234.
module "AtTop" {}                          // tsc: TS1035
namespace Plain {
  module "InNamespace" {}                  // tsc: TS1035 and TS2435
}
declare namespace Ambient {
  module "InAmbient" {}                    // tsc: TS2435
}
{ module "InBlock" {} }                    // tsc: TS1234 only
function inFunction() { module "InFunction" {} }         // tsc: TS1234 only
declare module "Declared" {}               // legal
