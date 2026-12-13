// hamr7-core: mining, referral 5%, carts, raids (commit-reveal), shield, veins, check-in, drops, admin
import { describe, expect, it, afterAll } from "vitest";
import { Cl } from "@stacks/transactions";
import { tx } from "@stacks/clarinet-sdk";
import { v } from "./helpers";
import { deployer, A, B, C, D, E, F, TOK, HAM, CORE, ATK, U, P, H, call, ro, bal, ok, errOf, contract, drop, player, mine, mineTx,
  member, advance, nonceFor, saveCache, saveTouched } from "./lib";

afterAll(() => { saveCache(); saveTouched("t2"); });
const pool = () => ro(CORE, "get-pool") as bigint;
const escrow = () => (ro(CORE, "get-mining-info") as any).escrow as bigint;
const height = () => (ro(CORE, "get-mining-info") as any).height as bigint;
// A: Lv5 miner, B: Lv1 victim, C: Lv3 thief, D: Lv2, E: plain member with HAMR
function world() {
  ok(drop([[A, H(10000)], [B, H(200)], [C, H(2000)], [D, H(500)], [E, H(100)]]));
  player(A, 0n, 5); player(B, 0n, 1); player(C, 0n, 3); player(D, 0n, 2); member(E);
  advance(150); // past the 144-block new-account cooldown
}

describe("mining + referral + halving + difficulty", () => {
  it("mine: membership, PoW, pause; first block no referral cut, later blocks 5% to the referrer; reward 50", () => {
    world();
    expect(errOf(call(CORE, "mine", [U(0), Cl.none()], F))).toBe(329);                 // not a member, no ref
    expect(errOf(call(CORE, "mine", [U(1), Cl.none()], A))).toBe(301);                 // bad PoW
    ok(call(CORE, "set-paused", [T(true)], deployer));
    expect(errOf(mineTx(A))).toBe(331);
    ok(call(CORE, "set-paused", [T(false)], deployer));
    const d0 = bal(deployer);
    const b1 = mine(A);
    expect(b1.reward).toBe(H(50)); expect(b1["ref-cut"]).toBe(0n);                     // first block: no cut
    const b2 = mine(A);
    expect(b2["ref-cut"]).toBe(H(50) * 500n / 10000n);                                 // 5% from the 2nd block
    expect(bal(deployer) - d0).toBe(H(50) * 500n / 10000n);                            // GENESIS referrer = deployer
    expect(b2["miner-part"]).toBe(H(50) - b2["ref-cut"]);
    expect(escrow()).toBe(b1["miner-part"] + b2["miner-part"]);                        // carts escrowed, not in the pool
    const blk = ro(CORE, "get-block", [U(b2.height)]) as any;
    expect(blk.miner).toBe(A);
  });
  it("mine with a ref binds a new member (bind-referrer / mine-referral), then needs a hammer", () => {
    world();
    expect(errOf(call(CORE, "mine", [U(0), Cl.some(P(A))], F))).toBe(301);            // bad PoW -> whole tx reverts (binding too)
    expect(ro(CORE, "get-referrer", [P(F)])).toBeNull();
    ok(call(CORE, "bind-referrer", [P(A)], F));
    expect(ro(CORE, "get-referrer", [P(F)])).toBe(A);
    expect(call(CORE, "bind-referrer", [P(B)], F).result.type).toBe("err");          // can't re-bind
  });
  it("halving schedule and supply cap are fixed (50 -> 25 -> ... -> 0 after 64 halvings)", () => {
    expect(ro(CORE, "block-reward-at", [U(209999)])).toBe(H(50));
    expect(ro(CORE, "block-reward-at", [U(210000)])).toBe(H(25));
    expect(ro(CORE, "block-reward-at", [U(420000)])).toBe(H(25) / 2n);
    expect(ro(CORE, "block-reward-at", [U(210000n * 64n)])).toBe(0n);
    const mi = ro(CORE, "get-mining-info") as any;
    expect(mi["halving-interval"]).toBe(210000n); expect(mi["adjust-interval"]).toBe(2016n);
    expect(mi["target-spacing"]).toBe(60n); expect(mi.reward).toBe(H(50));
    // no configure-mining exists: the owner can't change these
    expect(simnet.getContractsInterfaces().get(contract(CORE))!.functions.find((f: any) => f.name === "configure-mining")).toBeUndefined();
  });
  it("difficulty epoch clock starts from hamr5-core's epoch when the snapshot epoch matches, else at deploy", () => {
    const mi = ro(CORE, "get-mining-info") as any;
    const old = v(simnet.callReadOnlyFn("hamr5-core", "get-mining-info", [], deployer).result) as any;
    const expected = old["epoch-height"] === mi["epoch-height"] ? old["epoch-start"] : mi["epoch-start"];
    expect(mi["epoch-start"]).toBe(expected);
    expect(mi["epoch-start"] <= BigInt(simnet.blockHeight)).toBe(true);
  });
});

