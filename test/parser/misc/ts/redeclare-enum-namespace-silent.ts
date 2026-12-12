// 普通 enum 与 namespace 合并是合法的，const enum 之间也合并；两种都应沉默。同样的形状
// 换成 const enum 就会报 TS2567，见 redeclare-enum-namespace.ts。
enum Merged { A }
namespace Merged { export var B = 1; }

const enum Twice { A = 1 }
const enum Twice { B = 2 }

declare enum Ambient { A }
namespace Ambient { export var B = 1; }
