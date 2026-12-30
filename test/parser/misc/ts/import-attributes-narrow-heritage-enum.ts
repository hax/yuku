import local from "m" with { type: "json", bad: 1 };
interface I extends local() {}
enum E { #p = 1 }
const after = 1;
