const ordinary = (private x: T) => x;
const asyncOrdinary = async (private x: T) => x;
const generic = <T,>(private x: T) => <X />;
const asyncGeneric = async <T,>(private x: T) => <X />;
const nested = <T,>(private x: T) => <U,>(private y: U) => <X />;
const parenthesized = (private x: T);
