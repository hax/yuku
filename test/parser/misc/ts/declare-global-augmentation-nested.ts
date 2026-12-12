// The `global` augmentation must be directly nested in an external module or an
// ambient module declaration; a function body is neither.
function f() {
  // tsc: TS1234 and TS2669
  declare module "m" {
    global { }
  }
}
