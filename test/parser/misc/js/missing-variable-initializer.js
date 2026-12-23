// JS 缺初值同规则：占位不建引用，声明、`=` 与真实逗号都保住
let a = ;
let b = , c = 1;
let plain;

function fn() {
  let block = }
const afterBlock = 1;

for (let fi = ;;) {}
for (let fj = , fk = 1;;) {}
for (let v of []) {}
for (const k in {}) {}

let eof =
