// ambient 文件顶层与 ambient 模块里的规则相同：`export =` 的表达式只能是标识符或
// 点分名，括号与任意表达式都报 TS2714。
declare const A: number;
export = (A);                    // tsc: TS2714
