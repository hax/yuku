// 这些名字都不在 namespace 的导出表里，或者只是改名导出：tsc 只报 TS1194，没有 2484。
namespace N {
  const local = 1;
  export var a = 1;
  export { local };
  export { a as renamed };
  export { a as "quoted" };
}
