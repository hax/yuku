// a .d.ts file is ambient throughout, so const needs no initializer and
// functions are body-less without a declare modifier
export const foo: string

export const bar: number, baz: boolean;

export function greet(name: string): void

// tsc: TS1046 -- the file is ambient, but a top-level declaration still needs a
// declare or export modifier; tsc reports the first one only, on its first token
abstract class Local {}

const local: string

declare const explicit: string
