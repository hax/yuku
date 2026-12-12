// 函数体与 static block 里 namespace 另报 TS1235，但成员冲突照顶层 clodule 的口径：
// 冲突的两条声明各一条 TS2300。
function f() {
  class D { static z = 1; }
  namespace D { export var z = 2; }
}

function g() {
  enum E { A = 1 }
  namespace E { export var A = 2; }
}

const arrow = () => {
  class F { static w = 1; }
  namespace F { export var w = 2; }
};

class K {
  static {
    class L { static v = 1; }
    namespace L { export var v = 2; }
  }
}

// 只有类型声明的 namespace 不占值空间，内建 prototype 没有源码声明位：两种都只报一条
function h() {
  class M { static { } }
  namespace M { export var other = 2; }
  class P { static z = 1; }
  namespace P { export var prototype = 2; }
}
