// A declaration file is an ambient context of its own, so its top level is a
// statement container too.
1 + 1;                                    // tsc: TS1036
2 + 2;                                    // silent: the file already reported
{ 3 + 3; }                                // tsc: TS1036 on the inner statement only

declare namespace Ambient {
  { 4 + 4; }                              // tsc: TS1036 on the inner statement only
}

declare module "m" {
  ;                                       // tsc: TS1036
}
