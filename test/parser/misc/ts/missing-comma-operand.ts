let one = (a,);
let many = (a, b,);
const generic = f<T>(a,);
const arrow = <T>() => 1;
const typed = (x: T): T => x;
const seq = (a, b);
function pattern([(one,)]) {}
if ((one,)) {}
