import keep from "m" with { type: "json", mode: 1 };
import after from "n";

import keep2 from "m2" with { type: "json", bad };
import after2 from "n2";

import keep3 from "m3" with { type: "json", mode: };
import after3 from "n3";

import keep4 from "m4" with { type: "json", type: "again", mode: 1 };
import after4 from "n4";

import keep5 from "m5" with { type: "json", mode: 1 /*tail*/ };
import after5 from "n5";

import keep6 from "m6" with { type: "json", mode /*c*/ : 1 };
import after6 from "n6";

import keep7 from "m7" with { type: "json", "\u0074ype": 1 };
import after7 from "n7";

import keep8 from "m8" with { type: "json", \u0069f: 1 };
import after8 from "n8";

import keep9 from "m9" with { type: "json", mode: 1, extra: "x" };
import after9 from "n9";

declare module "*.css" with { type: "css", mode: 1 } { const x: number; }
declare module "*.json" with { type: "json" };

declare module "*.less" with { type: "less", bad } { const y: number; }
declare module "*.json2" with { type: "json" };

import legacy from "legacy" assert { type: "json", mode: 1 };
import afterLegacy from "legacy2";

declare module "pkg" with { type: "css", mode: 1 } {}
declare module "pkg2" with { mode: 1 } {}

import("dyn", { with: { type: "json", mode: 1 } });

import open from "m10" with { type: "json", mode: 1
