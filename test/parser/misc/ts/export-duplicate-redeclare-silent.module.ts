// 2323 的合法面：这些形态 tsc 沉默，yuku 也必须沉默。
// 接口与说明符：接口不计入声明数
export interface I {}
export { I };

// 说明符与另一个名字的声明
export const other = 1;
export { other as renamed };

// 类型 alias 与一个值合并（两条以内合法）
export type T = number;
export const T = 1;

// 枚举与 namespace 导出的名字整条跳过 2323
export enum En { A }
export { En };
export namespace Ns { export var v = 1; }
export { Ns };

// 重载签名与实现只有一条实现
export function overload(): void;
export function overload() {}
