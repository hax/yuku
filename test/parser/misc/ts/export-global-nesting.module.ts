// TS2669 and TS2670 anchor on the name of the `global` declaration, and an
// `export` modifier wraps the declaration without moving it: a module block still
// decides both for its own statements.
export { };

export declare global { }                  // tsc: TS2668; a file's top level holds one
declare global { }                         // legal: directly nested in a module

namespace NonAmbient {
  export declare global { }                // tsc: TS2668 and TS2669
  export global { }                        // tsc: TS2668, TS2669 and TS2670
}

declare namespace Ambient {
  export declare global { }                // tsc: TS2668 and TS1038
}
