// hamr-market-multi + hamr-withdraw-multi + test-usdt
// New pairs HAMR/STX, HAMR/<token> (mock-sbtc stands in for sBTC, test-usdt), 0.5% platform fee -> dev wallet,
// no LP fee, no burn; non-whitelisted token rejected; withdraw 1% to dev wallet.
import { describe, expect, it, beforeEach } from "vitest";
import { Cl } from "@stacks/transactions";
import { v, ONE } from "./helpers";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!; // = dev wallet
const A = accounts.get("wallet_1")!;
const B = accounts.get("wallet_2")!;
const C = accounts.get("wallet_3")!;
const MKT = "hamr-market-multi", WDM = "hamr-withdraw-multi", TOK = "hamr-token", USDT = "test-usdt", SBTC = "mock-sbtc", FAKE = "fake-token";
const P = (n: string) => Cl.contractPrincipal(deployer, n);
const call = (c: string, fn: string, args: any[], s: string) => simnet.callPublicFn(c, fn, args, s);
const ro = (c: string, fn: string, args: any[] = []) => v(simnet.callReadOnlyFn(c, fn, args, deployer).result);
const hamr = (w: string) => ro(TOK, "get-balance", [Cl.principal(w)]) as bigint;
const tb = (c: string, w: string) => ro(c, "get-balance", [Cl.principal(w)]) as bigint;
const stx = (w: string) => simnet.getAssetsMap().get("STX")!.get(w)!;
const STX_KEY = `${deployer}.${MKT}`;

// HAMR can only be minted by hamr-core; give players HAMR by direct ft-mint through a simnet-only path:
// mine is slow here, so we credit balances with simnet's raw asset map is impossible -> use hamr-core mining via the shared helper.
import { findNonce, POW_LIMIT } from "./helpers";
function giveHamr(who: string, blocks = 2) {
  // join under genesis (mandatory invite), easy difficulty, mine, wait, claim
  if (!v(simnet.callReadOnlyFn("mine-referral", "is-member", [Cl.principal(who)], deployer).result))
    expect(call("mine-referral", "bind-code", [Cl.stringAscii("GENESIS")], who).result).toBeOk(expect.anything());
  call("hamr-core", "configure-mining", [Cl.uint(210000), Cl.uint(2016), Cl.uint(10), Cl.uint(50n * ONE), Cl.uint(POW_LIMIT)], deployer);
  const ids: bigint[] = [];
  for (let i = 0; i < blocks; i++) {
    const info = ro("hamr-core", "get-mining-info");
    const t = ro("hamr-core", "effective-target", [Cl.principal(who)]) as bigint;
    const n = findNonce(info["last-hash"], who, t);
    const r = call("hamr-core", "mine", [Cl.uint(n), Cl.none()], who);
    if (r.result.type !== "ok") {
      // needs a hammer first
      call("hamr-hammer", "claim", [], who);
      const r2 = call("hamr-core", "mine", [Cl.uint(findNonce(ro("hamr-core", "get-mining-info")["last-hash"], who, t)), Cl.none()], who);
      expect(r2.result).toBeOk(expect.anything());
      ids.push(v(r2.result).height);
    } else ids.push(v(r.result).height);
  }
  simnet.mineEmptyBlocks(40);
  for (const id of ids) expect(call("hamr-core", "claim-cart", [Cl.uint(id)], who).result).toBeOk(expect.anything());
}

