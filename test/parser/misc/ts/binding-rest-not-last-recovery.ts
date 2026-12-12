// A rest element that is not last in a destructuring pattern.
//
// The rest position itself is reported (TS2462), and what follows it is still
// parsed as a binding element, the way tsc keeps it: type errors at those
// positions need a node to land on (`TS2493` for the array, `TS2339` for the
// object). yuku's own surface is the diagnostic; the snapshot pins the shape.

let [a, ...c, b] = [1, 2];
let { p, ...rest, q } = { p: 1 };

// the elements after the rest are binding elements like any other
let [d = 0, ...e, f = 1] = [1, 2, 3];

// nested patterns after the rest
let [[g], ...h, { i }] = [[1], 2, { i: 3 }];

// parameters take the same path
declare function fn([j, ...k, l]: [number, number, number]): void;

// a rest that is last keeps the shape it always had
let [m, ...n] = [1, 2];

export { a, b, c, d, e, f, g, h, i, m, n, p, q, rest };
