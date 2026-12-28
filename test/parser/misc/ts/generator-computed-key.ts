let x = 1;
class C {
  *[x: string](a: number): Iterable<number> {
    yield a;
    yield x;
  }
  tail = 2;
}
let after = 3;

// The star still belongs to an (invalid) index-signature-like member here.
class Retained { *[x: string]: number; tail = 4 }

// Existing forms outside the slice.
class LegalIndex { [x: string]: number; tail = 5 }
class LegalGenerator { *[x]() { yield x; } tail = 6 }
class ConditionalGenerator { *[x ? y : z]() { yield y; } }

// These stay on the 650 parent path.
class MissingBracket { *[x: string() {} }
class MissingType { *[x: ]() {} }
class Modifier { static *[x: string]() {} }
class Commented { *[x /*a*/ : /*b*/ string /*c*/]() {} }
