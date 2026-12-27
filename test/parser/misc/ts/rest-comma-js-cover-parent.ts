// TS keeps the 650 parent path for every rest-comma arrow, including a
// type-argument call whose option expression would recover the comma in JS.
p<import("pkg",{with:{k:(...xs,)=>xs}})>(0);

const yes = (...xs,) => xs.length;
const maybe = (a, ...xs,) => xs;
const asyncArrow = async (...xs,) => xs;
