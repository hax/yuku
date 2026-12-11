// TS1036 charges one report to each statement container: the first statement of a
// block, a module block, or a declaration file reports it and the rest of that
// container stays silent. A statement that declares something reports its own
// placement instead, and a function body spends its container's report on TS1183.
declare namespace Ambient {
  1 + 1;                                  // tsc: TS1036
  2 + 2;                                  // silent: the module block already reported
  { 3 + 3; }                              // tsc: TS1036 on the inner statement only
  var declared: number;                   // silent: a declaration
  if (true) { 4 + 4; }                    // tsc: TS1036 on the inner statement only
  function implementation() { 5 + 5; }    // tsc: TS1183, and nothing directly inside
  class WithStatic { static { 6 + 6; } }  // tsc: TS1036 inside the static block
}

declare global {                          // tsc: TS2669 at the top level of a script
  ;                                       // tsc: TS1036
}

declare module "m" {                      // an ambient module in a script file
  7 + 7;                                  // tsc: TS1036
}
