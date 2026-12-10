// A `declare` modifier repeats what an ambient context already says (TS1038), and
// an ambient variable cannot have an initializer unless it is a const (TS1039).
declare module "m" {
  declare var a: number;
  var b = 1;
}

declare namespace N {
  declare const c: number;
  const d = 1;
}

declare var e = 1;

declare const f = 1;

// the same rule reaches a declaration behind `export`
declare module "n" {
  export declare const g: number;
}
