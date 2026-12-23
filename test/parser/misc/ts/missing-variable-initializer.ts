// 缺初值：`=` 后直接遇到声明列表/语句的明确结束符时，用零宽空名
// IdentifierReference 占值位，保留声明与 `=`；`let x;` 仍是 init=null。
let a = ;
let b = , c = 1;
const d = ;
let after = 2;

// 合法对照：没有 `=` 的声明不产生占位
let plain;
const e = 1;

// 注释：留在 init 的前导位置，print 不丢
let f = /*c*/ ;
let g = /*d*/ , h = 1;

// EOF / 块结束：同一明确声明终止，不吞外层
function fn() {
  let block = }
const afterBlock = 1;

// for 头的 `;` / `,` 与同一规则一致；`for-in/of` 合法形态不变
for (let fi = ;;) {}
for (let fj = , fk = 1;;) {}
for (let v of []) {}
for (const k in {}) {}

let eof =
