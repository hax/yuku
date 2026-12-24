// 类型实参仍留在继承项 type_arguments 槽；列表与泛型调用形态不重排。
interface I1 extends A<T> {}
interface I2 extends A<T>, B {}
class C1 implements A<T> {}
class C2 implements A<T>, B {}
interface I3 extends A<<T>(x: T) => T> {}
interface I4 extends A<T>(x) {}
class C3 implements A<T>(x) {}
