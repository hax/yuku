// #34：命名空间里的 export 形式与语句位置上的 export assignment / export as namespace。
// 命名空间不许 export 声明（TS1194），但 ambient 命名空间的 `export {}` 是合法的；
// `export =`（TS1063）、`export as namespace`（TS1316）、`export default`（TS1319）
// 在命名空间里各有自己的码。
namespace NamespaceForms {
  export {}                                  // tsc: TS1194
  export { missing }                         // tsc: TS1194
  export * from "m"                          // tsc: TS1194
  export const kept = 1                      // tsc: silent -- 模块元素
  export = 1                                 // tsc: TS1063
  export as namespace F                      // tsc: TS1316
  export default 1                           // tsc: TS1319
  export default class Declared {}           // tsc: TS1319（锚在 default 上）
}

declare namespace AmbientForms {
  export {}                                  // tsc: silent -- ambient 命名空间
  export { missing }                         // tsc: silent
  export * from "m"                          // tsc: TS1194 -- 带来源的 export 仍然不许
  export const kept = 1                      // tsc: silent
  export = 1                                 // tsc: TS1063
  export as namespace F                      // tsc: TS1316
  export default 1                           // tsc: TS1319
}

// 语句位置：export assignment 只能在文件或模块声明的顶层
{
  export = 1                                 // tsc: TS1231
  export as namespace F                      // tsc: TS1316
}

function nested() {
  export = 1                                 // tsc: TS1231
}

label1: export = 1                           // tsc: TS1344 and TS1231
label2: export as namespace F                // tsc: TS1344 and TS1316
