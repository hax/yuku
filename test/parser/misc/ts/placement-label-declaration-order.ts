// 标签后面的声明：TS1344 锚在 label 上，在源码里排在 body 前面，所以它比 body 自己
// 的诊断先发（tsc 的 parse 诊断顺序如此）。这里挑的都是两侧逐条一致的形状。
label: declare function f(): void; // tsc: TS1344, then TS1184
labelInterface: interface I {} // tsc: TS1344
labelType: type T = number; // tsc: TS1344
labelEnum: enum E {} // tsc: TS1344

// 嵌套标签只报内层：内层的 body 才是声明，外层的 body 是标签语句。
outer: inner: declare function g(): void; // tsc: TS1344, then TS1184

// 非声明 body 不报 TS1344。
silentBlock: {
  const y = 1;
}
let z = 1;
silentExpression: z = 2;
