// `declare` 在方法上的位置：AST 把 declare 记在方法上（不是独立节点），打印器把它
// 放在方法修饰符的最前面，和属性、class 的写法一致。tsc 不接受方法上的 declare
// （TS1031），所以这条只钉打印形态：declare 与非 declare 方法必须各自原样往返。
class DeclareMethod {
  declare m(): void; // tsc: TS1031
  static declare s(): void; // tsc: TS1031
  declare get g(): number; // tsc: TS1031
}

// 负例：没有 declare 的方法，打印输出一字不变。
class PlainMethod {
  m(): void {}
  static s(): void {}
  get g(): number {
    return 1;
  }
  private async *gen(): AsyncGenerator<number> {
    yield 1;
  }
}
