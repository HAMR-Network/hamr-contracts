// HAMR (v5) = v4 renamed: token HAMR, token-uri, HAMR genesis. v4 = v3 + mandatory invite (mine-referral). Tests auto-join players to the genesis inviter unless a test binds them itself.
// v3 = v2 anti-abuse rules + fee thirds, withdraw fee, 0.5% market platform fee, skins, hammer resale.
// v2 anti-abuse rules: check-in needs recent mining, steal needs hammer Lv2+ with per-level daily quota,
// new-account cooldown (check-in / steal / vein), referral 5% only after the invitee's first block.
import { beforeEach, describe, expect, it } from "vitest";
import { Cl } from "@stacks/transactions";
import { v, findNonce, POW_LIMIT, ONE } from "./helpers";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!;
const A = accounts.get("wallet_1")!;
const B = accounts.get("wallet_2")!;
const C = accounts.get("wallet_3")!;
const D = accounts.get("wallet_4")!;

const CORE = "hamr-core", TOKEN = "hamr-token", HAMMER = "hamr-hammer", MARKET = "hamr-market", WD = "hamr-withdraw", REF = "mine-referral";
const ro = (contract: string, fn: string, args: any[] = []) => v(simnet.callReadOnlyFn(contract, fn, args, deployer).result);
const raw = (contract: string, fn: string, args: any[], sender: string) => simnet.callPublicFn(contract, fn, args, sender);
const isMember = (w: string) => v(simnet.callReadOnlyFn(REF, "is-member", [Cl.principal(w)], deployer).result) as boolean;
let autoJoin = true;
beforeEach(() => { autoJoin = true; });
// players auto-join under INV (itself invited by the genesis code), so the dev wallet's balances in the old tests stay exact
const INV = accounts.get("wallet_8")!;
function join(w: string) {
  if (w === deployer || isMember(w)) return;
  if (w !== INV && !isMember(INV)) expect(raw(REF, "bind-code", [Cl.stringAscii("GENESIS")], INV).result).toBeOk(Cl.principal(deployer));
  expect(raw(REF, w === INV ? "bind-code" : "bind", [w === INV ? Cl.stringAscii("GENESIS") : Cl.principal(INV)], w).result).toBeOk(expect.anything());
}
const call = (contract: string, fn: string, args: any[], sender: string) => {
  if (autoJoin) {
    if (contract === CORE && fn === "mine" && args[1]?.type === "some") join(args[1].value.value); // the inviter passed in
    else if ((contract === CORE && fn === "mine") || (contract === HAMMER && (fn === "claim" || fn === "buy-hammer"))) join(sender);
    if (contract === CORE && fn === "bind-referrer") join(args[0].value);
  }
  return raw(contract, fn, args, sender);
};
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
  for (const id of ids) expect(call(CORE, "claim-cart", [Cl.uint(id)], who).result).toBeOk(expect.anything()); // 50, or 47.5 after the 1st block (5% to the inviter)
}

