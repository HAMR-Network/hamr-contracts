import { describe, expect, it } from "vitest";
import { Cl } from "@stacks/transactions";
import { v, findNonce, powHash, head, POW_LIMIT, ONE } from "./helpers";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!;
const A = accounts.get("wallet_1")!;
const B = accounts.get("wallet_2")!;
const C = accounts.get("wallet_3")!;
const core = `${deployer}.mine-core`;
const market = `${deployer}.mine-market`;

const ro = (contract: string, fn: string, args: any[] = [], sender = deployer) =>
  v(simnet.callReadOnlyFn(contract, fn, args, sender).result);
const call = (contract: string, fn: string, args: any[], sender: string) =>
  simnet.callPublicFn(contract, fn, args, sender);
const info = () => ro("mine-core", "get-mining-info");
const bal = (who: string) => ro("mine-token", "get-balance", [Cl.principal(who)]) as bigint;
const stx = (who: string) => simnet.getAssetsMap().get("STX")!.get(who)!;

function mineBlock(who: string, ref?: string) {
  const i = info();
  const target = ro("mine-core", "effective-target", [Cl.principal(who)]) as bigint;
  const nonce = findNonce(i["last-hash"], who, target);
  return call("mine-core", "mine", [Cl.uint(nonce), ref ? Cl.some(Cl.principal(ref)) : Cl.none()], who);
}
function easy(halving = 210000n, adjust = 2016n, spacing = 10n, reward = 50n * ONE, target = POW_LIMIT) {
  const r = call("mine-core", "configure-mining", [Cl.uint(halving), Cl.uint(adjust), Cl.uint(spacing), Cl.uint(reward), Cl.uint(target)], deployer);
  expect(r.result).toBeOk(Cl.bool(true));
}
function claimAfterLock(who: string, id: bigint) {
  simnet.mineEmptyBlocks(7);
  return call("mine-core", "claim-cart", [Cl.uint(id)], who);
}

describe("token", () => {
  it("SIP-010 metadata, 8 decimals, cap 21M", () => {
    expect(ro("mine-token", "get-symbol")).toBe("MINE");
    expect(ro("mine-token", "get-decimals")).toBe(8n);
    expect(ro("mine-token", "get-max-supply")).toBe(21_000_000n * ONE);
  });
  it("only mine-core can mint", () => {
    const r = call("mine-token", "mint", [Cl.uint(1), Cl.principal(A)], A);
    expect(r.result).toBeErr(Cl.uint(100));
  });
  it("public burn reduces circulating supply, total-mined unchanged", () => {
    easy();
    mineBlock(A);
    claimAfterLock(A, 1n);
    expect(bal(A)).toBe(50n * ONE);
    const r = call("mine-token", "burn", [Cl.uint(10n * ONE)], A);
    expect(r.result).toBeOk(Cl.bool(true));
    const s = ro("mine-token", "get-supply-info");
    expect(s.mined).toBe(50n * ONE);
    expect(s.burned).toBe(10n * ONE);
    expect(s.circulating).toBe(40n * ONE);
    expect(ro("mine-token", "get-burned-by", [Cl.principal(A)])).toBe(10n * ONE);
    // cannot burn more than balance
    expect(call("mine-token", "burn", [Cl.uint(1000n * ONE)], A).result).toBeErr(Cl.uint(1));
  });
});