function setup() {
  giveHamr(A, 3); // ~ 147.5 HAMR
  giveHamr(B, 1);
  expect(call(MKT, "add-pair", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeOk(Cl.bool(true));
  expect(call(MKT, "add-pair", [P(USDT), Cl.stringAscii("USDT")], deployer).result).toBeOk(Cl.bool(true));
  call(SBTC, "mint", [Cl.uint(1_000_000), Cl.principal(A)], A);
  call(SBTC, "mint", [Cl.uint(100_000), Cl.principal(B)], B);
  expect(call(USDT, "faucet", [], A).result).toBeOk(Cl.bool(true));
  expect(call(USDT, "faucet", [], B).result).toBeOk(Cl.bool(true));
  call(FAKE, "mint", [Cl.uint(10n ** 12n), Cl.principal(B)], B);
}

describe("hamr-market-multi", () => {
  it("whitelist: owner-only add-pair, duplicates and HAMR itself rejected", () => {
    expect(call(MKT, "add-pair", [P(SBTC), Cl.stringAscii("sBTC")], A).result).toBeErr(Cl.uint(400));
    expect(call(MKT, "add-pair", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeOk(Cl.bool(true));
    expect(call(MKT, "add-pair", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeErr(Cl.uint(407));
    expect(call(MKT, "add-pair", [P(TOK), Cl.stringAscii("HAMR")], deployer).result).toBeErr(Cl.uint(404));
    const keys = ro(MKT, "get-pool-keys");
    expect(keys).toEqual([STX_KEY, `${deployer}.${SBTC}`]);
    expect(ro(MKT, "get-pool", [P(SBTC)]).decimals).toBe(8n);
  });

  it("all four pairs: add liquidity, buy and sell; 0.5% fee goes to the dev wallet; no LP fee, no burn", () => {
    setup();
    // HAMR/STX
    expect(call(MKT, "add-liquidity-stx", [Cl.uint(20n * ONE), Cl.uint(10_000_000), Cl.uint(0)], A).result).toBeOk(expect.anything());
    // HAMR/sBTC 20 HAMR : 0.0002 BTC
    expect(call(MKT, "add-liquidity", [P(SBTC), Cl.uint(20n * ONE), Cl.uint(20_000), Cl.uint(0)], A).result).toBeOk(expect.anything());
    // HAMR/USDT 20 HAMR : 100 USDT
    expect(call(MKT, "add-liquidity", [P(USDT), Cl.uint(20n * ONE), Cl.uint(100_000_000), Cl.uint(0)], A).result).toBeOk(expect.anything());

    const burned0 = ro(TOK, "get-total-burned") as bigint;
    // --- STX buy
    let dev0 = stx(deployer), b0 = hamr(B);
    let q = v(simnet.callReadOnlyFn(MKT, "quote-buy", [Cl.principal(STX_KEY), Cl.uint(1_000_000)], B).result);
    let r = call(MKT, "swap-stx-for-hamr", [Cl.uint(1_000_000), Cl.uint(q.out)], B);
    expect(r.result).toBeOk(Cl.tuple({ out: Cl.uint(q.out), fee: Cl.uint(5_000) }));
    expect(stx(deployer) - dev0).toBe(5_000n);
    expect(hamr(B) - b0).toBe(q.out);
    // exact constant-product without LP fee: out = net*rh/(rt+net)
    expect(q.out).toBe((995_000n * 20n * ONE) / (10_000_000n + 995_000n));
    // --- STX sell
    let devH = hamr(deployer);
    r = call(MKT, "swap-hamr-for-stx", [Cl.uint(ONE), Cl.uint(1)], B);
    expect(r.result).toBeOk(expect.anything());
    expect(hamr(deployer) - devH).toBe(ONE / 200n);

    // --- sBTC buy / sell
    devH = hamr(deployer);
    let devT = tb(SBTC, deployer);
    r = call(MKT, "swap-token-for-hamr", [P(SBTC), Cl.uint(2_000), Cl.uint(1)], B);
    expect(r.result).toBeOk(expect.anything());
    expect(tb(SBTC, deployer) - devT).toBe(10n); // 0.5% of 2000 sats
    r = call(MKT, "swap-hamr-for-token", [P(SBTC), Cl.uint(ONE), Cl.uint(1)], B);
    expect(r.result).toBeOk(expect.anything());
    expect(hamr(deployer) - devH).toBe(ONE / 200n);

    // --- USDT buy / sell
    devH = hamr(deployer);
    devT = tb(USDT, deployer);
    r = call(MKT, "swap-token-for-hamr", [P(USDT), Cl.uint(10_000_000), Cl.uint(1)], B);
    expect(r.result).toBeOk(expect.anything());
    expect(tb(USDT, deployer) - devT).toBe(50_000n); // 0.05 USDT
    r = call(MKT, "swap-hamr-for-token", [P(USDT), Cl.uint(2n * ONE), Cl.uint(1)], B);
    expect(r.result).toBeOk(expect.anything());
    expect(hamr(deployer) - devH).toBe((2n * ONE) / 200n);

    // no burn from swaps
    expect(ro(TOK, "get-total-burned")).toBe(burned0);
    // reserves track contract balances exactly (no hidden LP fee)
    const pu = ro(MKT, "get-pool", [P(USDT)]);
    expect(tb(USDT, `${deployer}.${MKT}`)).toBe(pu["reserve-token"]);
    const ps = ro(MKT, "get-pool", [P(SBTC)]);
    expect(tb(SBTC, `${deployer}.${MKT}`)).toBe(ps["reserve-token"]);
    const px = ro(MKT, "get-pool", [Cl.principal(STX_KEY)]);
    expect(stx(`${deployer}.${MKT}`)).toBe(px["reserve-token"]);
    expect(hamr(`${deployer}.${MKT}`)).toBe(pu["reserve-hamr"] + ps["reserve-hamr"] + px["reserve-hamr"]);
    expect(pu["fees-token"]).toBe(50_000n);
    expect(ps["fees-token"]).toBe(10n);
  });

  it("non-whitelisted token is rejected everywhere", () => {
    setup();
    expect(call(MKT, "swap-token-for-hamr", [P(FAKE), Cl.uint(1_000_000), Cl.uint(1)], B).result).toBeErr(Cl.uint(405));
    expect(call(MKT, "swap-hamr-for-token", [P(FAKE), Cl.uint(ONE), Cl.uint(1)], B).result).toBeErr(Cl.uint(405));
    expect(call(MKT, "add-liquidity", [P(FAKE), Cl.uint(ONE), Cl.uint(1_000_000), Cl.uint(0)], B).result).toBeErr(Cl.uint(405));
    expect(call(MKT, "remove-liquidity", [P(FAKE), Cl.uint(1), Cl.uint(0), Cl.uint(0)], B).result).toBeErr(Cl.uint(405));
    expect(call(WDM, "withdraw", [P(FAKE), Cl.uint(1_000_000), Cl.principal(C)], B).result).toBeErr(Cl.uint(614));
  });

  it("remove liquidity returns the share; LP can't take more than it owns; pause stops swaps but not withdrawals", () => {
    setup();
    call(MKT, "add-liquidity", [P(USDT), Cl.uint(20n * ONE), Cl.uint(100_000_000), Cl.uint(0)], A);
    const lp = ro(MKT, "get-lp-balance", [P(USDT), Cl.principal(A)]) as bigint;
    expect(call(MKT, "remove-liquidity", [P(USDT), Cl.uint(lp + 1n), Cl.uint(0), Cl.uint(0)], A).result).toBeErr(Cl.uint(408));
    expect(call(MKT, "remove-liquidity", [P(USDT), Cl.uint(1), Cl.uint(0), Cl.uint(0)], B).result).toBeErr(Cl.uint(408));
    expect(call(MKT, "set-pair-enabled", [P(USDT), Cl.bool(false)], A).result).toBeErr(Cl.uint(400));
    expect(call(MKT, "set-pair-enabled", [P(USDT), Cl.bool(false)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(MKT, "swap-token-for-hamr", [P(USDT), Cl.uint(1_000_000), Cl.uint(1)], B).result).toBeErr(Cl.uint(406));
    const u0 = tb(USDT, A), h0 = hamr(A);
    const r = call(MKT, "remove-liquidity", [P(USDT), Cl.uint(lp), Cl.uint(0), Cl.uint(0)], A);
    expect(r.result).toBeOk(expect.anything());
    expect(tb(USDT, A) - u0).toBe(100_000_000n);
    expect(hamr(A) - h0).toBe(20n * ONE);
  });

  it("slippage guard, fee cap and owner-only settings", () => {
    setup();
    call(MKT, "add-liquidity", [P(USDT), Cl.uint(20n * ONE), Cl.uint(100_000_000), Cl.uint(0)], A);
    expect(call(MKT, "swap-token-for-hamr", [P(USDT), Cl.uint(1_000_000), Cl.uint(10n * ONE)], B).result).toBeErr(Cl.uint(402));
    expect(call(MKT, "set-fee-bps", [Cl.uint(301)], deployer).result).toBeErr(Cl.uint(404));
    expect(call(MKT, "set-fee-bps", [Cl.uint(100)], A).result).toBeErr(Cl.uint(400));
    expect(call(MKT, "set-dev-wallet", [Cl.principal(A)], B).result).toBeErr(Cl.uint(400));
    // dev wallet change redirects fees
    expect(call(MKT, "set-dev-wallet", [Cl.principal(C)], deployer).result).toBeOk(Cl.bool(true));
    const c0 = tb(USDT, C);
    call(MKT, "swap-token-for-hamr", [P(USDT), Cl.uint(2_000_000), Cl.uint(1)], B);
    expect(tb(USDT, C) - c0).toBe(10_000n);
  });

  it("empty HAMR/STX pool rejects swaps (no liquidity)", () => {
    setup();
    expect(call(MKT, "swap-stx-for-hamr", [Cl.uint(1_000_000), Cl.uint(1)], B).result).toBeErr(Cl.uint(403)); // empty
  });
});

describe("test-usdt faucet", () => {
  it("1,000 tUSDT per claim with a per-address cooldown", () => {
    expect(call(USDT, "faucet", [], C).result).toBeOk(Cl.bool(true));
    expect(tb(USDT, C)).toBe(1_000_000_000n);
    expect(call(USDT, "faucet", [], C).result).toBeErr(Cl.uint(700));
    simnet.mineEmptyBlocks(30);
    expect(call(USDT, "faucet", [], C).result).toBeOk(Cl.bool(true));
    expect(ro(USDT, "get-decimals")).toBe(6n);
    expect(call(USDT, "transfer", [Cl.uint(1), Cl.principal(A), Cl.principal(C), Cl.none()], C).result).toBeErr(Cl.uint(4));
  });
});

describe("hamr-withdraw-multi", () => {
  it("1% fee to the dev wallet for STX and whitelisted tokens; min fee; self/too-small rejected", () => {
    call(USDT, "faucet", [], B);
    // USDT not yet whitelisted
    expect(call(WDM, "withdraw", [P(USDT), Cl.uint(100_000_000), Cl.principal(C)], B).result).toBeErr(Cl.uint(614));
    expect(call(WDM, "add-asset", [P(USDT), Cl.stringAscii("USDT"), Cl.uint(10_000)], A).result).toBeErr(Cl.uint(610));
    expect(call(WDM, "add-asset", [P(USDT), Cl.stringAscii("USDT"), Cl.uint(10_000)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(WDM, "add-asset", [P(TOK), Cl.stringAscii("HAMR"), Cl.uint(0)], deployer).result).toBeErr(Cl.uint(611));
    const d0 = tb(USDT, deployer), c0 = tb(USDT, C);
    expect(call(WDM, "withdraw", [P(USDT), Cl.uint(100_000_000), Cl.principal(C)], B).result).toBeOk(Cl.tuple({ fee: Cl.uint(1_000_000), receive: Cl.uint(99_000_000) }));
    expect(tb(USDT, deployer) - d0).toBe(1_000_000n);
    expect(tb(USDT, C) - c0).toBe(99_000_000n);
    // min fee 0.01 USDT applies to small amounts
    expect(v(simnet.callReadOnlyFn(WDM, "quote", [P(USDT), Cl.uint(100_000)], B).result).fee).toBe(10_000n);
    expect(call(WDM, "withdraw", [P(USDT), Cl.uint(10_000), Cl.principal(C)], B).result).toBeErr(Cl.uint(612));
    expect(call(WDM, "withdraw", [P(USDT), Cl.uint(1_000_000), Cl.principal(B)], B).result).toBeErr(Cl.uint(613));
    // STX
    const ds = stx(deployer), cs = stx(C);
    expect(call(WDM, "withdraw-stx", [Cl.uint(5_000_000), Cl.principal(C)], B).result).toBeOk(Cl.tuple({ fee: Cl.uint(50_000), receive: Cl.uint(4_950_000) }));
    expect(stx(deployer) - ds).toBe(50_000n);
    expect(stx(C) - cs).toBe(4_950_000n);
    const a = ro(WDM, "get-asset", [P(USDT)]);
    expect(a["total-fees"]).toBe(1_000_000n);
  });
});
