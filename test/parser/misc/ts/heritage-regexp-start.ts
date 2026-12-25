interface RegexStart extends /re/ {}
interface RegexBody extends /re/ { x: number }
interface RegexFlags extends /a\/b/gi { x: number }
interface RegexAssign extends /=a/ {}
interface RegexList extends A, /re/, B { x: number }
interface RegexComment extends /* c */ /re/ { x: number }
interface RegexMember extends /re/.source { x: number }
interface RegexOptional extends /re/?.x { x: number }
interface RegexCall extends /re/() { x: number }
interface RegexNonNull extends /re/! { x: number }
interface RegexTemplate extends /re/`x` { x: number }
interface RegexOptionalCall extends /re/?.() { x: number }
interface RegexTypeArgs extends /re/<T> { x: number }
interface RegexTypeArgCall extends /re/<T>() { x: number }
class ImplementsRegex implements /re/ { m() {} }
interface AfterRegex extends /re/ { x: number }
const after = (B);
interface InvalidFlag extends /re/z { x: number }
interface UnterminatedRegex extends /re { x: number }
const afterUnterminated = 1;
