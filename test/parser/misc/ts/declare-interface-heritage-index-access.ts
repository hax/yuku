// A heritage name is an identifier or qualified name with optional type
// arguments; an index access is parsed and reported instead of failing the body.
// tsc: TS2499 over the whole heritage expression
interface I extends ns.A[0] { }

// tsc: TS2499
interface J extends A.B[0][1] { }

// tsc: TS2500 for a class
class K implements ns.A[0] { }

// silent: the plain forms the rule allows
interface L extends ns.A { }
interface M extends ns.A<T> { }
class N implements ns.A { }
