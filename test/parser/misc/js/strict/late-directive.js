// a directive outside the prologue does not make the file strict, so `strict` injects one
foo();
"use strict";
with (obj) {
  x;
}
