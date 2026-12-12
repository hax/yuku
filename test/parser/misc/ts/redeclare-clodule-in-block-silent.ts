// 块与 switch 子句里 namespace 不参与合并：成员不查（只报 TS1235）。同形状在函数体里
// 会报两条 TS2300，见 redeclare-clodule-in-function.ts。
{
  class D { static z = 1; }
  namespace D { export var z = 2; }
}

try {
} catch (error) {
  class E { static y = 1; }
  namespace E { export var y = 2; }
}

switch (1) {
  case 1:
    class F { static w = 1; }
    namespace F { export var w = 2; }
}
