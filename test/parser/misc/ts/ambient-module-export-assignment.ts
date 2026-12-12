// #34：ambient module 里 export assignment 的表达式必须是名字（TS2714）；
// 合法的名字形态（标识符、点分名、可选链）保持沉默。
declare module "legal" {
  export = Target                            // tsc: silent -- 只有找不到名字的 TS2304
}

declare module "legal.qualified" {
  export = Target.Inner                      // tsc: silent
}

declare module "legal.optional" {
  export = Target?.Inner                     // tsc: silent
}

declare module "expression" {
  export = 1 + 1                             // tsc: TS2714
}

declare module "parenthesized" {
  export = (Target)                          // tsc: TS2714
}

declare module "default.expression" {
  export default 1                           // tsc: TS2714
}

declare module "default.name" {
  export default Target.Inner                // tsc: silent
}

declare module "global.export" {
  export as namespace F                      // tsc: TS1316
}

declare module "named.export" {
  export {}                                  // tsc: silent -- ambient module 可以 export
}
