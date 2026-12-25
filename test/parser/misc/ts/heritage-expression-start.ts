interface ParenTypeof extends (typeof A) { x: number }
interface RegexStart extends /re/ {}
interface RegexFlags extends /a\/b/gi { x: number }
interface RegexAssign extends /=a/ {}
interface ParenSequence extends (A, B) { y: number }
interface ParenThenName extends (A), B { x: number }
interface SequenceThenName extends (A, B), C { x: number }
interface MixedStarts extends A, (typeof B), /re/, C { x: number }
interface ParenMember extends (A).B { x: number }
interface ParenRegex extends (/re/) {}
interface AfterParen extends (typeof A) { x: number }
const after = (A);
class ImplementsParen implements (typeof A) { m() {} }
class ImplementsRegex implements /re/ { m() {} }
function enclosing() {
  interface NestedInterface extends (typeof A) { x: number }
  let after = 3;
}
