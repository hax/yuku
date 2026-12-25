function f(#x: number, x: number) { return x; }
function optional(#y?: number) { return 1; }
function defaulted(#z: number = 1) { return 1; }
async function asyncFn(#a: number) { return 1; }
function* generatorFn(#b: number) { yield 1; }
class C { #x = 1; m(#p: number) { return p; } }
const o = { m(#q: number) { return q; } };
declare function declared(#r: number): void;
function overloaded(#s: number): void;
function overloaded(s: number) {}
function plain(x) { return x; }
function jsStyle(#j) { return j; }

const arrow = (#a: number) => a;
type F = (#b: number) => void;
function rest(...#c: number[]) {}
class P { constructor(private #d: number) {} }
function escaped(#\u0078: number) {}
function destructure({p:#e}) {}

function unclosed(#u: number) {
