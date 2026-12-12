// hamr2-node (node staking + fee sharing), hamr3-market / hamr3-orderbook (1% fee: 0.5% nodes + 0.5% dev),
// gift transfer (hamr2-withdraw + mine-referral resolve-code).
import { describe, expect, it, beforeEach } from "vitest";
import { Cl, randomPrivateKey, privateKeyToAddress } from "@stacks/transactions";
import { v, ONE, POW_LIMIT, findNonce } from "./helpers";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!; // owner = dev wallet
const A = accounts.get("wallet_1")!;
const B = accounts.get("wallet_2")!;
const C = accounts.get("wallet_3")!;
const D = accounts.get("wallet_4")!;
const TOK = "hamr2-token", HAM = "hamr2-hammer", CORE = "hamr2-core", NODE = "hamr2-node", MKT = "hamr3-market", OB = "hamr3-orderbook", SBTC = "mock-sbtc";
const P = (n: string) => Cl.contractPrincipal(deployer, n);
const NODEP = `${deployer}.${NODE}`;
const call = (c: string, fn: string, args: any[], s: string) => simnet.callPublicFn(c, fn, args, s);
const ro = (c: string, fn: string, args: any[] = []) => v(simnet.callReadOnlyFn(c, fn, args, deployer).result);
const hamr = (w: string) => ro(TOK, "get-balance", [Cl.principal(w)]) as bigint;
const sbtc = (w: string) => ro(SBTC, "get-balance", [Cl.principal(w)]) as bigint;
const stx = (w: string) => BigInt(simnet.getAssetsMap().get("STX")!.get(w) ?? 0n);
const U = Cl.uint;
const H = (n: number | bigint) => BigInt(n) * ONE;
const MIN = H(10000);
const DELAY = 10080;
const ERR = { PAUSED: 901, AMOUNT: 902, BELOW: 903, FULL: 904, NOTNODE: 905, REM: 906, NOEXIT: 907, LOCKED: 908, ASSET: 909, NOTHING: 911, AUTH: 900 };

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
// mine HAMR for `who` (big block reward configured in beforeEach)
function mineHamr(who: string, blocks: number) {
  join(who);
  const got = [] as bigint[];
  for (let i = 0; i < blocks; i++) got.push(mineBlock(who));
  simnet.mineEmptyBlocks(10);
  for (const id of got) expect(call(CORE, "claim-cart", [U(id)], who).result).toBeOk(expect.anything());
}
const send = (from: string, to: string, amt: bigint) =>
  expect(call(TOK, "transfer", [U(amt), Cl.principal(from), Cl.principal(to), Cl.none()], from).result).toBeOk(Cl.bool(true));
const stake = (who: string, amt: bigint) => call(NODE, "stake", [U(amt)], who);
const exit = (who: string, amt: bigint) => call(NODE, "request-exit", [U(amt)], who);
const pending = (asset: string, who: string) => ro(NODE, "pending-reward", [Cl.principal(asset), Cl.principal(who)]) as bigint;
const HAMRK = `${deployer}.${TOK}`;
const STXK = NODEP;
const errU = (n: number) => Cl.error(U(n));
// invariant: node contract HAMR = active stakes + exits + unclaimed HAMR rewards (claimable or undistributed, plus dust)
function nodeHamrCovers() {
  const cfg = ro(NODE, "get-config");
  const a = ro(NODE, "get-asset", [Cl.principal(HAMRK)]);
  const rewardsLeft = a["total-in"] - a["total-claimed"];
  expect(hamr(NODEP)).toBe(cfg["total-active"] + cfg["total-exiting"] + rewardsLeft);
}

beforeEach(() => {
  expect(call(CORE, "configure-mining", [U(210000), U(2016), U(10), U(400000n * ONE), U(POW_LIMIT)], deployer).result).toBeOk(Cl.bool(true));
  expect(call(CORE, "configure-guard", [U(0), U(144), U(5)], deployer).result).toBeOk(Cl.bool(true));
});

