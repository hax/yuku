// TS2484：说明符与导出声明同名，说明符位报冲突。
export const value = 1;
export { value };

export function fn() {}
export { fn };

export class Klass {}
export { Klass };

export interface Shape {}
export { Shape };

export type Alias = number;
export { Alias };

export enum E { A }
export { E };

export namespace N {}
export { N };

// type-only 说明符同样冲突
export const typed = 1;
export type { typed };
