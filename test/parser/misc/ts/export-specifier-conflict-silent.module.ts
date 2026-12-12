// 没有同名导出声明时沉默。
const local = 1;
export { local };

export const exported = 1;
const alias_local = 2;
export { alias_local as other };

export default 1;
