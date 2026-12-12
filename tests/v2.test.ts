// v2 anti-abuse rules: check-in needs recent mining, steal needs hammer Lv2+ with per-level daily quota,
// new-account cooldown (check-in / steal / vein), referral 5% only after the invitee's first block.
import { describe, expect, it } from "vitest";
import { Cl } from "@stacks/transactions";
import { v, findNonce, POW_LIMIT, ONE } from "./helpers";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!;
const A = accounts.get("wallet_1")!;
const B = accounts.get("wallet_2")!;
const C = accounts.get("wallet_3")!;
const D = accounts.get("wallet_4")!;

const CORE = "mine-core-v2", TOKEN = "mine-token-v2", HAMMER = "mine-hammer-v2", MARKET = "mine-market-v2";
const ro = (contract: string, fn: string, args: any[] = []) => v(simnet.callReadOnlyFn(contract, fn, args, deployer).result);
const call = (contract: string, fn: string, args: any[], sender: string) => simnet.callPublicFn(contract, fn, args, sender);
const info = () => ro(CORE, "get-mining-info");
const player = (w: string) => ro(CORE, "get-player-info", [Cl.principal(w)]);
const bal = (w: string) => ro(TOKEN, "get-balance", [Cl.principal(w)]) as bigint;
const stx = (w: string) => simnet.getAssetsMap().get("STX")!.get(w)!;
const COOLDOWN = 144n;

function easy() {
  expect(call(CORE, "configure-mining", [Cl.uint(210000), Cl.uint(2016), Cl.uint(10), Cl.uint(50n * ONE), Cl.uint(POW_LIMIT)], deployer).result).toBeOk(Cl.bool(true));
}
function mineBlock(who: string, ref?: string) {
  const t = ro(CORE, "effective-target", [Cl.principal(who)]) as bigint;
  const n = findNonce(info()["last-hash"], who, t);
  return call(CORE, "mine", [Cl.uint(n), ref ? Cl.some(Cl.principal(ref)) : Cl.none()], who);
}
const pastCooldown = () => simnet.mineEmptyBlocks(Number(COOLDOWN) + 1);
// gives `who` 50*k MINE (mines k blocks, waits out the cart lock, claims)
function earn(who: string, k = 1) {
  const ids: bigint[] = [];
  for (let i = 0; i < k; i++) ids.push(v(mineBlock(who).result).height);
  simnet.mineEmptyBlocks(7);
  for (const id of ids) expect(call(CORE, "claim-cart", [Cl.uint(id)], who).result).toBeOk(Cl.uint(50n * ONE));
}

describe("v2 wiring keeps the old economics", () => {
  it("only mine-core-v2 can mint MINE v2; cap is still 21M", () => {
    expect(call(TOKEN, "mint", [Cl.uint(1), Cl.principal(A)], A).result).toBeErr(Cl.uint(100));
    expect(call(TOKEN, "mint", [Cl.uint(1), Cl.principal(A)], deployer).result).toBeErr(Cl.uint(100));
    expect(ro(TOKEN, "get-max-supply")).toBe(21_000_000n * ONE);
    easy();
    earn(A);
    expect(bal(A)).toBe(50n * ONE);
    expect(ro(TOKEN, "get-total-mined")).toBe(50n * ONE);
    // old v1 token is untouched
    expect(ro("mine-token", "get-total-mined")).toBe(0n);
  });
  it("hammer v2 upgrades pay 100% to the dev wallet (STX and MINE v2)", () => {
    easy();
    call(HAMMER, "claim", [], A);
    const d0 = stx(deployer);
    expect(call(HAMMER, "upgrade-with-stx", [], A).result).toBeOk(Cl.uint(2));
    expect(stx(deployer) - d0).toBe(10_000_000n);
    earn(A, 7);
    expect(call(HAMMER, "upgrade-with-mine", [], A).result).toBeOk(Cl.uint(3));
    expect(bal(deployer)).toBe(300n * ONE);
    expect(ro(TOKEN, "get-total-burned")).toBe(0n);
  });
  it("market v2 trades MINE v2 with 0.2% MINE-side burn", () => {
    easy();
    earn(A, 4);
    expect(call(MARKET, "add-liquidity", [Cl.uint(100n * ONE), Cl.uint(50_000_000n), Cl.uint(1)], A).result).toBeOk(expect.anything());
    const r = v(call(MARKET, "swap-mine-for-stx", [Cl.uint(10n * ONE), Cl.uint(1)], A).result);
    expect(r.burned).toBe(2_000_000n);
    expect(ro(TOKEN, "get-total-burned")).toBe(2_000_000n);
  });
});

