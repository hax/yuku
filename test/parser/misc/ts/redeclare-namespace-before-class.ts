// TS2434：实例化、非 ambient 的命名空间排在与之合并的 class 或函数声明之前。
namespace C { export var x = 1; }
class C { static x = 2; }

// 排在函数声明的实现之前也一样（重载签名不计）
namespace f { export var y = 1; }
function f(): void;
function f() {}

// class 在前时没有这一条
class D { static z = 1; }
namespace D { export var z = 2; }

// 空命名空间不实例化，没有 TS2434，也不占值空间
namespace E {}
class E {}

// enum 不是这条规则的合并对象
namespace F { export var w = 1; }
enum F { w = 2 }

// ambient 合并特例：declare 的命名空间与 class 都不查
declare namespace G { var v: number; }
declare class G { static v: number; }
