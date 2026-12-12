// const enum 不与 namespace 合并：tsc 在两条声明上各报一条 TS2567。
const enum Top { A }
namespace Top { export var B = 1; }

function inFunction() {
  const enum Inner { A }
  namespace Inner { export var B = 1; }
}