describe("mining (SHA-256d PoW)", () => {
  it("valid nonce at the real initial difficulty (2^112) produces a block into the cart", () => {
    const i = info();
    expect(i.target).toBe(2n ** 112n);
    expect(i.reward).toBe(50n * ONE);
    const r = mineBlock(A);
    expect(r.result).toBeOk(Cl.tuple({ height: Cl.uint(1), reward: Cl.uint(50n * ONE), "miner-part": Cl.uint(50n * ONE), "ref-cut": Cl.uint(0) }));
    const i2 = info();
    expect(i2.height).toBe(1n);
    // contract hash == JS hash
    expect(i2["last-hash"]).toBe(ro("mine-core", "get-block", [Cl.uint(1)]).hash);
    expect(i2.escrow).toBe(50n * ONE);
    expect(bal(A)).toBe(0n);
    // locked cart
    expect(call("mine-core", "claim-cart", [Cl.uint(1)], A).result).toBeErr(Cl.uint(311));
    expect(call("mine-core", "claim-cart", [Cl.uint(1)], B).result).toBeErr(Cl.uint(313));
    expect(claimAfterLock(A, 1n).result).toBeOk(Cl.uint(50n * ONE));
    expect(bal(A)).toBe(50n * ONE);
    expect(call("mine-core", "claim-cart", [Cl.uint(1)], A).result).toBeErr(Cl.uint(312));
  });
  it("wrong nonce rejected; nonce found by A is useless to B (address is in the hash)", () => {
    const i = info();
    const target = 2n ** 112n;
    // a nonce that fails for A
    let bad = 0n;
    while (head(powHash(i["last-hash"], A, bad)) < target) bad++;
    expect(call("mine-core", "mine", [Cl.uint(bad), Cl.none()], A).result).toBeErr(Cl.uint(301));
    // A's valid nonce, submitted by B
    const good = findNonce(i["last-hash"], A, target);
    expect(head(powHash(i["last-hash"], B, good)) < target).toBe(false);
    expect(call("mine-core", "mine", [Cl.uint(good), Cl.none()], B).result).toBeErr(Cl.uint(301));
    expect(call("mine-core", "mine", [Cl.uint(good), Cl.none()], A).result).toBeOk(expect.anything());
    // replaying the same nonce after the chain moved on fails
    expect(call("mine-core", "mine", [Cl.uint(good), Cl.none()], A).result).toBeErr(Cl.uint(301));
  });
  it("mining params lock after the first block and are owner-only", () => {
    expect(call("mine-core", "configure-mining", [Cl.uint(1), Cl.uint(1), Cl.uint(1), Cl.uint(1), Cl.uint(1)], A).result).toBeErr(Cl.uint(300));
    expect(call("mine-core", "configure-mining", [Cl.uint(1), Cl.uint(1), Cl.uint(1), Cl.uint(1), Cl.uint(POW_LIMIT + 1n)], deployer).result).toBeErr(Cl.uint(304));
    mineBlock(A);
    expect(call("mine-core", "configure-mining", [Cl.uint(1), Cl.uint(1), Cl.uint(1), Cl.uint(1), Cl.uint(1)], deployer).result).toBeErr(Cl.uint(303));
  });
});

describe("halving & cap", () => {
  it("default schedule: 50 -> 25 at 210000 -> ... -> 0 after 33 halvings, total < 21M", () => {
    expect(ro("mine-core", "block-reward-at", [Cl.uint(0)])).toBe(50n * ONE);
    expect(ro("mine-core", "block-reward-at", [Cl.uint(209999)])).toBe(50n * ONE);
    expect(ro("mine-core", "block-reward-at", [Cl.uint(210000)])).toBe(25n * ONE);
    expect(ro("mine-core", "block-reward-at", [Cl.uint(420000)])).toBe(1_250_000_000n);
    let total = 0n;
    for (let e = 0n; e < 40n; e++) total += (ro("mine-core", "block-reward-at", [Cl.uint(e * 210000n)]) as bigint) * 210000n;
    expect(ro("mine-core", "block-reward-at", [Cl.uint(33n * 210000n)])).toBe(0n);
    expect(total).toBe(2_099_999_997_690_000n); // identical to Bitcoin's 20,999,999.9769
    expect(total <= 21_000_000n * ONE).toBe(true);
  });
  it("halving applied on-chain (interval 2)", () => {
    easy(2n);
    const rewards: bigint[] = [];
    for (let k = 0; k < 5; k++) rewards.push(v(mineBlock(A).result).reward);
    expect(rewards).toEqual([50n * ONE, 50n * ONE, 25n * ONE, 25n * ONE, 1_250_000_000n]);
    expect(info().supply.mined).toBe(1625n * ONE / 10n);
    expect(info()["next-halving"]).toBe(6n);
  });
  it("hard cap: last block is clipped to the remaining supply, then mining stops", () => {
    easy(210000n, 2016n, 10n, 20_000_000n * ONE);
    expect(v(mineBlock(A).result).reward).toBe(20_000_000n * ONE);
    expect(v(mineBlock(B).result).reward).toBe(1_000_000n * ONE);
    expect(info().supply.mined).toBe(21_000_000n * ONE);
    expect(mineBlock(C).result).toBeErr(Cl.uint(302));
    // burning does not free room for more mining
    claimAfterLock(A, 1n);
    call("mine-token", "burn", [Cl.uint(1000n * ONE)], A);
    expect(mineBlock(C).result).toBeErr(Cl.uint(302));
    expect(info().supply.mined).toBe(21_000_000n * ONE);
    expect(info().supply.circulating).toBe(20_999_000n * ONE);
  });
});