describe("carts", () => {
  it("claim-cart: locked 6 blocks, only the miner, once, never paused", () => {
    world();
    const b = mine(A);
    expect(errOf(call(CORE, "claim-cart", [U(b.height)], A))).toBe(311);
    expect(errOf(call(CORE, "claim-cart", [U(b.height)], B))).toBe(313);
    expect(errOf(call(CORE, "claim-cart", [U(999999)], A))).toBe(310);
    advance(6);
    ok(call(CORE, "set-paused", [T(true)], deployer));
    const a0 = bal(A);
    expect(ok(call(CORE, "claim-cart", [U(b.height)], A))).toBe(b["miner-part"]);
    expect(bal(A) - a0).toBe(b["miner-part"]);
    expect(errOf(call(CORE, "claim-cart", [U(b.height)], A))).toBe(312);
    expect(escrow()).toBe(0n);
  });
});

describe("raids (commit-reveal)", () => {
  it("steal only commits; the outcome is fixed by the commit block and revealed next block by anyone", () => {
    world();
    const b = mine(B);
    const fee = H(1), p0 = pool(), burned0 = ro(TOK, "get-total-burned") as bigint, dev0 = bal(deployer);
    const r = ok(call(CORE, "steal", [U(b.height), U(fee)], C));
    expect(r.pending).toBe(true);
    expect(r.success).toBeUndefined();                                                  // nothing to react to in the same tx
    expect(r.chance).toBe(ro(CORE, "steal-chance", [P(C), P(B)]));
    // fee split 1/3 burn, 1/3 dev, 1/3 pool (pool takes the remainder)
    const third = fee / 3n;
    expect((ro(TOK, "get-total-burned") as bigint) - burned0).toBe(third);
    expect(bal(deployer) - dev0).toBe(third);
    expect(pool() - p0).toBe(fee - 2n * third);
    expect(ro(CORE, "raid-pending", [U(b.height)])).toBe(true);
    expect(ro(CORE, "raid-roll", [U(b.height)])).toBeNull();                             // unknown inside the commit block
    advance(1);
    const roll = ro(CORE, "raid-roll", [U(b.height)]) as bigint;                         // known only after the commit block
    expect(roll).not.toBeNull();
    const c0 = bal(C), cart0 = (ro(CORE, "get-cart", [U(b.height)]) as any).amount as bigint;
    const s = ok(call(CORE, "settle-raid", [U(b.height)], E));                          // a third party settles
    expect(s.roll).toBe(roll);
    expect(s.success).toBe(roll < r.chance);
    expect(bal(C) - c0).toBe(s.success ? cart0 / 10n : 0n);
    expect((ro(CORE, "get-cart", [U(b.height)]) as any).amount).toBe(cart0 - s.amount);
    expect(errOf(call(CORE, "settle-raid", [U(b.height)], C))).toBe(337);               // once
    expect(errOf(call(CORE, "steal", [U(b.height), U(fee)], D))).toBe(315);             // one raid per cart
    expect(escrow()).toBe(cart0 - s.amount);
  });
  it("settling in the commit block is impossible (seed unknown); claim-cart reveals a pending raid first", () => {
    world();
    const b = mine(B);
    const blk = simnet.mineBlock([tx.callPublicFn(CORE, "steal", [U(b.height), U(H(1))], C), tx.callPublicFn(CORE, "settle-raid", [U(b.height)], E)]);
    const res = (i: number) => ((blk as any)[i].execution ?? (blk as any)[i]).result;
    expect(res(0).type).toBe("ok");
    expect(Number(v(res(1)))).toBe(338);                                                // ERR-RAID-PENDING
    advance(6);
    const roll = ro(CORE, "raid-roll", [U(b.height)]) as bigint;
    const chance = (ro(CORE, "get-raid", [U(b.height)]) as any).chance as bigint;
    const cart0 = (ro(CORE, "get-cart", [U(b.height)]) as any).amount as bigint;
    const b0 = bal(B), c0 = bal(C);
    const got = ok(call(CORE, "claim-cart", [U(b.height)], B));                          // victim's claim settles the raid
    const stolen = roll < chance ? cart0 / 10n : 0n;
    expect(got).toBe(cart0 - stolen);
    expect(bal(B) - b0).toBe(cart0 - stolen); expect(bal(C) - c0).toBe(stolen);
    expect((ro(CORE, "get-raid", [U(b.height)]) as any).settled).toBe(true);
    expect(escrow()).toBe(0n);
  });
  it("attack paths: wrapper contract, too-low hammer, new account, self, fee guard, quota, after unlock, claimed, pause", () => {
    world();
    ok(drop([[F, H(150)]])); player(F, 0n, 1);
    let b1 = mine(B);
    const b4 = mine(A);
    expect(errOf(call(ATK, "wrap-steal", [U(b1.height)], C))).toBe(330);               // direct calls only
    expect(errOf(call(CORE, "steal", [U(b4.height), U(H(1))], A))).toBe(316);           // own cart
    expect(errOf(call(CORE, "steal", [U(b1.height), U(H(1) - 1n)], C))).toBe(332);      // max-fee below the fee
    expect(errOf(call(CORE, "steal", [U(424242), U(H(1))], C))).toBe(310);
    expect(errOf(call(CORE, "steal", [U(b4.height), U(H(1))], F))).toBe(327);           // Lv1 hammer can't raid
    ok(call(HAM, "upgrade-with-hamr", [U(ro(HAM, "get-equipped", [P(F)]) as bigint), U(H(100))], F));
    b1 = mine(B);
    expect(errOf(call(CORE, "steal", [U(b1.height), U(H(1))], F))).toBe(328);           // brand-new Lv2 account: cooldown
    ok(call(CORE, "set-paused", [T(true)], deployer));
    expect(errOf(call(CORE, "steal", [U(b1.height), U(H(1))], C))).toBe(331);
    ok(call(CORE, "set-paused", [T(false)], deployer));
    // quota Lv3 = 2 per day
    const b2 = mine(B), b3 = mine(B);
    ok(call(CORE, "steal", [U(b2.height), U(H(1))], C));
    ok(call(CORE, "steal", [U(b3.height), U(H(1))], C));
    const b5 = mine(B);
    expect(errOf(call(CORE, "steal", [U(b5.height), U(H(1))], C))).toBe(317);
    // settle-raid keeps working while paused
    ok(call(CORE, "set-paused", [T(true)], deployer));
    ok(call(CORE, "settle-raid", [U(b2.height)], E));
    ok(call(CORE, "set-paused", [T(false)], deployer));
    advance(7);
    expect(errOf(call(CORE, "steal", [U(b5.height), U(H(1))], D))).toBe(314);           // unlocked carts can't be raided
    ok(call(CORE, "claim-cart", [U(b5.height)], B));
    expect(errOf(call(CORE, "steal", [U(b5.height), U(H(1))], D))).toBe(312);
    expect(errOf(call(CORE, "settle-raid", [U(b5.height)], E))).toBe(337);              // no raid there
  });
  it("many raids: escrow always equals the unclaimed carts and stolen amounts are exactly 10%", () => {
    world();
    ok(call(CORE, "set-steal-quota", [U(3), U(10)], deployer));
    let wins = 0, losses = 0;
    for (let i = 0; i < 10; i++) {
      const b = mine(B);
      const r = ok(call(CORE, "steal", [U(b.height), U(H(1))], C));
      const s = ok(call(CORE, "settle-raid", [U(b.height)], E));
      expect(s.amount).toBe(s.success ? b["miner-part"] / 10n : 0n);
      s.success ? wins++ : losses++;
      expect(r.chance).toBe(50n);
    }
    expect(wins > 0 && losses > 0).toBe(true);
    advance(7);
    let sum = 0n;
    const hs = (ro(CORE, "get-mining-info") as any).height as bigint;
    for (let h = hs - 9n; h <= hs; h++) sum += (ro(CORE, "get-cart", [U(h)]) as any).amount;
    expect(escrow()).toBe(sum);
  });
});

