// The diagnostic covers the whole write position. `as`, `!` and parentheses do
// not change whether the target is an optional chain, and they stay inside the
// span the way tsc reports it.

declare let a: any;
declare let xs: any;

for (a?.b as any of xs) {}
for (a?.b as any in xs) {}
for (a?.b! of xs) {}
for ((a?.b) of xs) {}
for ((a?.b as any) of xs) {}

// a parenthesized target that is no target at all reports the whole `(1)`
for ((1) of [2]) {}

// the same judgement selects the message for a compound assignment
(a?.b as any) += 1;

"".trim();
