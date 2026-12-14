class A {
  x = { b: 1 };
  #x = { b: 1 };

  f() {
    let plain: typeof this.x;
    let privateName: typeof this.#x;
  }
}

declare const foo: A;
type Plain = typeof foo.x;
type Private = typeof foo.#x;
type PlainNested = typeof foo.x.b;
type PrivateNested = typeof foo.#x.b;