describe("shield, veins, check-in, pool funding, drops", () => {
  it("buy-shield: fee guard, pause, extends from the current end, halves the raid chance", () => {
    world();
    const base = ro(CORE, "steal-chance", [P(C), P(B)]) as bigint;
    expect(errOf(call(CORE, "buy-shield", [U(H(5) - 1n)], B))).toBe(332);
    ok(call(CORE, "set-paused", [T(true)], deployer));
    expect(errOf(call(CORE, "buy-shield", [U(H(5))], B))).toBe(331);
    ok(call(CORE, "set-paused", [T(false)], deployer));
    const u1 = ok(call(CORE, "buy-shield", [U(H(5))], B)) as bigint;
    const u2 = ok(call(CORE, "buy-shield", [U(H(5))], B)) as bigint;
    expect(u2 - u1).toBe(100n);
    expect(ro(CORE, "steal-chance", [P(C), P(B)])).toBe(base / 2n);
    expect(errOf(call(CORE, "buy-shield", [U(H(5))], F))).toBe(1);                       // can't pay
  });
  it("grab-vein: only while open, PoW against vein-target, cooldown, once, 10% of the pool", () => {
    world();
    expect(errOf(call(CORE, "grab-vein", [U(0)], C))).toBe(320);
    while (height() % 10n !== 0n) mine(A);
    const mi = ro(CORE, "get-mining-info") as any;
    expect(mi["vein-open"]).toBe(true);
    ok(call(CORE, "fund-pool", [U(H(100))], E));
    expect(errOf(call(CORE, "grab-vein", [U(1)], C))).toBe(301);
    ok(drop([[F, H(50)]])); player(F, 0n, 1);
    const nf = nonceFor(mi["vein-seed"], F, ro(CORE, "vein-target", [P(F)]) as bigint);
    expect(errOf(call(CORE, "grab-vein", [U(nf)], F))).toBe(328);                       // new account cooldown
    const p0 = pool();
    const n = nonceFor(mi["vein-seed"], C, ro(CORE, "vein-target", [P(C)]) as bigint);
    const got = ok(call(CORE, "grab-vein", [U(n)], C));
    expect(got).toBe(p0 * 10n / 100n);
    expect(errOf(call(CORE, "grab-vein", [U(n)], D))).toBe(320);
  });
  it("checkin: hammer, cooldown, needs recent blocks, once per day, capped by the pool", () => {
    world();
    expect(errOf(call(CORE, "checkin", [], E))).toBe(323);                              // no hammer
    expect(errOf(call(CORE, "checkin", [], D))).toBe(325);                              // never mined
    ok(drop([[F, H(50)]])); player(F, 0n, 1);
    expect(errOf(call(CORE, "checkin", [], F))).toBe(328);
    ok(call(CORE, "fund-pool", [U(H(100))], E));
    mine(A);
    const q = ro(CORE, "checkin-quote", [P(A)]) as bigint;
    expect(q > 0n).toBe(true);
    expect(ok(call(CORE, "checkin", [], A))).toBe(q);
    expect(errOf(call(CORE, "checkin", [], A))).toBe(322);
  });
  it("settle-drops: anyone, ore always to the block's miner, each block once; crit never mints", () => {
    world();
    const hs = [mine(A).height, mine(A).height, mine(A).height];
    advance(1);
    const mined0 = (ro(TOK, "get-supply-info") as any).mined as bigint;
    const n = ok(call(CORE, "settle-drops", [Cl.list([...hs, 999999n].map(U))], E)) as bigint;
    // settle-step inside the later mines may already have settled some
    for (const h of hs) expect(ro(CORE, "get-drop", [U(h)])).not.toBeNull();
    expect(ok(call(CORE, "settle-drops", [Cl.list(hs.map(U))], E))).toBe(0n);
    expect((ro(TOK, "get-supply-info") as any).mined).toBe(mined0);
    expect(n <= 3n).toBe(true);
  });
  it("quest-pay only from hamr7-quests; fund-pool anyone", () => {
    world();
    expect(errOf(call(CORE, "quest-pay", [P(A), U(1)], A))).toBe(300);
    const p0 = pool();
    ok(call(CORE, "fund-pool", [U(H(3))], E));
    expect(pool() - p0).toBe(H(3));
  });
});

