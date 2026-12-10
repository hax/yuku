// Every line here is legal for tsc: a module file may host a global augmentation,
// and ambient declarations keep their overloads and initializers.
export { }

declare global { }

declare namespace N {
  function h(): void;
  function h(x: number): void;
}

declare function g(): void;
declare function g(x: number): void;

declare enum E { A = 1 }

declare class C {
  readonly x = 1;
  y: number;
  m(): void;
}

declare const c: number;

interface I { }

type T = string;
