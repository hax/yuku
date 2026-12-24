// 完整但非名字链的 heritage 表达式：保接口/类/体，按继承项报告限制。
interface I1 extends makeBase() { x: number }
class C1 implements ns?.B { m() {} }
interface I2 extends (typeof A) { x: number }
interface I3 extends /re/ {}
class C2 implements A, makeBase() { m() {} }
class C3 implements /re/ {}
class C4 implements new A() { m() {} }
interface I4 extends ns.A[] {}
class C5 implements ns.A[] {}
