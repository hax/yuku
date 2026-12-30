import keep from "m" with { type: "json", bad: 1 };
import after from "n";

import bare from "m2" with { bad: 1 };
import after2 from "n2";

import missingColon from "m3" with { type: "json", bad };
import after3 from "n3";

import missingValue from "m4" with { type: "json", mode: };
import after4 from "n4";

declare module "*.css" with { type: "css", bad: 1 } { const x: number; }
declare module "*.json" with { type: "json" };

namespace N { export * from "nsm" with { type: "json", bad: 1 } }
const afterNamespace = 1;

import newlineNumeric from "m5" with { type: "json", bad:
1 };
const afterNewline = 1;

import dup from "m6" with { type: "json", type: "again", bad: 1 };
const afterDup = 1;

import same from "m7" with { type: "json", bad: 1 }; import afterSame from "n7";

export { p as q } from "rx" with { type: "json", bad: 1 };
export * from "ry" with { type: "json", bad: 1 };
export * as ns from "rz" with { type: "json", bad: 1 };
const afterExports = 1;

import("dyn", { with: { type: "json", mode: 1 } });

import eofGood from "me" with { type: "json", bad: 1 }
