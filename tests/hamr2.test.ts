// hamr2-* security release: user-asset safety properties.
import { describe, expect, it, beforeEach } from "vitest";
import { Cl } from "@stacks/transactions";
import { v, ONE, POW_LIMIT, findNonce } from "./helpers";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!; // owner = dev wallet
const A = accounts.get("wallet_1")!;
const B = accounts.get("wallet_2")!;
const C = accounts.get("wallet_3")!;
const TOK = "hamr2-token", HAM = "hamr2-hammer", CORE = "hamr2-core", MKT = "hamr2-market", WD = "hamr2-withdraw", WDM = "hamr2-withdraw-multi", SBTC = "mock-sbtc";
const P = (n: string) => Cl.contractPrincipal(deployer, n);
const call = (c: string, fn: string, args: any[], s: string) => simnet.callPublicFn(c, fn, args, s);
const ro = (c: string, fn: string, args: any[] = []) => v(simnet.callReadOnlyFn(c, fn, args, deployer).result);
const hamr = (w: string) => ro(TOK, "get-balance", [Cl.principal(w)]) as bigint;
const stx = (w: string) => simnet.getAssetsMap().get("STX")!.get(w)!;
const U = Cl.uint;
const BIG = 10n ** 30n;

function join(who: string) {
  if (!v(simnet.callReadOnlyFn("mine-referral", "is-member", [Cl.principal(who)], deployer).result))
    expect(call("mine-referral", "bind-code", [Cl.stringAscii("GENESIS")], who).result).toBeOk(expect.anything());
  if ((ro(HAM, "get-level", [Cl.principal(who)]) as bigint) === 0n) expect(call(HAM, "claim", [], who).result).toBeOk(expect.anything());
}
function mineBlock(who: string) {
  const info = ro(CORE, "get-mining-info");
  const t = ro(CORE, "effective-target", [Cl.principal(who)]) as bigint;
  const r = call(CORE, "mine", [U(findNonce(info["last-hash"], who, t)), Cl.none()], who);
  expect(r.result).toBeOk(expect.anything());
  return v(r.result).height as bigint;
}
function giveHamr(who: string, n: number) {
  join(who);
  const ids = [] as bigint[];
  for (let i = 0; i < n; i++) ids.push(mineBlock(who));
  simnet.mineEmptyBlocks(10);
  for (const id of ids) expect(call(CORE, "claim-cart", [U(id)], who).result).toBeOk(expect.anything());
}
beforeEach(() => {
  expect(call(CORE, "configure-mining", [U(210000), U(2016), U(10), U(50n * ONE), U(POW_LIMIT)], deployer).result).toBeOk(Cl.bool(true));
  expect(call(CORE, "configure-guard", [U(0), U(144), U(5)], deployer).result).toBeOk(Cl.bool(true));
});

