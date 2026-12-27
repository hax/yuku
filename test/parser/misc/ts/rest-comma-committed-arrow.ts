// The non-async .yes head is committed before its expression body.
const yes = (a: number, ...xs,) => xs.length;

// A .maybe head, an async head, and an arrow nested in a TS trial stay parent.
const maybe = (a, ...rest,) => rest.length;
const asyncArrow = async (...rest,) => rest.length;

const outer = (a) => {
  const nested = (...rest,) => rest;
};
