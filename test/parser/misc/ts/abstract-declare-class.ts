// tsc 7.1.1-rc: `declare` must precede `abstract` (TS1029), both at the top
// level and in a block; the legal order and `abstract` methods stay silent.
abstract declare class A {
  abstract m(): void;
}

{
  abstract declare class B {}
}

declare abstract class C {
  abstract m(): void;
}
