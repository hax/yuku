// 缺默认值后是外层等待的子句：块完整闭合时由 try/switch 认领。
try { export default ; } catch {}
try { export default } catch (e) {}
try { export default ; } finally {}
try { export default } finally {}
try { export default ; } catch {} finally {}

switch (x) {
  case 1:
    export default ;
  case 2:
    export default
  default:
}
switch (y) {
  case 1:
    export default case 2: break;
}

// 孤立 clause token 仍前进，不被吞成死循环。
try { export default catch {} }
try { export default finally {} }
if (x) export default catch {}
export default catch;