describe("difficulty adjustment", () => {
  it("fast blocks -> target shrinks, clamped at 4x", () => {
    const t0 = 2n ** 120n;
    easy(210000n, 4n, 100n, 50n * ONE, t0); // expect 400 stacks blocks per 4 MINE blocks
    for (let k = 0; k < 4; k++) mineBlock(A);
    const expected = 400n;
    const t1 = (t0 / expected) * (expected / 4n);
    expect(info().target).toBe(t1);
    expect(t0 / t1).toBe(4n);
  });
  it("slow blocks -> target grows, clamped at 4x and POW_LIMIT", () => {
    const t0 = 2n ** 116n;
    easy(210000n, 4n, 10n, 50n * ONE, t0); // expected 40
    for (let k = 0; k < 4; k++) {
      simnet.mineEmptyBlocks(100);
      mineBlock(A);
    }
    expect(info().target).toBe((t0 / 40n) * 160n);
  });
  it("on-schedule blocks keep the target about the same", () => {
    const t0 = 2n ** 116n;
    easy(210000n, 4n, 10n, 50n * ONE, t0);
    const start = info()["epoch-start"] as bigint;
    for (let k = 0; k < 4; k++) {
      simnet.mineEmptyBlocks(9);
      mineBlock(A);
    }
    const actual = (info()["epoch-start"] as bigint) - start;
    expect(info().target).toBe((t0 / 40n) * actual);
    expect(info()["epoch-start"]).toBeGreaterThan(start);
  });
});

describe("referral (one level, 5%)", () => {
  it("bind, 95/5 split, cannot rebind, cannot self-refer", () => {
    easy();
    expect(call("mine-core", "bind-referrer", [Cl.principal(A)], A).result).toBeErr(Cl.uint(305));
    expect(call("mine-core", "bind-referrer", [Cl.principal(B)], A).result).toBeOk(Cl.bool(true));
    expect(call("mine-core", "bind-referrer", [Cl.principal(C)], A).result).toBeErr(Cl.uint(306));
    const r = v(mineBlock(A).result);
    expect(r["miner-part"]).toBe(4750000000n);
    expect(r["ref-cut"]).toBe(250000000n);
    expect(bal(B)).toBe(250000000n); // paid immediately
    const p = ro("mine-core", "get-player-info", [Cl.principal(B)]);
    expect(p["ref-earnings"]).toBe(250000000n);
    expect(p["ref-count"]).toBe(1n);
    expect(info().supply.mined).toBe(50n * ONE); // split, not extra
  });
  it("bind through the ref arg on first mine; no binding after mining; no multi-level", () => {
    easy();
    mineBlock(B, C); // B -> C
    mineBlock(A, B); // A -> B
    expect(ro("mine-core", "get-referrer", [Cl.principal(A)])).toBe(B);
    // C gets nothing from A's block (one level only)
    expect(bal(C)).toBe(250000000n);
    expect(bal(B)).toBe(250000000n);
    // someone who already mined cannot bind later
    easy; // noop
    const D = accounts.get("wallet_4")!;
    mineBlock(D);
    expect(call("mine-core", "bind-referrer", [Cl.principal(A)], D).result).toBeErr(Cl.uint(324));
  });
});

