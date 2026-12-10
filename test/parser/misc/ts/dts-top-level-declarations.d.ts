// A top-level declaration in a .d.ts file needs `declare` or `export`, except for
// an interface, a type alias, and an import or export declaration (TS1046).
const a: number;
var b: number;
let c: number;
function f(): void;
class C { }
enum E { A }
namespace N { }
abstract class D { }
module "m" { }

// TS1046 and, because the file is ambient, TS1039 on the initializer
var g = 1;
