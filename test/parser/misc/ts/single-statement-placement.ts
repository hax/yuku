// #30：单语句位置会报告 `class`，async function / generator 的位置错误 tsc 不报；
// 另有 let/const 报 TS1156，没有 body 的函数声明报 TS2391。
if (true) class ClassInIf {}                 // tsc: TS1156
while (true) class ClassInWhile {}           // tsc: TS1156
do class ClassInDo {} while (false)          // tsc: TS1156
for (;;) class ClassInFor {}                 // tsc: TS1156

if (true) async function asyncInIf() {}      // tsc: silent
if (true) function* generatorInIf() {}       // tsc: silent
if (true) function plainInIf() {}            // tsc: silent

if (true) let letInIf = 1                    // tsc: TS1156
if (true) const constInIf = 1                // tsc: TS1156
if (true) var varInIf = 1                    // tsc: silent

if (true) function signatureInIf();          // tsc: TS2391
for (;;) function signatureInFor();          // tsc: TS2391
while (true) function signatureInWhile();    // tsc: TS2391
do function signatureInDo(); while (false)   // tsc: TS2391
