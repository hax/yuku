// A parameter modifier in a JavaScript file is TS8012, not TS2369: tsc does not
// treat the parameter as a parameter property there.
declare class C { constructor(public x: number); }  // tsc: TS8012, TS8017, TS8010
class D { constructor(readonly y) { } }             // tsc: TS8012

// silent: `readonly` is the parameter name when nothing follows it
function plain(readonly) { }
