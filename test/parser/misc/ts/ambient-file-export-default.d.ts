// `export default <表达式>` 是 export assignment 的另一半，同样只收名字。
declare const A: number;
export default (A);              // tsc: TS2714