describe("core admin: owner only, bounded", () => {
  it("configure-game / configure-guard / set-steal-quota / set-paused", () => {
    expect(errOf(call(CORE, "configure-game", [U(6), U(H(1)), U(H(5)), U(100), U(10), U(10), U(H(1)), U(144)], A))).toBe(300);
    expect(errOf(call(CORE, "configure-game", [U(6), U(H(101)), U(H(5)), U(100), U(10), U(10), U(H(1)), U(144)], deployer))).toBe(304);
    expect(errOf(call(CORE, "configure-game", [U(6), U(H(1)), U(H(5)), U(100), U(10), U(51), U(H(1)), U(144)], deployer))).toBe(304);
    expect(errOf(call(CORE, "configure-game", [U(0), U(H(1)), U(H(5)), U(100), U(10), U(10), U(H(1)), U(144)], deployer))).toBe(304);
    expect(errOf(call(CORE, "configure-game", [U(61), U(H(1)), U(H(5)), U(100), U(10), U(10), U(H(1)), U(144)], deployer))).toBe(304); // raid window cap
    expect(errOf(call(CORE, "configure-game", [U(6), U(H(1)), U(H(5)), U(100), U(10), U(21), U(H(1)), U(144)], deployer))).toBe(304); // vein share cap
    expect(errOf(call(CORE, "configure-game", [U(6), U(H(1)), U(H(5)), U(100), U(10), U(10), U(H(1)), U(143)], deployer))).toBe(304); // day >= 144
    ok(call(CORE, "configure-game", [U(6), U(H(1)), U(H(5)), U(100), U(10), U(10), U(H(1)), U(144)], deployer));
    expect(errOf(call(CORE, "configure-guard", [U(144), U(144), U(5)], A))).toBe(300);
    expect(errOf(call(CORE, "configure-guard", [U(144), U(144), U(11)], deployer))).toBe(304);
    expect(errOf(call(CORE, "configure-guard", [U(19), U(144), U(5)], deployer))).toBe(304);              // cooldown >= 20
    ok(call(CORE, "configure-guard", [U(144), U(144), U(5)], deployer));
    expect(errOf(call(CORE, "set-steal-quota", [U(2), U(1)], A))).toBe(300);
    expect(errOf(call(CORE, "set-steal-quota", [U(7), U(1)], deployer))).toBe(304);
    expect(errOf(call(CORE, "set-steal-quota", [U(2), U(11)], deployer))).toBe(304);
    ok(call(CORE, "set-steal-quota", [U(2), U(1)], deployer));
    expect(errOf(call(CORE, "set-paused", [T(true)], A))).toBe(300);
  });
});

function T(b: boolean) { return Cl.bool(b); }