describe("rule 3: new-account cooldown", () => {
  it("activity starts at hammer claim or first block, whichever is earlier", () => {
    easy();
    expect(player(A)["activity-start"]).toBe(null);
    expect(player(A)["cooldown-left"]).toBe(COOLDOWN);
    mineBlock(A);
    const h1 = ro(CORE, "get-block", [Cl.uint(1)])["stx-height"] as bigint;
    simnet.mineEmptyBlocks(10);
    call(HAMMER, "claim", [], A);
    expect(player(A)["activity-start"]).toBe(h1);
    // hammer first, block later
    call(HAMMER, "claim", [], B);
    const p = player(B);
    simnet.mineEmptyBlocks(5);
    mineBlock(B);
    expect(player(B)["activity-start"]).toBe(p["activity-start"]);
    expect(player(B)["cooldown-left"]).toBe(COOLDOWN - 6n);
  });
  it("check-in, steal and vein are refused inside the cooldown and allowed after it", () => {
    easy();
    call(CORE, "configure-game", [6, ONE, 5n * ONE, 100, 2, 10, ONE, 144].map((x) => Cl.uint(x)), deployer);
    // thief C: Lv2, has MINE for the fee
    call(HAMMER, "claim", [], C);
    call(HAMMER, "upgrade-with-stx", [], C);
    earn(C, 2); // heights 1,2 -> vein opens at 2
    call(CORE, "fund-pool", [Cl.uint(20n * ONE)], C);
    mineBlock(A); // cart 3, locked
    expect(call(CORE, "checkin", [], C).result).toBeErr(Cl.uint(328));
    expect(call(CORE, "steal", [Cl.uint(3)], C).result).toBeErr(Cl.uint(328));
    const seed = info()["vein-seed"];
    const nC = findNonce(seed, C, ro(CORE, "effective-target", [Cl.principal(C)]));
    expect(call(CORE, "grab-vein", [Cl.uint(nC)], C).result).toBeErr(Cl.uint(328));
    // a brand-new address with no activity at all is also in cooldown
    const nD = findNonce(seed, D, ro(CORE, "effective-target", [Cl.principal(D)]));
    expect(call(CORE, "grab-vein", [Cl.uint(nD)], D).result).toBeErr(Cl.uint(328));
    pastCooldown();
    expect(player(C)["cooldown-left"]).toBe(0n);
    expect(call(CORE, "grab-vein", [Cl.uint(nC)], C).result).toBeOk(Cl.uint(2n * ONE));
    mineBlock(C); mineBlock(A);
    expect(call(CORE, "steal", [Cl.uint(5)], C).result).toBeOk(expect.anything());
    expect(call(CORE, "checkin", [], C).result).toBeOk(expect.anything());
  });
  it("cooldown length is owner-configurable (testnet uses a short one)", () => {
    expect(call(CORE, "configure-guard", [Cl.uint(12), Cl.uint(144), Cl.uint(5)], A).result).toBeErr(Cl.uint(300));
    expect(call(CORE, "configure-guard", [Cl.uint(12), Cl.uint(0), Cl.uint(5)], deployer).result).toBeErr(Cl.uint(304));
    expect(call(CORE, "configure-guard", [Cl.uint(12), Cl.uint(144), Cl.uint(11)], deployer).result).toBeErr(Cl.uint(304));
    expect(call(CORE, "configure-guard", [Cl.uint(12), Cl.uint(144), Cl.uint(5)], deployer).result).toBeOk(Cl.bool(true));
    easy();
    call(HAMMER, "claim", [], A);
    mineBlock(A);
    expect(call(CORE, "checkin", [], A).result).toBeErr(Cl.uint(328));
    simnet.mineEmptyBlocks(12);
    expect(player(A)["cooldown-left"]).toBe(0n);
    expect(ro(CORE, "get-game-params")["new-cooldown"]).toBe(12n);
  });
});

