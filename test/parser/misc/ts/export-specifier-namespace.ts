// namespace 里的 `export { a }`：导出名已由同一个 namespace 导出时，tsc 在说明符上报
// TS2484，另把 `export` 声明本身报成 TS1194；正常写法与写在后面的声明都不报。
namespace Value {
  export var a = 1;
  export { a };
}

namespace Ambient {
  export var a: number;
  export { a };
}

declare namespace Declare {
  export var a: number;
  export { a };
}

// 任何种类的导出声明都相撞：interface / type alias / enum / namespace / function / class
namespace Kinds {
  export interface I {}
  export { I };
  export type T = number;
  export { T };
  export enum E { A }
  export { E };
  export namespace M { export var v = 1; }
  export { M };
  export function fn(): void {}
  export { fn };
  export class K {}
  export { K };
}

// 说明符的 local 可以导出成别的名字，只要它在体里有声明
namespace Renamed {
  const local = 1;
  export var taken = 1;
  export { local as taken };
}

// 合并的两段 namespace 体共用一张导出表
namespace Merged { export var shared = 1; }
namespace Merged { export { shared }; }
