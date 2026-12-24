// only redundant parentheses are stripped; recovery-required parentheses stay
let x = ();
let nested = (());
f(());
[()];
function r() {
  return ();
}
if (()) {}
const arrow = () => 1;
const comment = (/*c*/);
() = x;
()++;
