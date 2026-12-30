// The current A-prime arrow missing-type/default and private enum-key forms
// remain present when an ordinary function recovers an illegal public modifier.
function outer(public value: number) {
  const missingType = (a:) => a;
  const missingDefault = (b: number = ) => b;
  return value;
}
enum E { #p = 1 }
const after = 1;
