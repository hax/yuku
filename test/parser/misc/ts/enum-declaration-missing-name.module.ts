// 枚举声明名明确缺失：零宽空名 BindingIdentifier 保住枚举与成员，不吃 `{`；
// 成员作用域与初值引用归属不变，不建空名符号、不以空名导出。
enum { A, B = A }
export enum { A, B = A };

// declare / const enum 的缺名走同一恢复
declare enum { A }
const enum { A }

// 合法空字符串成员名保持不变；非法名字不特殊恢复（既有行为）
enum E { "" = 1 }
enum 123 {}

// 缺名 enum 自身仍只报缺名；外部导出名 "" 合法，不因此多报 Duplicate export ''。
export enum { A };
const foo = 1;
export { foo as "" };
