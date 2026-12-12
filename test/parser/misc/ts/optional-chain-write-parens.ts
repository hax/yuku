// A parenthesized optional chain is still an optional chain in a write position.
// tsc reports TS2779 on the whole left-hand side, parentheses and `!` included,
// while the statements that follow still parse.

declare let a: any;
declare let v: any;
declare let o: { p: any };

(a?.b) = v;
((a?.b)) = v;
(a?.b)! = v;
(a?.b as any) = v;
(a?.b).c = v;

// valid: parentheses around an assertion or a plain target stay assignable
(a as any) = v;
(a!) = v;
(o.p) = v;
(a[0]) = v;

"".trim();
