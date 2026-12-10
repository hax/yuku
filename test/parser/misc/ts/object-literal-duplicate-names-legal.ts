// The shapes the duplicate name rule leaves alone. Each object literal with a
// duplicate also shows the rule ran, so silence beside it means the shape was
// skipped on purpose.

// a getter and a setter with the same name are one property, in either order
const pair = { get a() { return 1; }, set a(value: number) {} };
const reversePair = { set b(value: number) {}, get b() { return 1; } };

// a computed name has no name this pass can compare
declare const k: string;
const computed = { m() { return 1; }, m() { return 2; }, [k]: 1, [k]: 2 };
const computedMethods = { n() { return 1; }, n() { return 2; }, [k]() { return 1; }, [k]() { return 2; } };

// a spread contributes no name, so nothing repeats what it spreads or the
// properties beside it
const base = { x: 1 };
const spread = { s: 1, s: 2, ...base, x: 2 };

// destructuring patterns are not object literals, however they repeat a key
const source = { a: 1, b: 2 };
const { a: first, a: second } = source;
let third = 0;
let fourth = 0;
({ a: third, a: fourth } = source);
