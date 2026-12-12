// #30：tsc 的 binder 不进入 with 的 body，那批 early error 在那里不报；
// TS1316 与 TS1344 来自 parser，仍然照报。
declare var obj: any;

with (obj) { namespace InWith {} }           // tsc: TS1235 不应出现
with (obj) { export {} }                     // tsc: 嵌套 export 的 TS1233 不应出现
with (obj) { module Legacy {} }              // tsc: TS1540 不应出现
with (obj) { export = 1 }                    // tsc: TS1231 不应出现
with (obj) { namespace Inner { export {} } } // tsc: TS1194 不应出现

with (obj) { export as namespace F }         // tsc: TS1316
with (obj) { label: class A {} }             // tsc: TS1344
