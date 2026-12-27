// Only the sole first-spread, expression-body JS arrow recovers its final comma.
const direct = (...xs,) => xs.length;
const bodyError = (...xs,) => x[];

// Wider rest-comma forms stay on the 650 parent path.
const afterParam = (a, ...xs,) => xs;
const nonFinal = (...xs, y) => y;
const blockBody = (...xs,) => { return xs; };
const destructuring = (...{a},) => a;

// Async trial nesting stays parent; a later independent arrow still recovers.
const asyncArrow = async (a) => { const inner = (...xs,) => xs; return inner(a); };
const afterAsync = (...xs,) => xs.length;
