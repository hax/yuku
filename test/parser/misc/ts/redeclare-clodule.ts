// 类与同名命名空间合并：静态成员与命名空间导出成员同名时，tsc 在两侧声明位各报一条
// TS2300（Duplicate identifier）。内建的 prototype 没有源码声明位，只报命名空间一侧。
class C { static x = 1; }
namespace C { export var x = 2; }

// 命名空间在前、类在后：多一条 TS2434，锚在命名空间名上
namespace D { export var y = 1; }
class D { static y = 2; }

// 命名空间导出 function / class 与静态成员同名，结果一样
class E { static f() {} static K = 1; }
namespace E { export function f() {} export class K {} }

// 两段命名空间体各导出同名成员，加上类的静态成员，三处各一条
class F { static z = 0; }
namespace F { export var z = 1; }
namespace F { export var z = 2; }

// 内建 prototype：命名空间导出 prototype 与类的内建静态成员冲突，只报命名空间一侧
class G {}
namespace G { export var prototype = 1; }

// 显式写出的静态 prototype 也是一条，两侧都报
class H { static prototype = 1; }
namespace H { export var prototype = 2; }
