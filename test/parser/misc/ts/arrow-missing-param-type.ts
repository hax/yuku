// A confirmed arrow keeps a direct parameter whose type is missing after the colon.
const f = (x:) => x;
const g = (a, x:) => x + a;
const h = (x?:) => x;
const i = async (x:) => x;
const j = <T>(x:) => x;

// Existing and non-arrow behavior stays on the parent path.
const complete = (x: number) => x;
const noType = (x) => x;
const functionControl = function (x:) {};
const returnTypeControl = (x:): T => x;
const destructuringControl = ({ x }: ) => x;
const restControl = (...x:) => x;
const noArrow = (x:);
const partialType = (x: A<) => x;
const after = 1;
