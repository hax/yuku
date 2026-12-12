// 字符串字面量写出的导出名进 tsc 的导出表：比较用解码后的名字，报 2484 时打印源码写法
// （带引号）。名字的第一个符号是声明时打印声明的写法。
export const a = 1;
export { a as "y" };
export const y = 2;

export default class Foo {}
const value = 1;
export { value as default };
