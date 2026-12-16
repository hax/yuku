// `export` 写在 declare / abstract 后面：tsc 照样把它解析成带这两个修饰符的声明，
// 只在 `export` 上报 TS1029，并保留 `declare` 的 ambient 语义（不降级成普通
// `export class`，所以实现体还会报 TS1183）。
abstract export class A {}                   // tsc: TS1029
declare export class B {}                    // tsc: TS1029
declare export class C { m() { return 1; } } // tsc: TS1029 and TS1183
declare abstract export class D {}           // tsc: TS1029
abstract export declare class E {}           // tsc: TS1029
declare export interface I {}                // tsc: TS1029
declare export type T = number;              // tsc: TS1029
declare export function f(): void;           // tsc: TS1029
declare export const enum K { A }            // tsc: TS1029
declare export var v: number;                // tsc: TS1029
declare export namespace N {}                // tsc: TS1029
declare export
class F {}                                   // tsc: TS1029（`export` 后换行合法）
// tsc 7.1.1-rc：`declare` 必须排在 `abstract` 前面，第一条错位在 `declare` 上
abstract declare export class G {}           // tsc: TS1029（锚 declare）
