// 转义写出的标识符：tsc 打印源码里的写法，而不是解码后的名字。
class Escaped { static \u0078 = 1; }
namespace Escaped { export var x = 2; }

enum Members { \u0041 = 1 }
namespace Members { export var A = 2; }

class Typed { static y: number; }
namespace Typed { export let \u0079: number; }

// static block 的 2481 也打印块级声明自己的写法；tsc 同时给 2451 两侧各一条，
// yuku 只报次声明那一侧（跨位口径见 issue 20），这里只钉 2481 的文案。
class Body {
  static {
    let \u0061 = 1;
    var a = 2;
  }
}
