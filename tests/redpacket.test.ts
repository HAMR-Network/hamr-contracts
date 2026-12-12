// hamr2-redpacket: escrow, lucky/equal shares, one claim per address, expiry refund to sender only, pause, relay/re-roll guard.
import { describe, expect, it, beforeEach } from "vitest";
import { Cl } from "@stacks/transactions";
import { tx } from "@stacks/clarinet-sdk";
import { v, ONE, POW_LIMIT, findNonce } from "./helpers";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!; // owner
const A = accounts.get("wallet_1")!;
const B = accounts.get("wallet_2")!;
const C = accounts.get("wallet_3")!;
const D = accounts.get("wallet_4")!;
const TOK = "hamr2-token", HAM = "hamr2-hammer", CORE = "hamr2-core", RP = "hamr2-redpacket";
const RPP = `${deployer}.${RP}`;
const U = Cl.uint;
const MIN = 1_000_000n; // 0.01 HAMR
const call = (c: string, fn: string, args: any[], s: string) => simnet.callPublicFn(c, fn, args, s);
const ro = (c: string, fn: string, args: any[] = []) => v(simnet.callReadOnlyFn(c, fn, args, deployer).result);
const hamr = (w: string) => ro(TOK, "get-balance", [Cl.principal(w)]) as bigint;
const create = (who: string, total: bigint, count: number, random: boolean) => call(RP, "create", [U(total), U(count), Cl.bool(random)], who);
const claim = (who: string, id: number | bigint) => call(RP, "claim", [U(id)], who);
const refund = (who: string, id: number | bigint) => call(RP, "refund", [U(id)], who);
const pkt = (id: number | bigint) => ro(RP, "get-packet", [U(id)]);
const errOf = (r: any) => (r.result.type === "err" ? Number(v(r.result)) : null);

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
  const got = [] as bigint[];
  for (let i = 0; i < n; i++) got.push(mineBlock(who));
  simnet.mineEmptyBlocks(10);
  for (const id of got) expect(call(CORE, "claim-cart", [U(id)], who).result).toBeOk(expect.anything());
}
// contract holds exactly the sum of all open packets' `left`
function checkInvariant() {
  const last = Number(ro(RP, "get-last-id"));
  let s = 0n;
  for (let i = 1; i <= last; i++) s += pkt(i).left;
  expect(hamr(RPP)).toBe(s);
}
// fresh standard principals (no STX needed to claim in simnet)
const { getAddressFromPrivateKey, makeRandomPrivKey } = await import("@stacks/transactions");
const freshAddr = () => getAddressFromPrivateKey(makeRandomPrivKey(), "testnet");

beforeEach(() => {
  expect(call(CORE, "configure-mining", [U(210000), U(2016), U(10), U(50n * ONE), U(POW_LIMIT)], deployer).result).toBeOk(Cl.bool(true));
  expect(call(CORE, "configure-guard", [U(0), U(144), U(5)], deployer).result).toBeOk(Cl.bool(true));
});

