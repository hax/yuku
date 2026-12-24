interface I1 extends (A) {}
class C1 implements (ns.A) {}
interface I2 extends (A<T>) {}
interface I3 extends (A)<T> {}
interface I4 extends (ns).A {}
interface I5 extends ((ns).A) {}
interface I6 extends (typeof A) { x: number }
interface I7 extends (a,b) {}
class C2 implements (makeBase()) {}
class C3 implements (ns?.B) {}
interface I8 extends /re/ {}
interface I9 extends (A<T>).B {}
