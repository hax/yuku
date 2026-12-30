interface CallHeritage extends makeBase() { x: number }
class MiddleImplements implements A, makeBase(), B { m() {} }
class OptionalImplements implements ns?.B { m() {} }
interface MiddleOptional extends A, ns?.B, B { x: number }
interface ChainedCall extends makeBase()() { x: number }
interface ChainedMember extends makeBase().x { x: number }
interface OptionalMember extends ns?.B.c { x: number }
interface OptionalCall extends ns?.B() { x: number }
interface NonNullHeritage extends makeBase()! { x: number }
interface TypeArgsDot extends A<T>.B { x: number }
interface TypeArgsCall extends A<T>() { x: number }
interface ParenStart extends (typeof A) { x: number }
interface RegexStart extends /re/ {}
class NewStart implements new A() { m() {} }
interface Partial extends makeBase(). { x: number }
interface HeritageMixed extends /re/, makeBase(), ns?.B, Base<T> { x: number }
class HeritageMixedClass implements /re/, makeBase(), ns?.B, Base<T> { m() {} }
enum HeritageEnum { #x = 1, y = 2 }
const afterHeritage = 1;