describe("hammer NFT", () => {
  it("free Lv1, one per account, soulbound", () => {
    expect(call("mine-hammer", "claim", [], A).result).toBeOk(Cl.uint(1));
    expect(call("mine-hammer", "claim", [], A).result).toBeErr(Cl.uint(201));
    expect(ro("mine-hammer", "get-level", [Cl.principal(A)])).toBe(1n);
    expect(call("mine-hammer", "transfer", [Cl.uint(1), Cl.principal(A), Cl.principal(B)], A).result).toBeErr(Cl.uint(204));
    expect(call("mine-hammer", "upgrade-with-stx", [], B).result).toBeErr(Cl.uint(202));
  });
  it("upgrade with STX and MINE pays 100% to dev wallet; level multiplies effective target", () => {
    easy();
    call("mine-hammer", "claim", [], A);
    const dev0 = stx(deployer);
    expect(call("mine-hammer", "upgrade-with-stx", [], A).result).toBeOk(Cl.uint(2));
    expect(stx(deployer) - dev0).toBe(10_000_000n);
    const t = info().target as bigint;
    expect(ro("mine-core", "effective-target", [Cl.principal(A)])).toBe((t / 100n) * 150n);
    // earn MINE, upgrade with MINE
    for (let k = 0; k < 7; k++) mineBlock(A);
    simnet.mineEmptyBlocks(7);
    for (let k = 1n; k <= 7n; k++) call("mine-core", "claim-cart", [Cl.uint(k)], A);
    expect(bal(A)).toBe(350n * ONE);
    expect(call("mine-hammer", "upgrade-with-mine", [], A).result).toBeOk(Cl.uint(3));
    expect(bal(deployer)).toBe(300n * ONE);
    expect(ro("mine-token", "get-total-burned")).toBe(0n);
    expect(ro("mine-core", "effective-target", [Cl.principal(A)])).toBe((t / 100n) * 200n);
  });
  it("dev wallet is owner-configurable only", () => {
    expect(call("mine-hammer", "set-dev-wallet", [Cl.principal(A)], A).result).toBeErr(Cl.uint(200));
    expect(call("mine-hammer", "set-dev-wallet", [Cl.principal(C)], deployer).result).toBeOk(Cl.bool(true));
    call("mine-hammer", "claim", [], A);
    const c0 = stx(C);
    call("mine-hammer", "upgrade-with-stx", [], A);
    expect(stx(C) - c0).toBe(10_000_000n);
  });
  it("max level 5", () => {
    call("mine-hammer", "claim", [], A);
    for (const l of [2n, 3n, 4n, 5n]) expect(call("mine-hammer", "upgrade-with-stx", [], A).result).toBeOk(Cl.uint(l));
    expect(call("mine-hammer", "upgrade-with-stx", [], A).result).toBeErr(Cl.uint(203));
    expect(ro("mine-hammer", "get-multiplier", [Cl.principal(A)])).toBe(500n);
  });
});