describe("rule 1: check-in needs mining contribution", () => {
  function pool(n = 50n) {
    // D funds the pool with its own MINE (no minting)
    earn(D);
    call(CORE, "fund-pool", [Cl.uint(n * ONE)], D);
  }
  it("hammer required; never-mined account is refused even after cooldown", () => {
    easy();
    pool();
    expect(call(CORE, "checkin", [], B).result).toBeErr(Cl.uint(323));
    call(HAMMER, "claim", [], B);
    pastCooldown();
    expect(call(CORE, "checkin", [], B).result).toBeErr(Cl.uint(325));
    expect(player(B)["checkin-quote"]).toBe(0n);
  });
  it("reward scales with blocks in the recent window, capped at min(1 MINE, 0.1% pool)", () => {
    easy();
    pool(50n); // pool 50 MINE -> cap 0.05 MINE = 5,000,000
    call(HAMMER, "claim", [], A);
    mineBlock(A);
    pastCooldown();
    expect(player(A)["recent-blocks"]).toBe(1n);
    expect(call(CORE, "checkin", [], A).result).toBeOk(Cl.uint(1_000_000n)); // 1/5 of 0.05
    expect(call(CORE, "checkin", [], A).result).toBeErr(Cl.uint(322)); // once per day
    for (let i = 0; i < 6; i++) mineBlock(A); // 7 recent, full = 5
    simnet.mineEmptyBlocks(144); // next day
    const p = info().pool as bigint;
    const cap = p / 1000n < ONE ? p / 1000n : ONE;
    expect(call(CORE, "checkin", [], A).result).toBeOk(Cl.uint(cap));
    expect(player(A).stats.checkins).toBe(2n);
  });
  it("1 MINE ceiling holds with a big pool; 3 recent blocks give 3/5", () => {
    easy();
    earn(D, 30);
    call(CORE, "fund-pool", [Cl.uint(1500n * ONE)], D); // 0.1% = 1.5 MINE > 1 MINE
    call(HAMMER, "claim", [], A);
    for (let i = 0; i < 3; i++) mineBlock(A);
    pastCooldown();
    expect(call(CORE, "checkin", [], A).result).toBeOk(Cl.uint((ONE * 3n) / 5n));
  });
  it("old blocks outside the window give nothing", () => {
    easy();
    pool();
    expect(call(CORE, "configure-guard", [Cl.uint(144), Cl.uint(3), Cl.uint(5)], deployer).result).toBeOk(Cl.bool(true));
    call(HAMMER, "claim", [], A);
    mineBlock(A); // height 3 (D mined 1, A..)
    for (let i = 0; i < 3; i++) mineBlock(B); // window is last 3 MINE blocks
    pastCooldown();
    expect(player(A)["recent-blocks"]).toBe(0n);
    expect(call(CORE, "checkin", [], A).result).toBeErr(Cl.uint(326));
    mineBlock(A);
    expect(call(CORE, "checkin", [], A).result).toBeOk(Cl.uint(1_000_000n));
  });
  it("empty pool still refuses", () => {
    easy();
    call(HAMMER, "claim", [], A);
    mineBlock(A);
    pastCooldown();
    expect(call(CORE, "checkin", [], A).result).toBeErr(Cl.uint(321));
  });
});

