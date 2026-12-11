// A script file's top level is not an external module, so an exported `global`
// augmentation in a namespace is TS2669, while an ambient module declaration is
// one of the two places that may hold it directly.
namespace NonAmbient {
  export declare global { }                // tsc: TS2668 and TS2669
  export global { }                        // tsc: TS2668, TS2669 and TS2670
}

declare module "m" {
  export declare global { }                // tsc: TS2668 and TS1038
}
