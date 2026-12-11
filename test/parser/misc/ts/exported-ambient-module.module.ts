// An ambient module declaration and a module augmentation are visible without
// `export`, so the modifier is TS2668 on the `export` token. A namespace is not
// an ambient module, and an ambient module needs no `export`.
//
// The statement-position `export` below also reports the export placement rule,
// which tsc leaves to TS1234; that rule is outside this file.
export { };

export declare module "topLevel" { }      // tsc: TS2664 and TS2668

declare namespace Nested {
  export declare module "inNamespace" { }  // tsc: TS1038 and TS2435 and TS2668
}

declare module "outer" {
  export declare module "inner" { }        // tsc: TS2664 and TS1038 and TS2435 and TS2668
}

{ export declare module "inBlock" { } }    // tsc: TS1234 and TS2668

export declare namespace Plain { }         // tsc: silent -- a namespace

declare module "notExported" { }           // tsc: TS2664

export declare global { }                  // tsc: TS2668
