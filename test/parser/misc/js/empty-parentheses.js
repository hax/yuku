// `()` keeps its real ParenthesizedExpression around a zero-width placeholder
let x = ();
let nested = (());
f(());
[()];
({ value: () });
function r() {
  return ();
}
if (()) {}
();
() = x;
()++;
+();
const arrow = () => 1;
const call = f(a,);
const seq = (a, b);