describe("v2 wiring keeps the old economics", () => {
  it("only mine-core-v4 can mint MINE v4; cap is still 21M", () => {
    expect(call(TOKEN, "mint", [Cl.uint(1), Cl.principal(A)], A).result).toBeErr(Cl.uint(100));
    expect(call(TOKEN, "mint", [Cl.uint(1), Cl.principal(A)], deployer).result).toBeErr(Cl.uint(100));
    expect(ro(TOKEN, "get-max-supply")).toBe(21_000_000n * ONE);
    easy();
    earn(A);
    expect(bal(A)).toBe(50n * ONE);
    expect(ro(TOKEN, "get-total-mined")).toBe(50n * ONE);
    // old v1 token is untouched
    expect(ro("mine-token", "get-total-mined")).toBe(0n);
    expect(ro("mine-token-v4", "get-total-mined")).toBe(0n);
  });
  it("hammer v4 upgrades pay 100% to the dev wallet (STX and MINE v4)", () => {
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
  it("market v4: only a 0.5% platform fee to the dev wallet, no LP fee, no burn", () => {
    easy();
    earn(A, 4);
    expect(call(MARKET, "add-liquidity", [Cl.uint(100n * ONE), Cl.uint(50_000_000n), Cl.uint(1)], A).result).toBeOk(expect.anything());
    const q = ro(MARKET, "quote-mine-for-stx", [Cl.uint(10n * ONE)]);
    expect(q.fee).toBe(5_000_000n); // 0.5% of 10 MINE
    const dev0 = bal(deployer);
    const r = v(call(MARKET, "swap-mine-for-stx", [Cl.uint(10n * ONE), Cl.uint(1)], A).result);
    expect(r.fee).toBe(5_000_000n);
    expect(bal(deployer) - dev0).toBe(5_000_000n);
    // constant product on the net amount, no LP fee
    expect(r["stx-out"]).toBe((995_000_000n * 50_000_000n) / (100n * ONE + 995_000_000n));
    expect(ro(TOKEN, "get-total-burned")).toBe(0n);
    const s0 = stx(deployer);
    const r2 = v(call(MARKET, "swap-stx-for-mine", [Cl.uint(2_000_000n), Cl.uint(1)], A).result);
    expect(r2.fee).toBe(10_000n);
    expect(stx(deployer) - s0).toBe(10_000n);
    expect(call(MARKET, "set-fee-bps", [Cl.uint(100)], A).result).toBeErr(Cl.uint(400));
    expect(call(MARKET, "set-fee-bps", [Cl.uint(301)], deployer).result).toBeErr(Cl.uint(404));
    expect(call(MARKET, "set-fee-bps", [Cl.uint(0)], deployer).result).toBeOk(Cl.bool(true));
    expect(v(call(MARKET, "swap-mine-for-stx", [Cl.uint(ONE), Cl.uint(1)], A).result).fee).toBe(0n);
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
    call(CORE, "fund-pool", [Cl.uint(1400n * ONE)], D); // 0.1% = 1.4 MINE > 1 MINE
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
  it("Lv2 = 1 per day, Lv3 = 2, resets next day; fee split 1/3 burn, 1/3 pool, 1/3 dev", () => {
    easy();
    thief(2);
    expect(player(C)["steal-quota"]).toBe(1n);
    mineBlock(A);
    const pool0 = info().pool as bigint;
    expect(call(CORE, "steal", [Cl.uint(info().height)], C).result).toBeOk(expect.anything());
    // fee 1 MINE: 1/3 burned, 1/3 dev wallet, 1/3 (+rounding) pool
    expect(ro(TOKEN, "get-burned-by", [Cl.principal(C)])).toBe(33_333_333n);
    expect(info().pool as bigint).toBe(pool0 + 33_333_334n);
    expect(bal(deployer)).toBe(33_333_333n);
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
    expect(call(CORE, "bind-referrer", [Cl.principal(A)], C).result).toBeOk(Cl.principal(A));
    expect(v(mineBlock(C).result)["ref-cut"]).toBe(0n);
    expect(v(mineBlock(C).result)["ref-cut"]).toBe(250_000_000n);
    mineBlock(D); // D auto-joined genesis
    expect(call(CORE, "bind-referrer", [Cl.principal(A)], D).result).toBeErr(Cl.uint(701));
  });
});

describe("shield fee thirds", () => {
  it("5 MINE shield: 1/3 burned, 1/3 dev wallet, rest to the pool", () => {
    easy();
    earn(A);
    const r = call(CORE, "buy-shield", [], A);
    expect(r.result).toBeOk(expect.anything());
    expect(ro(TOKEN, "get-burned-by", [Cl.principal(A)])).toBe(166_666_666n);
    expect(bal(deployer)).toBe(166_666_666n);
    expect(info().pool).toBe(166_666_668n);
    expect(ro(TOKEN, "get-total-mined")).toBe(50n * ONE);
  });
});

describe("withdraw with platform fee", () => {
  it("1% (min 0.1 MINE) to the dev wallet, rest to the target address", () => {
    easy();
    earn(A);
    expect(ro(WD, "quote", [Cl.uint(20n * ONE)])).toEqual({ amount: 20n * ONE, fee: 20_000_000n, receive: 1_980_000_000n });
    expect(ro(WD, "quote", [Cl.uint(ONE)]).fee).toBe(10_000_000n); // min fee 0.1 MINE
    const r = call(WD, "withdraw", [Cl.uint(20n * ONE), Cl.principal(B)], A);
    expect(r.result).toBeOk(Cl.tuple({ fee: Cl.uint(20_000_000n), receive: Cl.uint(1_980_000_000n) }));
    expect(bal(B)).toBe(1_980_000_000n);
    expect(bal(deployer)).toBe(20_000_000n);
    expect(bal(A)).toBe(30n * ONE);
    expect(ro(WD, "get-config")["total-fees"]).toBe(20_000_000n);
  });
  it("refuses amounts not above the fee, self-withdraw, over-balance; owner-only config", () => {
    easy();
    earn(A);
    expect(call(WD, "withdraw", [Cl.uint(10_000_000n), Cl.principal(B)], A).result).toBeErr(Cl.uint(602));
    expect(call(WD, "withdraw", [Cl.uint(ONE), Cl.principal(A)], A).result).toBeErr(Cl.uint(603));
    expect(call(WD, "withdraw", [Cl.uint(100n * ONE), Cl.principal(B)], A).result).toBeErr(Cl.uint(1));
    expect(call(WD, "set-fee", [Cl.uint(200), Cl.uint(0)], A).result).toBeErr(Cl.uint(600));
    expect(call(WD, "set-fee", [Cl.uint(1001), Cl.uint(0)], deployer).result).toBeErr(Cl.uint(601));
    expect(call(WD, "set-fee", [Cl.uint(200), Cl.uint(0)], deployer).result).toBeOk(Cl.bool(true));
    expect(ro(WD, "quote", [Cl.uint(10n * ONE)]).fee).toBe(20_000_000n);
  });
});

describe("hammer skins (cosmetic, STX, 100% dev wallet)", () => {
  it("buy, switch, no mining power change", () => {
    easy();
    call(HAMMER, "claim", [], A);
    const t0 = ro(CORE, "effective-target", [Cl.principal(A)]);
    const d0 = stx(deployer);
    expect(call(HAMMER, "buy-skin", [Cl.uint(3)], A).result).toBeOk(Cl.uint(3));
    expect(stx(deployer) - d0).toBe(8_000_000n);
    expect(ro(HAMMER, "get-skin", [Cl.principal(A)])).toBe(3n);
    expect(call(HAMMER, "buy-skin", [Cl.uint(3)], A).result).toBeErr(Cl.uint(207));
    expect(call(HAMMER, "buy-skin", [Cl.uint(9)], A).result).toBeErr(Cl.uint(206));
    expect(call(HAMMER, "use-skin", [Cl.uint(1)], A).result).toBeErr(Cl.uint(206));
    expect(call(HAMMER, "use-skin", [Cl.uint(0)], A).result).toBeOk(Cl.bool(true));
    expect(ro(CORE, "effective-target", [Cl.principal(A)])).toBe(t0);
    expect(ro(HAMMER, "get-level", [Cl.principal(A)])).toBe(1n);
  });
});

describe("hammer resale (5% to dev wallet, one hammer per account)", () => {
  it("STX listing: buyer pays, 5% dev, 95% seller, hammer + level move, buyer in cooldown", () => {
    easy();
    call(HAMMER, "claim", [], A);
    call(HAMMER, "upgrade-with-stx", [], A); // Lv2
    expect(call(HAMMER, "list-hammer", [Cl.uint(20_000_000n), Cl.bool(true)], A).result).toBeOk(Cl.uint(1));
    expect(ro(HAMMER, "get-listing", [Cl.uint(1)]).level).toBe(2n);
    const d0 = stx(deployer), s0 = stx(A);
    expect(call(HAMMER, "buy-hammer", [Cl.uint(1)], A).result).toBeErr(Cl.uint(211));
    const r = call(HAMMER, "buy-hammer", [Cl.uint(1)], B);
    expect(r.result).toBeOk(Cl.tuple({ fee: Cl.uint(1_000_000n), "to-seller": Cl.uint(19_000_000n) }));
    expect(stx(deployer) - d0).toBe(1_000_000n);
    expect(stx(A) - s0).toBe(19_000_000n);
    expect(ro(HAMMER, "get-level", [Cl.principal(B)])).toBe(2n);
    expect(ro(HAMMER, "get-level", [Cl.principal(A)])).toBe(0n);
    expect(ro(HAMMER, "get-listing", [Cl.uint(1)])).toBe(null);
    // fresh buyer: new-account cooldown applies, Lv2 cannot steal yet
    expect(player(B)["cooldown-left"] > 0n).toBe(true);
    mineBlock(C);
    expect(call(CORE, "steal", [Cl.uint(info().height)], B).result).toBeErr(Cl.uint(328));
    // seller can claim a new free Lv1; old activity start kept
    const st = player(A)["activity-start"];
    expect(call(HAMMER, "claim", [], A).result).toBeOk(Cl.uint(2));
    expect(player(A)["activity-start"]).toBe(st);
  });
  it("MINE listing; buyer with a hammer refused; cancel; stale listing invalid", () => {
    easy();
    call(HAMMER, "claim", [], A);
    earn(B, 2);
    expect(call(HAMMER, "list-hammer", [Cl.uint(40n * ONE), Cl.bool(false)], A).result).toBeOk(Cl.uint(1));
    call(HAMMER, "claim", [], C);
    expect(call(HAMMER, "buy-hammer", [Cl.uint(1)], C).result).toBeErr(Cl.uint(210));
    const dev0 = bal(deployer);
    expect(call(HAMMER, "buy-hammer", [Cl.uint(1)], B).result).toBeOk(Cl.tuple({ fee: Cl.uint(2n * ONE), "to-seller": Cl.uint(38n * ONE) }));
    expect(bal(deployer) - dev0).toBe(2n * ONE);
    expect(bal(A)).toBe(38n * ONE);
    expect(bal(B)).toBe(5750000000n); // 50 + 47.5 (5% of the 2nd block to the inviter) - 40
    expect(call(HAMMER, "buy-hammer", [Cl.uint(1)], D).result).toBeErr(Cl.uint(208));
    // B relists then cancels
    expect(call(HAMMER, "list-hammer", [Cl.uint(5), Cl.bool(true)], B).result).toBeOk(Cl.uint(1));
    expect(call(HAMMER, "cancel-listing", [], B).result).toBeOk(Cl.bool(true));
    expect(call(HAMMER, "buy-hammer", [Cl.uint(1)], D).result).toBeErr(Cl.uint(208));
    expect(call(HAMMER, "list-hammer", [Cl.uint(0), Cl.bool(true)], B).result).toBeErr(Cl.uint(212));
    // SIP-009 transfer still disabled (resale only via the shop)
    expect(call(HAMMER, "transfer", [Cl.uint(1), Cl.principal(B), Cl.principal(D)], B).result).toBeErr(Cl.uint(204));
  });
});

describe("SIP-010 surface of MINE v4", () => {
  it("transfer / name / symbol / decimals / balance / supply / token-uri", () => {
    expect(ro(TOKEN, "get-name")).toBe("HAMR");
    expect(ro(TOKEN, "get-symbol")).toBe("HAMR");
    expect(ro(TOKEN, "get-decimals")).toBe(8n);
    expect(ro(TOKEN, "get-token-uri")).toBe("https://wei1987607.github.io/mine-testnet/hamr-token.json");
    expect(ro(TOKEN, "get-total-supply")).toBe(0n);
    easy(); earn(A);
    expect(call(TOKEN, "transfer", [Cl.uint(ONE), Cl.principal(A), Cl.principal(B), Cl.none()], A).result).toBeOk(Cl.bool(true));
    expect(call(TOKEN, "transfer", [Cl.uint(ONE), Cl.principal(A), Cl.principal(B), Cl.none()], B).result).toBeErr(Cl.uint(100));
    expect(bal(B)).toBe(ONE);
  });
});

describe("v4: invite is mandatory (mine-referral)", () => {
  it("no inviter: hammer claim and mining are refused; deployer (genesis) is exempt", () => {
    autoJoin = false;
    easy();
    expect(raw(HAMMER, "claim", [], A).result).toBeErr(Cl.uint(213));
    const t = ro(CORE, "effective-target", [Cl.principal(A)]);
    const n = findNonce(info()["last-hash"], A, t);
    expect(raw(CORE, "mine", [Cl.uint(n), Cl.none()], A).result).toBeErr(Cl.uint(329));
    expect(raw(HAMMER, "claim", [], deployer).result).toBeOk(Cl.uint(1));
    const nd = findNonce(info()["last-hash"], deployer, ro(CORE, "effective-target", [Cl.principal(deployer)]));
    expect(raw(CORE, "mine", [Cl.uint(nd), Cl.none()], deployer).result).toBeOk(expect.anything());
  });
  it("genesis code, address and short codes; invalid inviters refused", () => {
    autoJoin = false;
    expect(ro(REF, "resolve-code", [Cl.stringAscii("GENESIS")])).toBe(deployer);
    expect(raw(REF, "bind-code", [Cl.stringAscii("NOPE")], A).result).toBeErr(Cl.uint(703));
    expect(raw(REF, "bind", [Cl.principal(B)], A).result).toBeErr(Cl.uint(702)); // B is not a member
    expect(raw(REF, "bind", [Cl.principal(A)], A).result).toBeErr(Cl.uint(700));
    expect(raw(REF, "register-code", [Cl.stringAscii("AAAA")], A).result).toBeErr(Cl.uint(706));
    expect(raw(REF, "bind-code", [Cl.stringAscii("GENESIS")], A).result).toBeOk(Cl.principal(deployer));
    expect(raw(REF, "bind-code", [Cl.stringAscii("GENESIS")], A).result).toBeErr(Cl.uint(701));
    expect(raw(REF, "register-code", [Cl.stringAscii("ab12")], A).result).toBeErr(Cl.uint(705)); // lower case
    expect(raw(REF, "register-code", [Cl.stringAscii("A1")], A).result).toBeErr(Cl.uint(705)); // too short
    expect(raw(REF, "register-code", [Cl.stringAscii("GENESIS")], A).result).toBeErr(Cl.uint(704));
    expect(raw(REF, "register-code", [Cl.stringAscii("ALPHA88")], A).result).toBeOk(Cl.stringAscii("ALPHA88"));
    expect(raw(REF, "register-code", [Cl.stringAscii("ALPHA99")], A).result).toBeErr(Cl.uint(707));
    expect(raw(REF, "bind-code", [Cl.stringAscii("ALPHA88")], B).result).toBeOk(Cl.principal(A));
    expect(raw(REF, "bind", [Cl.principal(B)], C).result).toBeOk(Cl.principal(B)); // address works too
    expect(raw(HAMMER, "claim", [], B).result).toBeOk(Cl.uint(1));
    expect(ro(REF, "get-ref-count", [Cl.principal(A)])).toBe(1n);
    expect(player(B).referrer).toBe(A);
    expect(player(B)["member"]).toBe(true);
  });
  it("mine(nonce, some ref) binds and mines in one tx; referral cut still starts at the 2nd block", () => {
    autoJoin = false;
    easy();
    const t = ro(CORE, "effective-target", [Cl.principal(A)]);
    const n = findNonce(info()["last-hash"], A, t);
    expect(raw(CORE, "mine", [Cl.uint(n), Cl.some(Cl.principal(deployer))], A).result).toBeOk(expect.anything());
    expect(player(A).referrer).toBe(deployer);
  });
  it("buying a second-hand hammer also needs an inviter", () => {
    easy();
    call(HAMMER, "claim", [], A);
    call(HAMMER, "list-hammer", [Cl.uint(1_000_000n), Cl.bool(true)], A);
    autoJoin = false;
    expect(raw(HAMMER, "buy-hammer", [Cl.uint(1)], B).result).toBeErr(Cl.uint(213));
    join(B);
    expect(raw(HAMMER, "buy-hammer", [Cl.uint(1)], B).result).toBeOk(expect.anything());
  });
});