describe("rule 2: stealing needs hammer Lv2+, quota by level", () => {
  function thief(level: number) {
    call(HAMMER, "claim", [], C);
    for (let l = 2; l <= level; l++) call(HAMMER, "upgrade-with-stx", [], C);
    earn(C, 2); // 100 MINE for fees
    pastCooldown();
  }
  it("no hammer / wooden hammer (Lv1) refused", () => {
    easy();
    earn(C);
    pastCooldown();
    mineBlock(A);
    const id = info().height;
    expect(call(CORE, "steal", [Cl.uint(id)], C).result).toBeErr(Cl.uint(327));
    call(HAMMER, "claim", [], C);
    pastCooldown();
    mineBlock(A);
    expect(call(CORE, "steal", [Cl.uint(info().height)], C).result).toBeErr(Cl.uint(327));
    expect(player(C)["steal-quota"]).toBe(0n);
  });
  it("Lv2 = 1 per day, Lv3 = 2, resets next day; fee still 50% burn / 50% pool", () => {
    easy();
    thief(2);
    expect(player(C)["steal-quota"]).toBe(1n);
    mineBlock(A);
    const pool0 = info().pool as bigint;
    expect(call(CORE, "steal", [Cl.uint(info().height)], C).result).toBeOk(expect.anything());
    expect(ro(TOKEN, "get-burned-by", [Cl.principal(C)])).toBe(ONE / 2n);
    expect(info().pool as bigint).toBe(pool0 + ONE / 2n);
    mineBlock(A);
    expect(call(CORE, "steal", [Cl.uint(info().height)], C).result).toBeErr(Cl.uint(317));
    call(HAMMER, "upgrade-with-stx", [], C); // Lv3 -> quota 2, 1 used today
    expect(player(C)["steal-quota"]).toBe(2n);
    expect(call(CORE, "steal", [Cl.uint(info().height)], C).result).toBeOk(expect.anything());
    mineBlock(A);
    expect(call(CORE, "steal", [Cl.uint(info().height)], C).result).toBeErr(Cl.uint(317));
    simnet.mineEmptyBlocks(144); // new day (cart lock 6 so mine fresh carts)
    for (let k = 0; k < 2; k++) {
      mineBlock(A);
      expect(call(CORE, "steal", [Cl.uint(info().height)], C).result).toBeOk(expect.anything());
    }
    mineBlock(A);
    expect(call(CORE, "steal", [Cl.uint(info().height)], C).result).toBeErr(Cl.uint(317));
  });
  it("Lv5 = 4 per day by default; quotas are owner-configurable", () => {
    easy();
    thief(5);
    expect(player(C)["steal-quota"]).toBe(4n);
    expect(ro(CORE, "get-game-params")["steal-quota"]).toEqual([0n, 1n, 2n, 3n, 4n]);
    expect(call(CORE, "set-steal-quota", [Cl.uint(5), Cl.uint(6)], A).result).toBeErr(Cl.uint(300));
    expect(call(CORE, "set-steal-quota", [Cl.uint(5), Cl.uint(6)], deployer).result).toBeOk(Cl.bool(true));
    expect(player(C)["steal-quota"]).toBe(6n);
    expect(call(CORE, "set-steal-quota", [Cl.uint(6), Cl.uint(1)], deployer).result).toBeErr(Cl.uint(304));
  });
});

describe("rule 4: referral 5% starts after the invitee's first block", () => {
  it("first block 100% to the miner, from the second block 95/5", () => {
    easy();
    const r1 = v(mineBlock(B, A).result);
    expect(r1["ref-cut"]).toBe(0n);
    expect(r1["miner-part"]).toBe(50n * ONE);
    expect(bal(A)).toBe(0n);
    expect(ro(CORE, "get-referrer", [Cl.principal(B)])).toBe(A);
    const r2 = v(mineBlock(B).result);
    expect(r2["ref-cut"]).toBe(250_000_000n);
    expect(r2["miner-part"]).toBe(4_750_000_000n);
    expect(bal(A)).toBe(250_000_000n);
    expect(player(A)["ref-earnings"]).toBe(250_000_000n);
    expect(ro(TOKEN, "get-total-mined")).toBe(100n * ONE); // split, never extra
  });
  it("binding before mining via bind-referrer behaves the same; binding after mining still refused", () => {
    easy();
    expect(call(CORE, "bind-referrer", [Cl.principal(A)], C).result).toBeOk(Cl.bool(true));
    expect(v(mineBlock(C).result)["ref-cut"]).toBe(0n);
    expect(v(mineBlock(C).result)["ref-cut"]).toBe(250_000_000n);
    mineBlock(D);
    expect(call(CORE, "bind-referrer", [Cl.principal(A)], D).result).toBeErr(Cl.uint(324));
  });
});
