// A non-null assertion does not make an optional chain a write target: tsc
// reports the same assignment and operand errors, on the span including the `!`,
// and the statements after both still parse.

declare let a: any;
declare let v: any;
a?.b! = v;
a?.b!++;
(a?.b)!++;

// The statement after the invalid writes still parses.
"".trim();
