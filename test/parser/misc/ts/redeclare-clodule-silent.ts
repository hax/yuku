// 合并体的合法面：这些形态 tsc 全部沉默，yuku 也必须沉默。
// class 与 namespace 同名本身
class C {}
namespace C {}

// class 实例成员与命名空间导出同名
class D { x = 1; }
namespace D { export var x = 2; }

// 类型面成员：静态成员占值面，命名空间导出类型占类型面
class E { static x = 1; }
namespace E { export type x = number; export interface y {} }

// 私有静态名不进导出表
class F { static #x = 1; }
namespace F { export var x = 2; }

// 命名空间里没写 export 的成员不占导出表
class G { static x = 1; }
namespace G { var x = 2; }

// 只有类型声明的命名空间不实例化，不占值空间
class H { static x = 1; }
namespace H { export namespace x { export type T = number; } }

// namespace × namespace、interface × interface、enum 成员之间
namespace A { export var x = 1; }
namespace A { export var x = 2; }
interface I { a: number }
interface I { b: string }
enum M { a = 1, b = 2 }

// fundle：函数声明不往合并体里贡献具名成员
function f() {}
namespace f { export var x = 1; export var name = 2; export var length = 3; export var prototype = 4; }

// 嵌套 namespace 同名
namespace N { export namespace P {} }
namespace N { export namespace P {} }
