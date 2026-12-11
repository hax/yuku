// The same container accounting inside an external module, where a `declare
// global` block is the ambient container a script file does not have.
export { };

declare global {
  1 + 1;                                  // tsc: TS1036
  2 + 2;                                  // silent: the module block already reported
  { 3 + 3; }                              // tsc: TS1036 on the inner statement only
}

declare namespace Ambient {
  ;                                       // tsc: TS1036
}

function implementation() { 4 + 4; }       // tsc: TS1183, and nothing directly inside
