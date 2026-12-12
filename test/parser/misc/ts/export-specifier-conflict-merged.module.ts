// 合并后的类型面不重叠时沉默：导出声明只在导出符号上占类型面。
export interface type_name {}
const type_name = 1;
export { type_name };

export const value_name = 1;
interface value_name {}
export { value_name };

export interface only_type {}
const another_value = 1;
export { another_value as only_type };

export const only_value = 1;
interface another_type {}
export { another_type as only_value };

export namespace empty {}
const namespace_value = 1;
export { namespace_value as empty };

// default 接口只占类型面
export default interface default_shape {}
const default_local = 1;
export { default_local as default };
