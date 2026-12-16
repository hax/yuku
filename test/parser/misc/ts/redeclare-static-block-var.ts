// TS2481：static block 里的 var 与同一可见范围的块级声明同名。tsc 另有两条 TS2451，
// 现在两侧各报一条 2451，2481 锚在 var 名字上。
class A { static { let x; var x; } }

// var 在 static block 的嵌套块里同样发
class B { static { let y; { var y; } } }

// 块级声明在嵌套块、var 在 static block 层时不发
class C { static { { let z; } var z; } }

// 函数体是名字解析的边界：只有 TS2451，没有 TS2481
function g() { let w; var w; }

// 函数体内的嵌套块同样不在 static block 里
function h() { { let v; var v; } }
