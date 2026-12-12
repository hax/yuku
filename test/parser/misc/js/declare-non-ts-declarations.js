// tsc parses these declarations in a JavaScript file and reports the kind on the
// name: TS8006 for interface / enum / namespace / module, TS8008 for a type alias.
interface I { a: number }   // tsc: TS8006
type T = number;            // tsc: TS8008
enum E { A }                // tsc: TS8006
namespace N { }             // tsc: TS8006
module M { }                // tsc: TS8006

declare namespace DN { }    // tsc: TS8006
declare interface DI { }    // tsc: TS8006
declare type DT = number;   // tsc: TS8008
declare enum DE { A }       // tsc: TS8006

// silent: an ambient module declaration is legal in a JS file, and the quoted
// name is not a TS8006 anchor
declare module "m" { }
module "n" { }
