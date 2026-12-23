// 命名空间里的缺默认值：保留命名空间、导出节点与零宽占位。
namespace M {
  export default ;
}
namespace N {
  export default
}
export default ;
const after = 1;

// contextual 名字仍是普通表达式/原有 interface 声明，不因关键字被当缺值。
namespace T {
  export default type;
}
namespace I {
  export default interface J {}
}
namespace L {
  export default let;
}

// 泛型尖括号断言与 declaration-only abstract class 不能被误当缺值。
namespace Angle {
  export default <T>x;
}
namespace Abstract {
  export default abstract class {}
}
