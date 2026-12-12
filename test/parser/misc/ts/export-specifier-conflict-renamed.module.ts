// 说明符可以换名导出：冲突看导出的名字，不看 local 的名字。
export const target = 1;
const source = 2;
export { source as target };

// default 声明参与同名判定，报冲突时打印声明自己的名字
export default class Named {}
const other = 3;
export { other as default };
