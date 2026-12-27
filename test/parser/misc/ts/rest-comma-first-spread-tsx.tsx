// TSX is TS grammar: the sole-first-rest arrow remains parent too.
const rest = (...xs: number[],) => <X/>;
p<import("pkg",{with:{k:(...xs,)=>xs}})>(0);
