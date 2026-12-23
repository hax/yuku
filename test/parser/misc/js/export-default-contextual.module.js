// 缺值导出后紧接完整 contextual 声明：导出与下一声明都要保留。
export default let x = 1;
export default using y = z;

// 下列 default 值本来是可继续的表达式，不能因 contextual 名字被截断。
export default let;
export default let[x];
export default let[x] = y;
export default let
afterLet = 1;
export default using;
export default using[x];
export default using
afterUsing = 1;

// await using 先走 await 表达式路径，不按 contextual declaration 截断。
export default await using w = q;

// 已读完整非裸成员表达式时，缺分隔符或真正分号后的 lexer 失败都不回退成缺值。
export default let[x] y;
export default let[x]; "oops
