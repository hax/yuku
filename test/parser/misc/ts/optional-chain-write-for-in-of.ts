// A `for...in` / `for...of` binding position takes the left-hand side of the loop,
// not of an assignment, so tsc has a dedicated message for an optional chain: TS2780
// for `in` and TS2781 for `of`, reported on the whole left-hand side.

declare let a: any;
declare let xs: any;
declare let o: { p: any };

for (a?.b of xs) {}
for (a?.b in xs) {}
for ((a?.b) of xs) {}
for (a?.b as any of xs) {}

// valid: the plain write targets these loops accept
for (o.p of xs) {}
for (a[0] in xs) {}
for (a! of xs) {}

"".trim();
