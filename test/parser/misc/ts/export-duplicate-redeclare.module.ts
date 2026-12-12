// TS2323：导出名在导出表里并进了不止一条值声明，tsc 在每个声明位与说明符位各报一条，
// 说明符位另有 TS2484。
export var a = 1;
export { a };

// 同一条导出声明里的两个同名声明
export var b = 1, b = 2;

// 接口不计入声明数，但与变量合并后每个声明位都报
export interface C {}
export var C = 1;
export { C };

// 类与说明符
export class D {}
export { D };

// 类型 alias 容许与另一个值合并，两条以内不报；再并一条说明符就超了
export type E = number;
export const E = 1;
const local = 1;
export { local as E };
