interface TypeofHeritage extends (typeof A) { x: number }
interface PlusHeritage extends (+A) { x: number }
interface MinusHeritage extends (-A) { x: number }
interface NotHeritage extends (!A) { x: number }
interface BitNotHeritage extends (~A) { x: number }
interface DeleteHeritage extends (delete A) { x: number }
interface VoidHeritage extends (void A) { x: number }
interface TypeofThenName extends (typeof A), B { x: number }
class ImplementsTypeof implements (typeof A) { m() {} }
class ImplementsDelete implements (delete A) { m() {} }
interface TypeofBeforeTail extends (typeof A) { x: number }
const afterRootParen = (B);
function nestedHeritage() {
  interface NestedParenthesized extends (typeof A) { x: number }
  let after = 3;
}
interface ParenOnly extends (A) { x: number }
interface ParenList extends (A, B) { x: number }
interface ParenComma extends (A), B { x: number }
interface ParenSuffix extends (typeof A).x { x: number }
interface ParenAssign extends (typeof A) = B { x: number }
interface ParenTypeArgs extends (typeof A)<T> { x: number }
interface ParenCall extends (typeof A)() { x: number }
interface ParenIndex extends (typeof A)[0] { x: number }
interface ParenBinary extends (typeof A) + B { x: number }
interface DottedOperand extends (typeof A.B) { x: number }
interface DoubleUnary extends (typeof -A) { x: number }
interface NestedParen extends ((typeof A)) { x: number }
interface ThisOperand extends (this) { x: number }
interface LiteralOperand extends (true) { x: number }
interface UnterminatedParen extends (typeof A { x: number }
interface EscapedOperator extends (typ\u0065of A) { x: number }
interface EscapedThis extends (th\u0069s) { x: number }
interface LegacyTypeof extends typeof A { x: number }
interface NewlineBeforeKeyword extends (A
interface NextAfterNewline { y: number }
interface BadAs extends (A as {m<T():void}) { x: number }
interface AfterBadAs { y: number }
