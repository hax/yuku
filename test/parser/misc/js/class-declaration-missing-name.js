// 普通类声明缺名：保住 ClassDeclaration（空 id）、成员与后随语句，不创建类名。
// 缺名带 extends 同一规则保住类与基类子句；嵌套作用域里保住类体与所在作用域的
// 后随语句。表达式与默认导出的合法匿名类由既有 fixture 覆盖，应保持不变：
// for-head-in-operator.js、class-extends-simple-arrow-function.js、
// decorated-export-class-type-arguments.module.ts。
class { m() {} }
const after = 1;

class extends B { n() {} }

function f() {
  class { p() {} }
  return 1;
}

// 非法名字、括号名字与 JS 的泛型头不是缺名恢复的边界：照旧报缺名并丢类，
// 不造恢复树
class 123 {}
class (C) {}
class <T> {}
