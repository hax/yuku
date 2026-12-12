// `declare` makes a variable statement ambient in a JavaScript file too, so a
// const there needs no initializer: tsc reports only TS8009.
declare const x;
declare var y;
declare let z;
