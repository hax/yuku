// TS2481：static block 里的 var 与同一可见范围的块级声明同名。tsc 另有两条 TS2451，
// yuku 只在 var 位报一条，首位由 label 复原。
class A { static { let x; var x; } }

// var 在 static block 的嵌套块里同样发
class B { static { let y; { var y; } } }

// 块级声明在嵌套块、var 在 static block 层时不发
class C { static { { let z; } var z; } }

// 函数体是名字解析的边界：只有 TS2451，没有 TS2481
function g() { let w; var w; }

// 函数体内的嵌套块同样不在 static block 里
function h() { { let v; var v; } }
