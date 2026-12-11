// TS1235 places a namespace declaration: only the top level of a file, a
// namespace, or a module holds one, and tsc anchors it on the `namespace`
// keyword rather than on the statement.
{ namespace InBlock {} }                   // tsc: TS1235
function inFunction() { namespace InFunction {} }        // tsc: TS1235
class WithMethod { m() { namespace InMethod {} } }       // tsc: TS1235
if (true) namespace InIf {}                // tsc: TS1235
label: { namespace InLabel {} }            // tsc: TS1235

declare namespace Ambient {
  { namespace InAmbientBlock {} }          // tsc: TS1235
  namespace Direct {}                      // legal: a module block holds one
}

namespace Plain {
  namespace Inner {}                       // legal
  module Named {}                          // legal; tsc adds TS1540 for the keyword
}

declare module "m" {
  namespace InAmbientModule {}              // legal
}
