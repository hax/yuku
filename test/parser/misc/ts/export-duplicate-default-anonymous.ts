// 2323 锚在出声明的名字上；匿名 `export default` 没有名字，tsc 锚 `export` 关键字。
export default function () {}
const Bar = 1;
export { Bar as default };