describe("steal / shield / vein / checkin", () => {
  function setupThief() {
    easy();
    mineBlock(C); // cart 1 (C)
    simnet.mineEmptyBlocks(7);
    call("mine-core", "claim-cart", [Cl.uint(1)], C);
    expect(bal(C)).toBe(50n * ONE);
  }
  it("steal: fee 50% burned / 50% pool, one attempt per cart, outcome recorded", () => {
    setupThief();
    mineBlock(A); // cart 2
    const r = call("mine-core", "steal", [Cl.uint(2)], C);
    const out = v(r.result);
    expect(out.chance).toBe(30n);
    expect(ro("mine-token", "get-burned-by", [Cl.principal(C)])).toBe(ONE / 2n);
    const cart = ro("mine-core", "get-cart", [Cl.uint(2)]);
    expect(cart.stolen).toBe(true);
    if (out.success) {
      expect(out.amount).toBe(5n * ONE);
      expect(cart.amount).toBe(45n * ONE);
    } else {
      expect(out.amount).toBe(0n);
      expect(cart.amount).toBe(50n * ONE);
    }
    expect(bal(C)).toBe(49n * ONE + out.amount);
    expect(info().pool).toBe(ONE / 2n);
    expect(call("mine-core", "steal", [Cl.uint(2)], C).result).toBeErr(Cl.uint(315));
    // miner can still claim the rest; escrow stays consistent
    simnet.mineEmptyBlocks(7);
    expect(call("mine-core", "claim-cart", [Cl.uint(2)], A).result).toBeOk(Cl.uint(cart.amount));
    expect(info().escrow).toBe(0n);
  });
  it("success and failure both happen over many attempts", () => {
    easy();
    call("mine-core", "configure-game", [Cl.uint(6), Cl.uint(ONE), Cl.uint(100), Cl.uint(5n * ONE), Cl.uint(100), Cl.uint(1000), Cl.uint(10), Cl.uint(ONE), Cl.uint(144)], deployer);
    mineBlock(C);
    simnet.mineEmptyBlocks(7);
    call("mine-core", "claim-cart", [Cl.uint(1)], C);
    let wins = 0, losses = 0;
    for (let k = 2n; k < 32n; k++) {
      mineBlock(A);
      const o = v(call("mine-core", "steal", [Cl.uint(k)], C).result);
      o.success ? wins++ : losses++;
    }
    expect(wins).toBeGreaterThan(0);
    expect(losses).toBeGreaterThan(0);
  });
  it("cannot steal own cart, unlocked cart, or beyond daily limit", () => {
    setupThief();
    mineBlock(C); // cart 2 (C)
    expect(call("mine-core", "steal", [Cl.uint(2)], C).result).toBeErr(Cl.uint(316));
    mineBlock(A); // cart 3
    simnet.mineEmptyBlocks(7);
    expect(call("mine-core", "steal", [Cl.uint(3)], C).result).toBeErr(Cl.uint(314));
    for (let k = 4n; k < 7n; k++) {
      mineBlock(A);
      expect(call("mine-core", "steal", [Cl.uint(k)], C).result).toBeOk(expect.anything());
    }
    mineBlock(A); // cart 7
    expect(call("mine-core", "steal", [Cl.uint(7)], C).result).toBeErr(Cl.uint(317));
  });
  it("chance depends on hammer levels; shield halves it; shield fee split", () => {
    setupThief();
    expect(ro("mine-core", "steal-chance", [Cl.principal(C), Cl.principal(A)])).toBe(30n);
    call("mine-hammer", "claim", [], C);
    call("mine-hammer", "upgrade-with-stx", [], C);
    call("mine-hammer", "upgrade-with-stx", [], C); // Lv3
    expect(ro("mine-core", "steal-chance", [Cl.principal(C), Cl.principal(A)])).toBe(60n);
    call("mine-hammer", "claim", [], A);
    for (let k = 0; k < 4; k++) call("mine-hammer", "upgrade-with-stx", [], A); // Lv5
    expect(ro("mine-core", "steal-chance", [Cl.principal(C), Cl.principal(A)])).toBe(10n);
    expect(ro("mine-core", "steal-chance", [Cl.principal(B), Cl.principal(A)])).toBe(5n);
    expect(ro("mine-core", "steal-chance", [Cl.principal(A), Cl.principal(C)])).toBe(50n); // 30+50-30
    expect(call("mine-core", "buy-shield", [], C).result).toBeOk(expect.anything());
    expect(ro("mine-core", "steal-chance", [Cl.principal(A), Cl.principal(C)])).toBe(25n); // shield halves
    expect(ro("mine-token", "get-burned-by", [Cl.principal(C)])).toBe(250000000n);
    expect(info().pool).toBe(250000000n);
    simnet.mineEmptyBlocks(101);
    expect(ro("mine-core", "steal-chance", [Cl.principal(A), Cl.principal(C)])).toBe(50n);
  });
  it("rich vein opens every N blocks; first valid PoW wins 10% of the pool; no new issuance", () => {
    easy();
    call("mine-core", "configure-game", [Cl.uint(6), Cl.uint(ONE), Cl.uint(3), Cl.uint(5n * ONE), Cl.uint(100), Cl.uint(2), Cl.uint(10), Cl.uint(ONE), Cl.uint(144)], deployer);
    mineBlock(A);
    expect(call("mine-core", "grab-vein", [Cl.uint(0)], B).result).toBeErr(Cl.uint(320));
    mineBlock(A);
    expect(info()["vein-open"]).toBe(true);
    simnet.mineEmptyBlocks(7);
    call("mine-core", "claim-cart", [Cl.uint(1)], A);
    call("mine-core", "fund-pool", [Cl.uint(40n * ONE)], A); // pool funded by players' MINE, not minting
    const mined0 = info().supply.mined;
    const seed = info()["vein-seed"];
    const tB = ro("mine-core", "effective-target", [Cl.principal(B)]);
    let bad = 0n;
    while (head(powHash(seed, B, bad)) < tB) bad++;
    expect(call("mine-core", "grab-vein", [Cl.uint(bad)], B).result).toBeErr(Cl.uint(301));
    const n = findNonce(seed, B, tB);
    expect(call("mine-core", "grab-vein", [Cl.uint(n)], B).result).toBeOk(Cl.uint(4n * ONE));
    expect(bal(B)).toBe(4n * ONE);
    expect(info().pool).toBe(36n * ONE);
    expect(info()["vein-open"]).toBe(false);
    expect(call("mine-core", "grab-vein", [Cl.uint(n)], A).result).toBeErr(Cl.uint(320));
    expect(info().supply.mined).toBe(mined0);
  });
  it("daily check-in pays min(1 MINE, 0.1% pool) once per day, hammer required", () => {
    easy();
    mineBlock(A);
    simnet.mineEmptyBlocks(7);
    call("mine-core", "claim-cart", [Cl.uint(1)], A);
    expect(call("mine-core", "checkin", [], B).result).toBeErr(Cl.uint(323));
    call("mine-hammer", "claim", [], B);
    expect(call("mine-core", "checkin", [], B).result).toBeErr(Cl.uint(321)); // empty pool
    call("mine-core", "fund-pool", [Cl.uint(50n * ONE)], A);
    expect(call("mine-core", "checkin", [], B).result).toBeOk(Cl.uint(5_000_000n)); // 0.1% of 50
    expect(call("mine-core", "checkin", [], B).result).toBeErr(Cl.uint(322));
    expect(ro("mine-core", "get-player-info", [Cl.principal(B)]).stats.checkins).toBe(1n);
  });
  it("leaderboard stats", () => {
    easy();
    call("mine-hammer", "claim", [], A);
    call("mine-hammer", "claim", [], B);
    mineBlock(A);
    mineBlock(A);
    expect(ro("mine-hammer", "get-player-count")).toBe(2n);
    expect(ro("mine-hammer", "get-player", [Cl.uint(1)])).toBe(A);
    const s = ro("mine-core", "get-player-info", [Cl.principal(A)]).stats;
    expect(s.blocks).toBe(2n);
    expect(s.mined).toBe(100n * ONE);
  });
  it("game params owner-only and bounded", () => {
    const args = [6, ONE, 3, 5n * ONE, 100, 10, 10, ONE, 144].map((x) => Cl.uint(x));
    expect(call("mine-core", "configure-game", args, A).result).toBeErr(Cl.uint(300));
    const bad = [6, ONE, 3, 5n * ONE, 100, 10, 90, ONE, 144].map((x) => Cl.uint(x));
    expect(call("mine-core", "configure-game", bad, deployer).result).toBeErr(Cl.uint(304));
  });
});

