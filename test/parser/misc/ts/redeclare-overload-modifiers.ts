// 重载位的修饰符要与实现位一致：export / declare 一条，accessibility 与 optional 各一条。
class Access {
  private m(): void;
  public m(): void {}
}

class Optional {
  m?(): void;
  m(): void {}
}

function exported(): void;
export function exported(): void {}

declare function ambient(): void;
function ambient(): void {}
