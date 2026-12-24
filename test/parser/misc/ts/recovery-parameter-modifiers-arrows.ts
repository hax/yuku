// Arrow parameter heads are outside G1 recovery. Generic and async generic
// arrows share the formal parameter list parser but must stay at the parent
// behavior, just like ordinary parenthesized arrows.
const ordinary = (private x: T) => x;
const asyncOrdinary = async (private x: T) => x;
const generic = <T>(private x: T) => x;
const asyncGeneric = async <T>(private x: T) => x;
const nested = <T>(private x: T) => <U>(private y: U) => y;

// Failed/ambiguous generic-arrow attempts keep the parent fallback.
const assertion = <T>(private x: T);
const parenthesized = (private x: T);
