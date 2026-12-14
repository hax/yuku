// needs `zig build codegen-reference`, which `bun test:codegen` builds first

import { describe, expect, test } from "bun:test";
import { corpusPresent } from "../corpus";
import { conformanceInputs, describeMismatch, PLANS, runPlan } from "./conformance";

const SAMPLE_MAX = 3;
// 输入是整套语料加项目语料：reference 那一遍就要约 110 秒墙钟（CPU 只有 16 秒，其余在读
// 几万个文件），后面还有逐文件的 parse + print + 比对。120 秒只够跑完 reference。
const TIMEOUT_MS = 600_000;

describe.skipIf(!corpusPresent())("conformance with the Zig printer", () => {
  const files = conformanceInputs();

  for (const plan of PLANS) {
    test(
      plan.name,
      () => {
        const result = runPlan(plan, files);
        expect(result.compared).toBeGreaterThan(0);
        const sample = result.mismatches.slice(0, SAMPLE_MAX);
        expect(sample.map((mismatch) => describeMismatch(mismatch))).toEqual([]);
      },
      TIMEOUT_MS,
    );
  }
});
