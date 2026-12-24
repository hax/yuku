// `(a,)` keeps a real SequenceExpression with a zero-width missing right operand.
let one = (a,);
let many = (a, b,);
(one,);
function f() {
  return (one,);
}
call((one,));
const list = [(one,)];
if ((one,)) {}
const low = one + (one,);
function pattern([(one,)]) {}
const target = (one,);
(target) = one;
one += (target,);

// Normal sequences and legal trailing-comma lists are controls.
const real = (a, b);
if ((a, b)) {}
f(a,);
const arrow = (a,) => a;
const array = [a,];

// Spread and an unclosed cover do not take the missing-right-operand path.
(...rest,);
let unmatched = (one,
