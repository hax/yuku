// A cast is not an assignment target. tsc rejects `x as T = v` in the grammar, at
// the operator, before any optional chain is considered: it reports TS1005 "';'
// expected." even for a plain `x`, and `allowOptionalChainingAssignment` must not reach it.

declare let a: any;
declare let v: any;
type T = any;

a?.b as any = v;
a as any = v;
a?.b satisfies any = v;
<T>a = v;
a?.b as any += v;

// valid: parenthesizing the whole target makes it an ordinary parenthesized target
(a as any) = v;
(a satisfies any) = v;
(<T>a) = v;
(a!) = v;

"".trim();
