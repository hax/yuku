// A：这些已裁绑定位置把 # 保留为普通绑定名的一部分
const #x = 1;
const x = 2;
var #v = 1;
export const #e = 1;

function f(#p: number, p: number) {
  return p;
}
function #f() {}

const {key: #a} = obj;
const [#b] = arr;
const [#c = 1] = arr;
function g({key: #d}) {}
function h(...#r: number[]) {}

import { imported as #i } from "m";
import * as #ns from "m";
