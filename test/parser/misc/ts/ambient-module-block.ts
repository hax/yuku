// In a script file an ambient module declaration may nest a global augmentation,
// and everything inside it is already ambient.
declare module "m" {
  global { }

  export function f(): void;
  export function f(x: number): void;

  var v: number;
}
