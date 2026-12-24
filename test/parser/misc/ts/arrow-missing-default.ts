// A confirmed typed arrow parameter with a real equals and a missing default.
const f = (a, x: number = ) => x;
const g = (x: number = ) => x;
const h = async (a, x: number = ) => x;

// Existing defaults and actual expression failures stay on the parent path.
const ordinary = (a, x: number = 1) => x;
const partial = (a, x: number = a + ) => x;
const untyped = (a, x = ) => x;
const withReturnType = (a, x: number = ): T => x;
const noArrow = (a, x: number = );