describe("hamr2-redpacket", () => {
  it("exposes only create / claim / refund plus owner pause (no escrow access, no fee)", () => {
    const pub = simnet.getContractsInterfaces().get(RPP)!.functions.filter((f: any) => f.access === "public").map((f: any) => f.name).sort();
    expect(pub).toEqual(["claim", "create", "refund", "set-paused"]);
    const cfg = ro(RP, "get-config");
    expect(cfg["min-share"]).toBe(MIN); expect(cfg["max-count"]).toBe(100n); expect(cfg.ttl).toBe(86400n);
  });

  it("create moves exactly the total from the sender into escrow; validates count and total", () => {
    giveHamr(A, 3);
    const a0 = hamr(A);
    expect(errOf(create(A, MIN * 3n - 1n, 3, true))).toBe(903);          // < 0.01 per share
    expect(errOf(create(A, 10n * ONE, 0, true))).toBe(902);
    expect(errOf(create(A, 10n * ONE, 101, true))).toBe(902);
    expect(errOf(create(A, 100_001n * ONE, 1, true))).toBe(904);
    expect(errOf(create(A, a0 + 1n, 1, false))).toBe(1);                  // not enough HAMR (token err u1)
    expect(hamr(A)).toBe(a0);
    const r = create(A, 10n * ONE, 5, true);
    expect(r.result).toBeOk(U(1));
    expect(hamr(A)).toBe(a0 - 10n * ONE);
    expect(hamr(RPP)).toBe(10n * ONE);
    const p = pkt(1);
    expect(p.sender).toBe(A); expect(p.left).toBe(10n * ONE); expect(p["left-count"]).toBe(5n); expect(p.random).toBe(true);
    expect(p.expires - p.created).toBe(86400n);
    checkInvariant();
  });

  it("equal packet: same share for everyone, last share takes the rounding rest, escrow ends at 0", () => {
    giveHamr(A, 1);
    const total = 1n * ONE; // 1 HAMR / 3 = 0.33333333 x2 + 0.33333334
    expect(create(A, total, 3, false).result).toBeOk(U(1));
    const b0 = hamr(B), c0 = hamr(C), d0 = hamr(D);
    expect(claim(B, 1).result).toBeOk(U(33333333));
    expect(claim(C, 1).result).toBeOk(U(33333333));
    expect(claim(D, 1).result).toBeOk(U(33333334));
    expect(hamr(B) - b0 + hamr(C) - c0 + hamr(D) - d0).toBe(total);
    expect(hamr(RPP)).toBe(0n);
    expect(errOf(claim(A, 1))).toBe(907); // empty
    const rows = ro(RP, "get-claims", [Cl.list([0, 1, 2, 3].map((n) => Cl.tuple({ id: U(1), n: U(n) })))]);
    expect(rows.slice(0, 3).map((x: any) => x.who)).toEqual([B, C, D]);
    expect(rows[3]).toBe(null);
  });

  it("one claim per address per packet; the sender may grab their own packet too", () => {
    giveHamr(A, 1);
    create(A, 2n * ONE, 4, true);
    expect(claim(B, 1).result.type).toBe("ok");
    expect(errOf(claim(B, 1))).toBe(908);
    expect(claim(A, 1).result.type).toBe("ok");
    expect(ro(RP, "get-claimed", [U(1), Cl.principal(B)])).toBeGreaterThan(0n);
    expect(ro(RP, "get-claimed", [U(1), Cl.principal(C)])).toBe(null);
    expect(errOf(claim(B, 99))).toBe(905);
    checkInvariant();
  });

  it("lucky draw with 100 shares: every share >= 0.01 HAMR, shares add up exactly, amounts vary", () => {
    giveHamr(A, 1);
    const total = 5n * ONE;
    expect(create(A, total, 100, true).result).toBeOk(U(1));
    const got: bigint[] = [];
    for (let i = 0; i < 100; i++) { const r = claim(freshAddr(), 1); expect(r.result.type).toBe("ok"); got.push(v(r.result)); }
    expect(got.every((x) => x >= MIN)).toBe(true);
    expect(got.reduce((a, b) => a + b, 0n)).toBe(total);
    expect(new Set(got.map(String)).size).toBeGreaterThan(10);
    expect(pkt(1)["left-count"]).toBe(0n); expect(pkt(1).left).toBe(0n);
    expect(errOf(claim(freshAddr(), 1))).toBe(907);
    expect(hamr(RPP)).toBe(0n);
  });

  it("minimum packet: n shares of exactly 0.01 HAMR each (random and equal)", () => {
    giveHamr(A, 1);
    create(A, MIN * 7n, 7, true); create(A, MIN * 7n, 7, false);
    for (const id of [1, 2]) for (let i = 0; i < 7; i++) expect(claim(freshAddr(), id).result).toBeOk(U(MIN));
    checkInvariant();
  });

  it("expiry: no claims after 24 h; refund only after expiry, by anyone, ALWAYS to the sender; only once", () => {
    giveHamr(A, 1);
    create(A, 3n * ONE, 3, true);
    const r1 = claim(B, 1); const got = v(r1.result) as bigint;
    expect(errOf(refund(A, 1))).toBe(909);         // not expired yet
    expect(errOf(refund(C, 1))).toBe(909);
    simnet.mineEmptyBlocks(150);                   // simnet: ~600 s per block -> > 86,400 s
    expect(errOf(claim(C, 1))).toBe(906);          // expired
    const a0 = hamr(A), c0 = hamr(C), dev0 = hamr(deployer);
    expect(refund(C, 1).result).toBeOk(U(3n * ONE - got)); // C triggers, A receives
    expect(hamr(A) - a0).toBe(3n * ONE - got);
    expect(hamr(C)).toBe(c0);
    expect(hamr(deployer)).toBe(dev0);
    expect(errOf(refund(A, 1))).toBe(910);         // nothing left
    expect(pkt(1).refunded).toBe(3n * ONE - got);
    expect(hamr(RPP)).toBe(0n);
    checkInvariant();
  });

  it("fully claimed packet has nothing to refund", () => {
    giveHamr(A, 1);
    create(A, ONE, 1, false); claim(B, 1);
    simnet.mineEmptyBlocks(150);
    expect(errOf(refund(A, 1))).toBe(910);
  });

  it("owner can only pause NEW packets; claims and refunds keep working; owner gets nothing from escrow", () => {
    giveHamr(A, 1);
    create(A, 2n * ONE, 2, false);
    expect(errOf(call(RP, "set-paused", [Cl.bool(true)], A))).toBe(900);
    expect(call(RP, "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    expect(errOf(create(A, ONE, 1, false))).toBe(901);
    const dev0 = hamr(deployer);
    expect(claim(deployer, 1).result).toBeOk(U(ONE)); // owner is just another claimer (one share)
    expect(errOf(claim(deployer, 1))).toBe(908);
    simnet.mineEmptyBlocks(150);
    const a0 = hamr(A);
    expect(refund(deployer, 1).result).toBeOk(U(ONE)); // owner triggers -> sender A gets it
    expect(hamr(A) - a0).toBe(ONE);
    expect(hamr(deployer) - dev0).toBe(ONE);
    expect(call(RP, "set-paused", [Cl.bool(false)], deployer).result).toBeOk(Cl.bool(true));
    expect(create(A, MIN, 1, false).result.type).toBe("ok");
    checkInvariant();
  });

  it("contract relays can't claim (blocks re-roll-by-revert) and can't phish the owner's pause", () => {
    giveHamr(A, 1);
    create(A, 5n * ONE, 5, true);
    expect(errOf(call("rp-relay", "claim-or-revert", [U(1), U(1)], B))).toBe(911);
    expect(errOf(call("rp-relay", "phish-pause", [], deployer))).toBe(900);
    expect(pkt(1)["left-count"]).toBe(5n);
  });

  it("concurrent claims of the last share: the first one wins, the second gets 'empty' and pays nothing", () => {
    giveHamr(A, 1);
    create(A, ONE, 2, true);
    claim(B, 1);
    const res = simnet.mineBlock([tx.callPublicFn(RP, "claim", [U(1)], C), tx.callPublicFn(RP, "claim", [U(1)], D)]);
    const r0: any = res[0], r1: any = res[1];
    expect(r0.status).toBe("success"); expect(r0.execution.result.type).toBe("ok");
    expect(r1.status).toBe("included_failure"); expect(errOf(r1.execution)).toBe(907); // second one in the same block: "empty"
    expect(hamr(RPP)).toBe(0n);
  });

  it("random fuzz: 30 packets, random sizes and claimers, invariant holds after every step", () => {
    giveHamr(A, 4);
    let seed = 7;
    const rnd = (n: number) => { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed % n; };
    const opened: { id: number; count: number }[] = [];
    for (let k = 0; k < 30; k++) {
      const count = 1 + rnd(20), total = MIN * BigInt(count) + BigInt(rnd(300_000_000));
      const r = create(A, total, count, rnd(2) === 1);
      expect(r.result.type).toBe("ok");
      opened.push({ id: Number(v(r.result)), count });
      const claimers = rnd(count + 3);
      let sum = 0n;
      for (let i = 0; i < claimers; i++) { const c = claim(freshAddr(), k + 1); if (c.result.type === "ok") { expect(v(c.result) >= MIN).toBe(true); sum += v(c.result); } }
      const p = pkt(k + 1);
      expect(p.left + sum).toBe(total);
      expect(p.left >= MIN * p["left-count"]).toBe(true);
      checkInvariant();
    }
  });
});
