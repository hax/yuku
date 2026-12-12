// 修饰符一致、或全组只有实现位（那里 tsc 报重复实现）时不报。
class Quiet {
  public m(): void;
  m(): void {}
}

function overloads(): void;
function overloads(): void;
function overloads(): void {}

declare function ambient(): void;
declare function ambient(): void;
