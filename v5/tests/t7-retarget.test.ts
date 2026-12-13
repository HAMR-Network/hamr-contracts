// Bitcoin-rule difficulty retarget at the 2016-block boundary (slow: mines ~740 blocks)
import { describe, expect, it, afterAll } from "vitest";
import { Cl } from "@stacks/transactions";
import { deployer, A, CORE, HAM, U, P, H, ro, ok, call, drop, player, mine, saveCache, saveTouched } from "./lib";
afterAll(() => { saveCache(); saveTouched("t7"); });
describe("difficulty retarget", () => {
  it("at height % 2016 == 0 the target scales by actual/expected time, clamped to x4 / /4, epoch restarts", () => {
    ok(drop([[A, H(10000)]])); player(A, 0n, 5);
    const m0 = ro(CORE, "get-mining-info") as any;
    let last: any;
    const id = ro(HAM, "get-equipped", [P(A)]) as bigint;
    while (((ro(CORE, "get-mining-info") as any).height as bigint) < 4031n) {
      if (((ro(HAM, "get-hammer", [U(id)]) as any).dur as bigint) < 5n) ok(call(HAM, "repair", [U(id), U(H(1000)), Cl.bool(false)], A));
      last = mine(A);
    }
    const pre = ro(CORE, "get-mining-info") as any;
    const r = mine(A);                                                    // block 4032 -> retarget inside this tx
    expect(r.height).toBe(4032n);
    const post = ro(CORE, "get-mining-info") as any;
    expect(post["epoch-height"]).toBe(4032n);
    const expected = (4032n - m0["epoch-height"]) * 60n;
    const raw = BigInt(simnet.blockHeight) - 1n - m0["epoch-start"];      // stacks height of the retarget tx
    const actual = raw < expected / 4n ? expected / 4n : raw > expected * 4n ? expected * 4n : raw;
    const old = pre.target as bigint;
    const scaled = old > 1267650600228229401496703205376n ? (old / expected) * actual : (old * actual) / expected;
    const lim = 2n ** 124n;
    expect(post.target).toBe(scaled > lim ? lim : scaled === 0n ? 1n : scaled);
    expect(post.target < old).toBe(true);                                 // blocks came far faster than 60 per block -> harder
    expect(post.target * 4n + expected >= old).toBe(true);               // never more than 4x harder in one step (integer rounding aside)
  });
});
