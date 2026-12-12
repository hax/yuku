// enum 与同名 namespace 合并：成员与命名空间导出成员同名时两侧各一条 TS2300。
// enum 成员同时占值面与类型面，命名空间导出类型也相撞。
enum E { x = 1 }
namespace E { export var x = 2; }

enum F { y = 1 }
namespace F { export type y = number; }

enum G { f = 1, K = 2 }
namespace G { export function f() {} export class K {} }

// 命名空间在前同样两侧各一条，enum 不触发 TS2434
namespace H { export var z = 1; }
enum H { z = 2 }
