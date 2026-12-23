// 缺值默认导出后紧接完整 contextual 声明（TS declaration 入口）。
export default type T = number;
export default namespace N {}
export default declare class C {}
export default module "m" {}
export default global { interface X {} }

// 这些 default 值本来是可继续的表达式，必须保持原父读取。
export default type;
export default type = x;
export default type<T>(x);
export default type
afterType = x;
export default let;
export default let[x];
export default let
afterLet = x;
