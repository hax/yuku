// A JavaScript file has no namespace, so tsc says only "module" for a misplaced
// import or export declaration, and an `export` on a declaration is still TS1184.
{ export {} }                              // tsc: TS1474
{ export * from "m"; }                     // tsc: TS1474
{ export default 1; }                      // tsc: TS1258
{ export class InBlock {} }                // tsc: TS1184
{ export default class InDefault {} }      // tsc: TS1184
{ import x from "m"; }                     // tsc: TS1473
function inFunction() { export {} }        // tsc: TS1474
