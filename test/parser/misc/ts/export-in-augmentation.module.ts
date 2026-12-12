// #34：模块增强（declare global）不收任何没有声明的 export（TS2666），ambient 语境里的
// export assignment 还只收标识符或点分名（TS2714）。
export {};

declare global {
  export {}                                  // tsc: TS2666
  export { missing }                         // tsc: TS2666
  export * from "m"                          // tsc: TS2666
  export const kept = 1                      // tsc: silent
  export = 1                                 // tsc: TS2666 and TS2714
  export = Target                            // tsc: TS2666
  export default 1                           // tsc: TS2666 and TS2714
  export default Target                      // tsc: TS2666
  export default class Declared {}           // tsc: silent
  export as namespace F                      // tsc: TS1316
}