describe("no admin power over user assets", () => {
  it("exposes exactly the expected public functions (no hidden admin transfer/mint/seize)", () => {
    const ifs = simnet.getContractsInterfaces();
    const pub = (n: string) => ifs.get(`${deployer}.${n}`)!.functions.filter((f: any) => f.access === "public").map((f: any) => f.name).sort();
    expect(pub(TOK)).toEqual(["burn", "mint", "transfer"]);
    expect(pub(CORE)).toEqual(["bind-referrer", "buy-shield", "checkin", "claim-cart", "configure-game", "configure-guard", "configure-mining", "fund-pool", "grab-vein", "mine", "set-paused", "set-steal-quota", "steal"]);
    expect(pub(MKT)).toEqual(["add-liquidity", "add-liquidity-stx", "add-pair", "remove-liquidity", "remove-liquidity-stx", "set-dev-wallet", "set-fee-bps", "set-pair-enabled", "set-paused", "swap-hamr-for-stx", "swap-hamr-for-token", "swap-stx-for-hamr", "swap-token-for-hamr"]);
    expect(pub(HAM)).toEqual(["buy-hammer", "buy-skin", "cancel-listing", "claim", "list-hammer", "set-dev-wallet", "set-multiplier", "set-paused", "set-price", "set-skin-price", "transfer", "upgrade-with-mine", "upgrade-with-stx", "use-skin"]);
    expect(pub(WD)).toEqual(["set-dev-wallet", "set-fee", "withdraw"]);
    expect(pub(WDM)).toEqual(["add-asset", "remove-asset", "set-dev-wallet", "set-fee-bps", "withdraw", "withdraw-stx"]);
  });
  it("dev wallet / anyone but hamr2-core cannot mint; transfer & burn only touch the signer's own tokens", () => {
    giveHamr(A, 1);
    expect(call(TOK, "mint", [U(ONE), Cl.principal(deployer)], deployer).result).toBeErr(U(100));
    expect(call(TOK, "transfer", [U(ONE), Cl.principal(A), Cl.principal(deployer), Cl.none()], deployer).result).toBeErr(U(100));
    expect(call(HAM, "transfer", [U(1), Cl.principal(A), Cl.principal(deployer)], deployer).result).toBeErr(U(204));
    const before = hamr(A);
    expect(call(TOK, "burn", [U(ONE)], deployer).result).toBeErr(expect.anything()); // deployer burns only its own (has none)
    expect(hamr(A)).toBe(before);
  });
  it("owner functions refuse non-owners and refuse the owner when called through another contract (admin phishing)", () => {
    expect(call(MKT, "set-fee-bps", [U(10)], A).result).toBeErr(U(400));
    expect(call(CORE, "set-paused", [Cl.bool(true)], A).result).toBeErr(U(300));
    expect(call("attacker", "phish-admin", [], deployer).result).toBeErr(U(400));
    expect(call("attacker", "phish-pause", [], deployer).result).toBeErr(U(300));
    expect(call(MKT, "set-fee-bps", [U(301)], deployer).result).toBeErr(U(404)); // fee cap 3%
    expect(call(CORE, "configure-game", [6, 101n * ONE, ONE, 100, 5, 10, ONE, 144].map((x) => U(x)), deployer).result).toBeErr(U(304)); // raid fee cap 100 HAMR
  });
  it("pause stops new actions but carts can always be claimed and liquidity always removed", () => {
    giveHamr(A, 3);
    const id = mineBlock(A);
    expect(call(MKT, "add-liquidity-stx", [U(50n * ONE), U(10_000_000), U(1)], A).result).toBeOk(expect.anything());
    expect(call(CORE, "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(MKT, "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(HAM, "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    const info = ro(CORE, "get-mining-info");
    expect(info.paused).toBe(true);
    expect(call(CORE, "mine", [U(findNonce(info["last-hash"], A, ro(CORE, "effective-target", [Cl.principal(A)]))), Cl.none()], A).result).toBeErr(U(331));
    expect(call(MKT, "swap-stx-for-hamr", [U(1_000_000), U(1)], B).result).toBeErr(U(406));
    expect(call(HAM, "upgrade-with-mine", [U(BIG)], A).result).toBeErr(U(214));
    simnet.mineEmptyBlocks(10);
    const b = hamr(A);
    expect(call(CORE, "claim-cart", [U(id)], A).result).toBeOk(U(4750000000n)); // never paused (50 HAMR minus 5% referral)
    expect(hamr(A)).toBe(b + 4750000000n);
    const lp = ro(MKT, "get-lp-balance", [P(MKT), Cl.principal(A)]) as bigint;
    expect(call(MKT, "remove-liquidity-stx", [U(lp), U(1), U(1)], A).result).toBeOk(expect.anything()); // never paused
    expect(call(CORE, "set-paused", [Cl.bool(false)], deployer).result).toBeOk(Cl.bool(true));
    mineBlock(A);
  });
  it("the owner cannot take pool reserves: after every LP exits, the market holds nothing", () => {
    giveHamr(A, 3);
    expect(call(MKT, "add-pair", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeOk(Cl.bool(true));
    call(SBTC, "mint", [U(1_000_000), Cl.principal(A)], A);
    call(SBTC, "mint", [U(1_000_000), Cl.principal(B)], B);
    expect(call(MKT, "add-liquidity", [P(SBTC), U(40n * ONE), U(500_000), U(1)], A).result).toBeOk(expect.anything());
    expect(call(MKT, "swap-token-for-hamr", [P(SBTC), U(10_000), U(1)], B).result).toBeOk(expect.anything());
    expect(call(MKT, "remove-liquidity", [P(SBTC), U(1), U(0), U(0)], deployer).result).toBeErr(U(408)); // owner has no LP
    const lp = ro(MKT, "get-lp-balance", [P(SBTC), Cl.principal(A)]) as bigint;
    expect(call(MKT, "remove-liquidity", [P(SBTC), U(lp), U(1), U(1)], A).result).toBeOk(expect.anything());
    expect(hamr(`${deployer}.${MKT}`)).toBe(0n);
    expect(ro(SBTC, "get-balance", [Cl.principal(`${deployer}.${MKT}`)])).toBe(0n);
  });
});

describe("price / fee front-running guards", () => {
  it("swaps need min-out > 0", () => {
    giveHamr(A, 2);
    expect(call(MKT, "add-liquidity-stx", [U(50n * ONE), U(10_000_000), U(1)], A).result).toBeOk(expect.anything());
    expect(call(MKT, "swap-stx-for-hamr", [U(1_000_000), U(0)], B).result).toBeErr(U(409));
    expect(call(MKT, "swap-stx-for-hamr", [U(1_000_000), U(BIG)], B).result).toBeErr(U(402));
    expect(call(MKT, "swap-stx-for-hamr", [U(1_000_000), U(1)], B).result).toBeOk(expect.anything());
  });
  it("hammer upgrade / skin refuse a price above what the buyer saw", () => {
    giveHamr(A, 3);
    expect(call(HAM, "upgrade-with-mine", [U(100n * ONE - 1n)], A).result).toBeErr(U(215));
    expect(call(HAM, "upgrade-with-mine", [U(100n * ONE)], A).result).toBeOk(U(2));
    expect(call(HAM, "upgrade-with-stx", [U(30_000_000n - 1n)], A).result).toBeErr(U(215));
    expect(call(HAM, "buy-skin", [U(1), U(4_999_999)], A).result).toBeErr(U(215));
    expect(call(HAM, "buy-skin", [U(1), U(5_000_000)], A).result).toBeOk(U(1));
  });
  it("buy-hammer: a seller re-listing higher (or switching currency) cannot overcharge a pending buyer", () => {
    join(A);
    expect(call(HAM, "list-hammer", [U(1_000_000), Cl.bool(true)], A).result).toBeOk(expect.anything());
    call("mine-referral", "bind-code", [Cl.stringAscii("GENESIS")], B);
    const id = ro(HAM, "get-hammer-info", [Cl.principal(A)]).id;
    expect(call(HAM, "list-hammer", [U(900_000_000), Cl.bool(true)], A).result).toBeOk(expect.anything()); // front-run re-list
    const b0 = stx(B);
    expect(call(HAM, "buy-hammer", [U(id), U(1_000_000), Cl.bool(true)], B).result).toBeErr(U(215));
    expect(stx(B)).toBe(b0);
    expect(call(HAM, "buy-hammer", [U(id), U(900_000_000), Cl.bool(false)], B).result).toBeErr(U(215));
    expect(call(HAM, "buy-hammer", [U(id), U(900_000_000), Cl.bool(true)], B).result).toBeOk(expect.anything());
  });
  it("withdraw refuses a fee above the max-fee the user saw (owner raises the fee in between)", () => {
    giveHamr(A, 1);
    expect(call(WD, "withdraw", [U(10n * ONE), Cl.principal(C), U(ONE / 10n)], A).result).toBeOk(expect.anything());
    expect(call(WD, "set-fee", [U(1000), U(10_000_000)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(WD, "withdraw", [U(10n * ONE), Cl.principal(C), U(ONE / 10n)], A).result).toBeErr(U(604));
    expect(call(WDM, "withdraw-stx", [U(1_000_000), Cl.principal(C), U(10_000)], A).result).toBeOk(expect.anything());
    expect(call(WDM, "set-fee-bps", [U(1000)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(WDM, "withdraw-stx", [U(1_000_000), Cl.principal(C), U(10_000)], A).result).toBeErr(U(615));
  });
});

describe("raids", () => {
  it("steal is direct-call only (revert-on-loss wrapper refused) and respects max-fee", () => {
    giveHamr(C, 3);
    expect(call(HAM, "upgrade-with-mine", [U(BIG)], C).result).toBeOk(U(2));
    join(A);
    const id = mineBlock(A);
    expect(call("attacker", "steal-or-revert", [U(id)], C).result).toBeErr(U(330));
    expect(call(CORE, "steal", [U(id), U(ONE - 1n)], C).result).toBeErr(U(332));
    expect(call(CORE, "steal", [U(id), U(ONE)], C).result).toBeOk(expect.anything());
    expect(call(CORE, "buy-shield", [U(5n * ONE - 1n)], A).result).toBeErr(U(332));
  });
});
