// `.js` 里 tsc 照样解析 `import ... =`，只在整条语句上报 TS8002。
import x = require("m");         // tsc: TS8002
import type = require("m");      // tsc: TS8002（`type` 是别名）
import type y = require("m");    // tsc: TS8002（`type` 是修饰符）
import z = ns;                   // tsc: TS8002
const after = 1;
