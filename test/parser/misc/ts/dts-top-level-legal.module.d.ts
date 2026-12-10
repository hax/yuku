// The declarations a .d.ts file accepts at its top level, all of which are already
// ambient or export a declare.
export { }

interface I { }

type T = string;

declare const c: number;

declare var v: number;

export declare function f(): void;

declare class C { }

declare global { }