describe("market AMM", () => {
  function fund() {
    easy();
    for (let k = 0; k < 6; k++) mineBlock(A);
    simnet.mineEmptyBlocks(7);
    for (let k = 1n; k <= 6n; k++) call("mine-core", "claim-cart", [Cl.uint(k)], A);
    expect(bal(A)).toBe(300n * ONE);
  }
  it("add liquidity, swaps both ways with 0.3% LP fee + 0.2% MINE burn, slippage, remove", () => {
    fund();
    let r = call("mine-market", "add-liquidity", [Cl.uint(200n * ONE), Cl.uint(100_000_000n), Cl.uint(1)], A);
    expect(r.result).toBeOk(expect.anything());
    let p = ro("mine-market", "get-pool-info");
    expect(p["reserve-mine"]).toBe(200n * ONE);
    expect(p["reserve-stx"]).toBe(100_000_000n);
    const lp0 = p["lp-supply"] as bigint;
    expect(lp0).toBe(BigInt(Math.floor(Math.sqrt(Number(200n * ONE * 100_000_000n)))));

    // buy MINE with 10 STX
    const stxIn = 10_000_000n;
    const inFee = stxIn * 9970n;
    const gross = (inFee * (200n * ONE)) / (100_000_000n * 10000n + inFee);
    const burn = (gross * 20n) / 10000n;
    const q = ro("mine-market", "quote-stx-for-mine", [Cl.uint(stxIn)]);
    expect(q.out).toBe(gross - burn);
    expect(call("mine-market", "swap-stx-for-mine", [Cl.uint(stxIn), Cl.uint(gross)], B).result).toBeErr(Cl.uint(402)); // slippage
    const balB0 = bal(B);
    r = call("mine-market", "swap-stx-for-mine", [Cl.uint(stxIn), Cl.uint(gross - burn)], B);
    expect(r.result).toBeOk(Cl.tuple({ "mine-out": Cl.uint(gross - burn), burned: Cl.uint(burn) }));
    expect(bal(B) - balB0).toBe(gross - burn);
    p = ro("mine-market", "get-pool-info");
    expect(p["reserve-mine"]).toBe(200n * ONE - gross);
    expect(p["swap-burned"]).toBe(burn);
    expect(ro("mine-token", "get-total-burned")).toBe(burn);
    // k grows (fee stays in pool)
    expect(p["reserve-mine"] * p["reserve-stx"]).toBeGreaterThan(200n * ONE * 100_000_000n);

    // sell MINE
    const mineIn = 5n * ONE;
    const sb = (mineIn * 20n) / 10000n;
    const net = mineIn - sb;
    const rm = p["reserve-mine"], rs = p["reserve-stx"];
    const out = (net * 9970n * rs) / (rm * 10000n + net * 9970n);
    const stxB0 = stx(B);
    r = call("mine-market", "swap-mine-for-stx", [Cl.uint(mineIn), Cl.uint(out)], B);
    expect(r.result).toBeOk(Cl.tuple({ "stx-out": Cl.uint(out), burned: Cl.uint(sb) }));
    expect(stx(B) - stxB0).toBe(out);
    expect(ro("mine-token", "get-burned-by", [Cl.principal(B)])).toBe(sb);
    expect(ro("mine-token", "get-total-burned")).toBe(burn + sb);
    expect(call("mine-market", "swap-mine-for-stx", [Cl.uint(mineIn), Cl.uint(out * 2n)], B).result).toBeErr(Cl.uint(402));

    // second LP adds proportionally
    r = call("mine-market", "add-liquidity", [Cl.uint(10n * ONE), Cl.uint(1_000_000_000n), Cl.uint(1)], A);
    expect(r.result).toBeOk(expect.anything());

    // remove all liquidity
    const lpA = ro("mine-market", "get-lp-balance", [Cl.principal(A)]) as bigint;
    expect(call("mine-market", "remove-liquidity", [Cl.uint(lpA), Cl.uint(1_000_000n * ONE), Cl.uint(0)], A).result).toBeErr(Cl.uint(402));
    r = call("mine-market", "remove-liquidity", [Cl.uint(lpA), Cl.uint(0), Cl.uint(0)], A);
    expect(r.result).toBeOk(expect.anything());
    p = ro("mine-market", "get-pool-info");
    expect(p["lp-supply"]).toBe(0n);
    expect(p["reserve-mine"]).toBe(0n);
    expect(p["reserve-stx"]).toBe(0n);
  });
  it("no liquidity -> error; burn bps owner-only, max 1%, 0 allowed", () => {
    fund();
    expect(call("mine-market", "swap-stx-for-mine", [Cl.uint(1000), Cl.uint(0)], B).result).toBeErr(Cl.uint(403));
    expect(call("mine-market", "set-burn-bps", [Cl.uint(50)], A).result).toBeErr(Cl.uint(400));
    expect(call("mine-market", "set-burn-bps", [Cl.uint(101)], deployer).result).toBeErr(Cl.uint(404));
    expect(call("mine-market", "set-burn-bps", [Cl.uint(0)], deployer).result).toBeOk(Cl.bool(true));
    call("mine-market", "add-liquidity", [Cl.uint(100n * ONE), Cl.uint(100_000_000n), Cl.uint(1)], A);
    const r = v(call("mine-market", "swap-stx-for-mine", [Cl.uint(1_000_000n), Cl.uint(1)], B).result);
    expect(r.burned).toBe(0n);
  });
});