describe("hamr2-node: staking, seats, exits", () => {
  it("admin surface is only pause + register asset; no function can move stakes", () => {
    const ifs = simnet.getContractsInterfaces();
    const pub = ifs.get(NODEP)!.functions.filter((f: any) => f.access === "public").map((f: any) => f.name).sort();
    expect(pub).toEqual(["add-reward", "add-reward-asset", "add-reward-stx", "claim", "claim-stx", "distribute", "request-exit", "set-paused", "stake", "withdraw"]);
    const cfg = ro(NODE, "get-config");
    expect(cfg["min-stake"]).toBe(MIN);
    expect(cfg["max-nodes"]).toBe(21n);
    expect(cfg["exit-delay"]).toBe(10080n);
    expect(ro(NODE, "get-asset-keys")).toEqual([HAMRK, STXK]);
    // non-owner cannot pause / register
    expect(call(NODE, "set-paused", [Cl.bool(true)], A).result).toBeErr(U(ERR.AUTH));
    expect(call(NODE, "add-reward-asset", [P(SBTC), Cl.stringAscii("sBTC")], A).result).toBeErr(U(ERR.AUTH));
  });

  it("stake: minimum 10,000 HAMR, top-up, share bps", () => {
    mineHamr(A, 1);
    expect(stake(A, MIN - 1n).result).toBeErr(U(ERR.BELOW));
    expect(stake(A, MIN).result).toBeOk(expect.anything());
    expect(ro(NODE, "is-node", [Cl.principal(A)])).toBe(true);
    expect(stake(A, 1n).result).toBeOk(expect.anything()); // top-up any amount
    expect(ro(NODE, "get-stake", [Cl.principal(A)])).toBe(MIN + 1n);
    send(A, B, H(30000));
    expect(stake(B, H(30000)).result).toBeOk(expect.anything());
    expect(ro(NODE, "get-share-bps", [Cl.principal(B)])).toBe(7499n);
    expect(ro(NODE, "get-nodes")).toEqual([A, B]);
    nodeHamrCovers();
  });

  it("21 seats; a bigger newcomer displaces the smallest node, whose stake goes to its exit queue (not confiscated)", () => {
    mineHamr(A, 3);
    const keys = Array.from({ length: 22 }, () => privateKeyToAddress(randomPrivateKey(), "testnet"));
    keys.forEach((k, i) => send(A, k, H(10000 + i * 10 + 100)));
    for (let i = 0; i < 21; i++) expect(stake(keys[i], H(10000 + i * 10)).result).toBeOk(expect.anything());
    expect((ro(NODE, "get-nodes") as string[]).length).toBe(21);
    expect(ro(NODE, "get-min-node").who).toBe(keys[0]);
    expect(ro(NODE, "required-stake")).toBe(MIN + 1n);
    // newcomer with equal-or-less than the smallest is refused
    expect(stake(keys[21], H(10000)).result).toBeErr(U(ERR.FULL));
    // reward before displacement: keys[0] keeps what it earned
    expect(call(NODE, "add-reward", [P(TOK), U(H(100))], A).result).toBeOk(Cl.bool(true));
    const earned0 = pending(HAMRK, keys[0]);
    expect(earned0).toBeGreaterThan(0n);
    const r = stake(keys[21], H(10000) + 5n);
    expect(r.result).toBeOk(expect.anything());
    expect(v(r.result).displaced).toBe(keys[0]);
    const nodes = ro(NODE, "get-nodes") as string[];
    expect(nodes.length).toBe(21);
    expect(nodes.includes(keys[0])).toBe(false);
    expect(nodes.includes(keys[21])).toBe(true);
    const e = ro(NODE, "get-exit", [Cl.principal(keys[0])]);
    expect(e.amount).toBe(H(10000));
    // displaced node still owns its earned reward and can claim it; it stops earning
    expect(pending(HAMRK, keys[0])).toBe(earned0);
    expect(call(NODE, "add-reward", [P(TOK), U(H(50))], A).result).toBeOk(Cl.bool(true));
    expect(pending(HAMRK, keys[0])).toBe(earned0);
    const before = hamr(keys[0]);
    expect(call(NODE, "claim", [P(TOK)], keys[0]).result).toBeOk(U(earned0));
    // and withdraws its stake after the delay
    expect(call(NODE, "withdraw", [], keys[0]).result).toBeErr(U(ERR.LOCKED));
    simnet.mineEmptyBlocks(DELAY);
    expect(call(NODE, "withdraw", [], keys[0]).result).toBeOk(U(H(10000)));
    expect(hamr(keys[0])).toBe(before + earned0 + H(10000));
    nodeHamrCovers();
  });

  it("exit: full or partial (>= min left), 10,080-block wait, only the owner withdraws", () => {
    mineHamr(A, 1);
    expect(stake(A, H(25000)).result).toBeOk(expect.anything());
    expect(exit(A, H(20000)).result).toBeErr(U(ERR.REM)); // would leave 5,000 < min
    expect(exit(A, H(26000)).result).toBeErr(U(ERR.AMOUNT));
    expect(exit(B, H(1)).result).toBeErr(U(ERR.NOTNODE));
    const r = exit(A, H(15000));
    expect(r.result).toBeOk(expect.anything());
    const unlock = v(r.result).unlock as bigint;
    expect(unlock - BigInt(simnet.blockHeight)).toBeGreaterThanOrEqual(BigInt(DELAY - 1));
    expect(ro(NODE, "get-stake", [Cl.principal(A)])).toBe(H(10000));
    // others cannot withdraw A's exit (they have none; payout always to tx-sender)
    expect(call(NODE, "withdraw", [], B).result).toBeErr(U(ERR.NOEXIT));
    simnet.mineEmptyBlocks(Number(unlock) - simnet.blockHeight - 2);
    expect(call(NODE, "withdraw", [], A).result).toBeErr(U(ERR.LOCKED));
    simnet.mineEmptyBlocks(1);
    const before = hamr(A);
    expect(call(NODE, "withdraw", [], A).result).toBeOk(U(H(15000)));
    expect(hamr(A)).toBe(before + H(15000));
    // full exit frees the seat
    expect(exit(A, H(10000)).result).toBeOk(expect.anything());
    expect(ro(NODE, "get-nodes")).toEqual([]);
    expect(ro(NODE, "get-config")["total-active"]).toBe(0n);
    nodeHamrCovers();
  });

  it("a second exit while the first is matured pays the first out automatically", () => {
    mineHamr(A, 1);
    expect(stake(A, H(30000)).result).toBeOk(expect.anything());
    expect(exit(A, H(10000)).result).toBeOk(expect.anything());
    simnet.mineEmptyBlocks(DELAY);
    const before = hamr(A);
    expect(exit(A, H(10000)).result).toBeOk(expect.anything());
    expect(hamr(A)).toBe(before + H(10000));
    expect(ro(NODE, "get-exit", [Cl.principal(A)]).amount).toBe(H(10000));
    nodeHamrCovers();
  });

  it("pause stops new stakes only; exit, withdraw and claim still work", () => {
    mineHamr(A, 1);
    send(A, B, H(20000));
    expect(stake(A, H(20000)).result).toBeOk(expect.anything());
    expect(call(NODE, "add-reward-stx", [U(1_000_000)], C).result).toBeOk(Cl.bool(true));
    expect(call(NODE, "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    expect(stake(B, H(20000)).result).toBeErr(U(ERR.PAUSED));
    expect(stake(A, H(1)).result).toBeErr(U(ERR.PAUSED));
    // deposits still accepted while paused (markets keep paying fees)
    expect(call(NODE, "add-reward", [P(TOK), U(H(10))], A).result).toBeOk(Cl.bool(true));
    expect(call(NODE, "claim-stx", [], A).result).toBeOk(U(1_000_000));
    expect(call(NODE, "claim", [P(TOK)], A).result).toBeOk(U(H(10)));
    expect(exit(A, H(20000)).result).toBeOk(expect.anything());
    simnet.mineEmptyBlocks(DELAY);
    expect(call(NODE, "withdraw", [], A).result).toBeOk(U(H(20000)));
    nodeHamrCovers();
  });

  it("non-owners of a stake cannot touch it: claim/withdraw pay only tx-sender; admin has no path", () => {
    mineHamr(A, 1);
    expect(stake(A, H(20000)).result).toBeOk(expect.anything());
    expect(call(NODE, "add-reward-stx", [U(500_000)], C).result).toBeOk(Cl.bool(true));
    const bStx = stx(B);
    expect(call(NODE, "claim-stx", [], B).result).toBeErr(U(ERR.NOTHING));
    expect(call(NODE, "claim-stx", [], deployer).result).toBeErr(U(ERR.NOTHING));
    expect(exit(A, H(20000)).result).toBeOk(expect.anything());
    simnet.mineEmptyBlocks(DELAY);
    expect(call(NODE, "withdraw", [], B).result).toBeErr(U(ERR.NOEXIT));
    expect(call(NODE, "withdraw", [], deployer).result).toBeErr(U(ERR.NOEXIT));
    expect(stx(B)).toBe(bStx);
    expect(ro(NODE, "get-exit", [Cl.principal(A)]).amount).toBe(H(20000));
    expect(call(NODE, "withdraw", [], A).result).toBeOk(U(H(20000)));
    expect(pending(STXK, A)).toBe(500_000n);
  });
});

describe("hamr2-node: rewards", () => {
  it("splits by stake share across HAMR, STX and a registered SIP-010 (sBTC)", () => {
    mineHamr(A, 1);
    send(A, B, H(30000));
    expect(stake(A, H(10000)).result).toBeOk(expect.anything());
    expect(stake(B, H(30000)).result).toBeOk(expect.anything());
    // unregistered asset rejected
    expect(call(SBTC, "mint", [U(1_000_000), Cl.principal(C)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(NODE, "add-reward", [P(SBTC), U(1000)], C).result).toBeErr(U(ERR.ASSET));
    expect(call(NODE, "add-reward-asset", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeOk(Cl.bool(true));
    expect(call(NODE, "add-reward", [P(SBTC), U(4000)], C).result).toBeOk(Cl.bool(true));
    expect(call(NODE, "add-reward-stx", [U(8_000_000)], C).result).toBeOk(Cl.bool(true));
    expect(call(NODE, "add-reward", [P(TOK), U(H(40))], A).result).toBeOk(Cl.bool(true));
    const SB = `${deployer}.${SBTC}`;
    expect(pending(SB, A)).toBe(1000n);
    expect(pending(SB, B)).toBe(3000n);
    expect(pending(STXK, A)).toBe(2_000_000n);
    expect(pending(STXK, B)).toBe(6_000_000n);
    expect(pending(HAMRK, A)).toBe(H(10));
    expect(pending(HAMRK, B)).toBe(H(30));
    const rows = ro(NODE, "get-pending-rewards", [Cl.principal(B)]);
    expect(rows.map((r: any) => [r.symbol, r.amount])).toEqual([["HAMR", H(30)], ["STX", 6_000_000n], ["sBTC", 3000n]]);
    // a later joiner earns nothing from the past
    send(A, C, H(10000));
    expect(stake(C, H(10000)).result).toBeOk(expect.anything());
    expect(pending(STXK, C)).toBe(0n);
    expect(call(NODE, "add-reward-stx", [U(5_000_000)], D).result).toBeOk(Cl.bool(true));
    expect(pending(STXK, C)).toBe(1_000_000n);
    expect(pending(STXK, B)).toBe(9_000_000n);
    // claims
    const b0 = sbtc(B);
    expect(call(NODE, "claim", [P(SBTC)], B).result).toBeOk(U(3000));
    expect(sbtc(B)).toBe(b0 + 3000n);
    expect(call(NODE, "claim", [P(SBTC)], B).result).toBeErr(U(ERR.NOTHING));
    const s0 = stx(A);
    expect(call(NODE, "claim-stx", [], A).result).toBeOk(U(3_000_000));
    expect(stx(A)).toBe(s0 + 3_000_000n);
    // a top-up settles first: old rate up to now, new rate after
    expect(stake(A, H(10000)).result).toBeOk(expect.anything()); // A 20k, B 30k, C 10k
    expect(call(NODE, "add-reward-stx", [U(6_000_000)], D).result).toBeOk(Cl.bool(true));
    expect(pending(STXK, A)).toBe(2_000_000n);
    expect(pending(STXK, B)).toBe(12_000_000n);
    nodeHamrCovers();
  });

  it("with no node, rewards wait in the pool (undistributed) and go to the first nodes on the next deposit / distribute", () => {
    mineHamr(A, 1);
    expect(call(NODE, "add-reward-stx", [U(3_000_000)], C).result).toBeOk(Cl.bool(true));
    expect(call(NODE, "add-reward", [P(TOK), U(H(5))], A).result).toBeOk(Cl.bool(true));
    let a = ro(NODE, "get-asset", [Cl.principal(STXK)]);
    expect(a.undistributed).toBe(3_000_000n);
    expect(stx(NODEP)).toBe(3_000_000n); // held by the node contract, not sent to anyone
    expect(call(NODE, "distribute", [Cl.principal(STXK)], C).result).toBeErr(U(ERR.NOTHING)); // still no node
    send(A, B, H(10000));
    expect(stake(A, H(30000)).result).toBeOk(expect.anything());
    expect(stake(B, H(10000)).result).toBeOk(expect.anything());
    expect(pending(STXK, A)).toBe(0n);
    // anyone can push the backlog to current nodes
    expect(call(NODE, "distribute", [Cl.principal(STXK)], C).result).toBeOk(Cl.bool(true));
    expect(pending(STXK, A)).toBe(2_250_000n);
    expect(pending(STXK, B)).toBe(750_000n);
    // HAMR backlog goes out with the next deposit
    expect(call(NODE, "add-reward", [P(TOK), U(H(3))], A).result).toBeOk(Cl.bool(true));
    expect(pending(HAMRK, A)).toBe(H(6));
    expect(pending(HAMRK, B)).toBe(H(2));
    a = ro(NODE, "get-asset", [Cl.principal(HAMRK)]);
    expect(a.undistributed).toBe(0n);
    nodeHamrCovers();
  });

  it("rounding never pays out more than was deposited", () => {
    mineHamr(A, 1);
    send(A, B, H(10001)); send(A, C, H(10001));
    expect(stake(A, H(10000) + 7n).result).toBeOk(expect.anything());
    expect(stake(B, H(10000) + 3n).result).toBeOk(expect.anything());
    expect(stake(C, H(10000) + 1n).result).toBeOk(expect.anything());
    let total = 0n;
    for (const x of [1n, 2n, 7n, 13n, 101n, 999_999n]) { expect(call(NODE, "add-reward-stx", [U(x)], D).result).toBeOk(Cl.bool(true)); total += x; }
    const sum = pending(STXK, A) + pending(STXK, B) + pending(STXK, C);
    expect(sum <= total).toBe(true);
    expect(total - sum <= 3n).toBe(true);
    for (const w of [A, B, C]) if (pending(STXK, w) > 0n) expect(call(NODE, "claim-stx", [], w).result).toBeOk(expect.anything());
    expect(stx(NODEP) >= 0n).toBe(true);
  });
});

describe("hamr3-market: 1% fee = 0.5% nodes + 0.5% dev", () => {
  function seedStxPool() {
    mineHamr(A, 1);
    expect(call(MKT, "add-liquidity-stx", [U(H(100000)), U(100_000_000_000n), U(1)], A).result).toBeOk(expect.anything());
  }
  it("config and pair opening requires a node reward asset", () => {
    const cfg = ro(MKT, "get-config");
    expect(cfg["fee-bps"]).toBe(100n);
    expect(cfg["node-share-bps"]).toBe(5000n);
    expect(cfg["node-pool"]).toBe(NODEP);
    expect(call(MKT, "add-pair", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeErr(U(410));
    expect(call(NODE, "add-reward-asset", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeOk(Cl.bool(true));
    expect(call(MKT, "add-pair", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeOk(Cl.bool(true));
    expect(call(MKT, "set-fee-bps", [U(301)], deployer).result).toBeErr(U(404));
  });

  it("STX buy: fee split, with node present", () => {
    seedStxPool();
    send(A, B, H(10000));
    expect(stake(B, H(10000)).result).toBeOk(expect.anything());
    const dev0 = stx(deployer), node0 = stx(NODEP);
    const r = call(MKT, "swap-stx-for-hamr", [U(10_000_000), U(1)], C);
    expect(r.result).toBeOk(expect.anything());
    expect(v(r.result).fee).toBe(100_000n);
    expect(stx(deployer) - dev0).toBe(50_000n);
    expect(stx(NODEP) - node0).toBe(50_000n);
    expect(pending(STXK, B)).toBe(50_000n);
  });

  it("HAMR sell with no node: node half waits in hamr2-node, dev half to dev wallet; no other address gets it", () => {
    seedStxPool();
    const devH = hamr(deployer);
    const r = call(MKT, "swap-hamr-for-stx", [U(H(1000)), U(1)], A);
    expect(r.result).toBeOk(expect.anything());
    expect(hamr(deployer) - devH).toBe(H(5));
    expect(ro(NODE, "get-asset", [Cl.principal(HAMRK)]).undistributed).toBe(H(5));
    expect(hamr(NODEP)).toBe(H(5));
  });

  it("token pair (sBTC) both directions + remove-liquidity works while paused", () => {
    mineHamr(A, 1);
    expect(call(NODE, "add-reward-asset", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeOk(Cl.bool(true));
    expect(call(MKT, "add-pair", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeOk(Cl.bool(true));
    expect(call(SBTC, "mint", [U(10_000_000_000n), Cl.principal(A)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(MKT, "add-liquidity", [P(SBTC), U(H(50000)), U(1_000_000_000n), U(1)], A).result).toBeOk(expect.anything());
    send(A, B, H(10000));
    expect(stake(B, H(10000)).result).toBeOk(expect.anything());
    const SB = `${deployer}.${SBTC}`;
    const dev0 = sbtc(deployer);
    expect(call(MKT, "swap-token-for-hamr", [P(SBTC), U(1_000_000), U(1)], A).result).toBeOk(expect.anything());
    expect(sbtc(deployer) - dev0).toBe(5000n);
    expect(pending(SB, B)).toBe(5000n);
    expect(call(MKT, "swap-hamr-for-token", [P(SBTC), U(H(100)), U(1)], A).result).toBeOk(expect.anything());
    expect(pending(HAMRK, B)).toBe(H(100) / 200n);
    expect(call(MKT, "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(MKT, "swap-hamr-for-token", [P(SBTC), U(H(100)), U(1)], A).result).toBeErr(U(406));
    const lp = ro(MKT, "get-lp-balance", [Cl.principal(SB), Cl.principal(A)]) as bigint;
    expect(call(MKT, "remove-liquidity", [P(SBTC), U(lp), U(1), U(1)], A).result).toBeOk(expect.anything());
    expect(call(NODE, "claim", [P(SBTC)], B).result).toBeOk(U(5000));
  });
});

describe("hamr3-orderbook: 1% per side = 0.5% nodes + 0.5% dev", () => {
  const SCALE = 10n ** 14n;
  const ids = (...n: number[]) => Cl.list(n.map((x) => U(x)));
  const PRICE = 250000n * 1000000n; // 0.25 STX / HAMR
  it("fill splits both fee legs (escrow leg and wallet leg); cancel still returns escrow when paused", () => {
    mineHamr(A, 1);
    send(A, D, H(10000));
    expect(stake(D, H(10000)).result).toBeOk(expect.anything());
    const amt = H(1000);
    // A posts an ask (HAMR escrowed)
    expect(call(OB, "sell", [P(SBTC), Cl.bool(true), U(PRICE), U(amt), ids(), Cl.bool(true)], A).result).toBeOk(expect.anything());
    const devH = hamr(deployer), devS = stx(deployer), nodeS = stx(NODEP);
    // C buys it: pays quote from wallet, receives HAMR from escrow
    const r = call(OB, "buy", [P(SBTC), Cl.bool(true), U(PRICE), U(amt), ids(1), Cl.bool(false)], C);
    expect(r.result).toBeOk(expect.anything());
    const q = (amt * PRICE + SCALE - 1n) / SCALE;
    const fq = (q * 100n) / 10000n, fh = (amt * 100n) / 10000n;
    expect(hamr(deployer) - devH).toBe(fh - fh / 2n);
    expect(pending(HAMRK, D)).toBe(fh / 2n);
    expect(stx(deployer) - devS).toBe(fq - fq / 2n);
    expect(stx(NODEP) - nodeS).toBe(fq / 2n);
    expect(hamr(C)).toBe(amt - fh);
  });

  it("bid escrow leg: node gets half the quote fee from escrow", () => {
    mineHamr(A, 1);
    send(A, D, H(10000));
    expect(stake(D, H(10000)).result).toBeOk(expect.anything());
    const amt = H(1000);
    expect(call(OB, "buy", [P(SBTC), Cl.bool(true), U(PRICE), U(amt), ids(), Cl.bool(true)], C).result).toBeOk(expect.anything());
    const devS = stx(deployer), nodeS = stx(NODEP), devH = hamr(deployer);
    expect(call(OB, "sell", [P(SBTC), Cl.bool(true), U(PRICE), U(amt), ids(1), Cl.bool(false)], A).result).toBeOk(expect.anything());
    const q = (amt * PRICE) / SCALE;
    const fq = (q * 100n) / 10000n, fh = (amt * 100n) / 10000n;
    expect(stx(NODEP) - nodeS).toBe(fq / 2n);
    expect(stx(deployer) - devS).toBe(fq - fq / 2n);
    expect(hamr(deployer) - devH).toBe(fh - fh / 2n);
    expect(pending(HAMRK, D)).toBe(fh / 2n);
    // pause: new orders blocked, cancel still works
    expect(call(OB, "sell", [P(SBTC), Cl.bool(true), U(PRICE), U(amt), ids(), Cl.bool(true)], A).result).toBeOk(expect.anything());
    expect(call(OB, "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(OB, "sell", [P(SBTC), Cl.bool(true), U(PRICE), U(amt), ids(), Cl.bool(true)], A).result).toBeErr(U(802));
    expect(call(OB, "cancel", [P(SBTC), Cl.bool(true), U(2)], B).result).toBeErr(U(806));
    expect(call(OB, "cancel", [P(SBTC), Cl.bool(true), U(2)], A).result).toBeOk(U(amt));
    expect(ro(OB, "get-config")["fee-bps"]).toBe(100n);
  });
});

describe("old contracts: users can still take their assets back themselves", () => {
  it("hamr2-market LP removes liquidity; hamr2-orderbook maker cancels (both even when paused)", () => {
    mineHamr(A, 1);
    expect(call("hamr2-market", "add-liquidity-stx", [U(H(1000)), U(1_000_000_000n), U(1)], A).result).toBeOk(expect.anything());
    expect(call("hamr2-orderbook", "sell", [P(SBTC), Cl.bool(true), U(250000n * 1000000n), U(H(100)), Cl.list([]), Cl.bool(true)], A).result).toBeOk(expect.anything());
    expect(call("hamr2-market", "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    expect(call("hamr2-orderbook", "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    const STXKEY = `${deployer}.hamr2-market`;
    const lp = ro("hamr2-market", "get-lp-balance", [Cl.principal(STXKEY), Cl.principal(A)]) as bigint;
    const h0 = hamr(A);
    expect(call("hamr2-market", "remove-liquidity-stx", [U(lp), U(1), U(1)], A).result).toBeOk(expect.anything());
    expect(call("hamr2-orderbook", "cancel", [P(SBTC), Cl.bool(true), U(1)], A).result).toBeOk(U(H(100)));
    expect(hamr(A) - h0).toBe(H(1100));
  });
});

describe("gift transfer: invite code -> address -> hamr2-withdraw", () => {
  it("resolve-code finds the address; withdraw charges 1% (min 0.1 HAMR) and refuses self", () => {
    mineHamr(A, 1);
    join(B);
    expect(call("mine-referral", "register-code", [Cl.stringAscii("BOB123")], B).result).toBeOk(Cl.stringAscii("BOB123"));
    const to = ro("mine-referral", "resolve-code", [Cl.stringAscii("BOB123")]);
    expect(to).toBe(B);
    expect(ro("mine-referral", "resolve-code", [Cl.stringAscii("NOPE99")])).toBe(null);
    expect(ro("mine-referral", "resolve-code", [Cl.stringAscii("bob123")])).toBe(null); // codes are upper-case
    const q = ro("hamr2-withdraw", "quote", [U(H(100))]);
    expect(q.fee).toBe(H(1));
    expect(ro("hamr2-withdraw", "quote", [U(H(5))]).fee).toBe(10_000_000n); // min 0.1 HAMR
    const b0 = hamr(B), d0 = hamr(deployer);
    expect(call("hamr2-withdraw", "withdraw", [U(H(100)), Cl.principal(to), U(H(1))], A).result).toBeOk(expect.anything());
    expect(hamr(B) - b0).toBe(H(99));
    expect(hamr(deployer) - d0).toBe(H(1));
    expect(call("hamr2-withdraw", "withdraw", [U(H(10)), Cl.principal(A), U(H(1))], A).result).toBeErr(U(603));
    expect(call("hamr2-withdraw", "withdraw", [U(10_000_000n), Cl.principal(B), U(H(1))], A).result).toBeErr(U(602)); // 0.1 HAMR: fee eats it all
  });
});
