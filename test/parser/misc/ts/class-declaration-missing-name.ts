// TS 缺名类：implements 子句与泛型头照读，保类声明、子句与成员。名字位的
// 判别沿用 canStartClassName：implements 后随标识符是子句起点，后随非标识符
// 是类名。
class implements I { h() {} }
class <T> { g() {} }

// 合法名字路径不变：这里的 implements 是类名
class implements { i() {} }
