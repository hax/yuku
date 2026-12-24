function primary() { class C { *[x: string]() {} tail = 2; } let after = 3; }
function nextMember() { class C { *[x: string]() { if (x) { y(); } } tail = { a: 1 }; m() {} } let after = 3; }
function noBody() { class C { *[x: string](): any; tail = 2; } let after = 3; }
function decorated() { class C { @dec(1) @other *[x: string]() {} tail = 2; } let after = 3; }
function decoratedStatic() { class C { @dec static {} tail = 2; } let after = 3; }
function staticBoundary() { class C { static { } *[x: string]() {} tail = 2; } let after = 3; }
function decoratedState() { class C { @dec(()) *[x: string]() {} tail = 2; } let after = 3; }
function accessorTail() { class C { get [x: string]() { return 1; } set [x: string](v) {} tail = 2; } let after = 3; }
function badLast() { class C { *[x: string]() {} } let after = 3; }
function missingBracket() { class C { *[x: string() {} tail = 2; } let after = 3; }
function badValueType() { class C { *[x: string]: (; tail = 2; } let after = 3; }
function genericHead() { class C { *[x: string]<T>() {} tail = 2; } let after = 3; }
function brokenTypeParams() { class C { *[x: string]<T() {} tail = 2; } let after = 3; }
class IndexControl { [x: string]: any; }
class GeneratorControl { *m() {} *[x]() {} }
class AccessorControl { get [x]() { return 1; } set [x](v) {} }
