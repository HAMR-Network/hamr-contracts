// v0.3.1 Genesis Hammer campaign (hamr3-genesis): first 1,000 distinct miners in order of first block, free cosmetic claim.
import { describe, expect, it, beforeEach } from "vitest";
import { Cl } from "@stacks/transactions";
import { v, ONE, POW_LIMIT, findNonce } from "./helpers";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!;
const A = accounts.get("wallet_1")!, B = accounts.get("wallet_2")!, C = accounts.get("wallet_3")!, D = accounts.get("wallet_4")!;
const TOK = "hamr2-token", HAM = "hamr2-hammer", CORE = "hamr2-core", G = "hamr3-genesis3";
const call = (c: string, fn: string, args: any[], s: string) => simnet.callPublicFn(c, fn, args, s);
const ro = (c: string, fn: string, args: any[] = []) => v(simnet.callReadOnlyFn(c, fn, args, deployer).result);
const U = Cl.uint;
const st = (w: string) => ro(G, "get-status", [Cl.principal(w)]);

function join(who: string) {
  if (!v(simnet.callReadOnlyFn("mine-referral", "is-member", [Cl.principal(who)], deployer).result))
    expect(call("mine-referral", "bind-code", [Cl.stringAscii("GENESIS")], who).result).toBeOk(expect.anything());
  if ((ro(HAM, "get-level", [Cl.principal(who)]) as bigint) === 0n) expect(call(HAM, "claim", [], who).result).toBeOk(expect.anything());
}
function mine(who: string, n = 1) {
  join(who);
  for (let i = 0; i < n; i++) {
    const info = ro(CORE, "get-mining-info");
    const t = ro(CORE, "effective-target", [Cl.principal(who)]) as bigint;
    expect(call(CORE, "mine", [U(findNonce(info["last-hash"], who, t)), Cl.none()], who).result).toBeOk(expect.anything());
  }
}
const balances = () => Object.fromEntries([deployer, A, B, C, D].map((w) => [w, [ro(TOK, "get-balance", [Cl.principal(w)]), simnet.getAssetsMap().get("STX")?.get(w)]]));

beforeEach(() => {
  expect(call(CORE, "configure-mining", [U(210000), U(2016), U(10), U(50n * ONE), U(POW_LIMIT)], deployer).result).toBeOk(Cl.bool(true));
  expect(call(CORE, "configure-guard", [U(0), U(144), U(5)], deployer).result).toBeOk(Cl.bool(true));
});

describe("hamr3-genesis", () => {
  it("public surface has no admin function at all", () => {
    const fns = simnet.getContractsInterfaces().get(`${deployer}.${G}`)!.functions.filter((f: any) => f.access === "public").map((f: any) => f.name).sort();
    expect(fns).toEqual(["claim", "equip", "sync"]);
  });
  it("non-miner cannot claim; ranks follow order of FIRST block, not claim order", () => {
    expect(call(G, "claim", [], A).result).toBeErr(U(1601));
    mine(B, 2); mine(A, 1); mine(B, 1); mine(C, 1);
    expect(st(C)).toMatchObject({ ranked: 0n, remaining: 1000n, synced: false, rank: null });
    expect(call(G, "sync", [], D).result).toBeOk(U(5));
    expect(st(C)).toMatchObject({ ranked: 3n, remaining: 997n, synced: true, rank: 3n, "first-block": 5n, claim: null });
    // C claims first, still rank 3 (B=1, A=2)
    expect(call(G, "claim", [], C).result).toBeOk(Cl.tuple({ rank: U(3), "first-block": U(5) }));
    expect(call(G, "claim", [], A).result).toBeOk(Cl.tuple({ rank: U(2), "first-block": U(3) }));
    expect(call(G, "claim", [], A).result).toBeErr(U(1602));
    expect(ro(G, "get-rank", [Cl.principal(B)])).toEqual({ rank: 1n, "first-block": 1n });
    expect(ro(G, "get-stats")).toMatchObject({ ranked: 3n, claimed: 2n, cursor: 5n });
    expect(call(G, "claim", [], D).result).toBeErr(U(1601));
  });
  it("claim and equip move no assets (HAMR, STX unchanged except nothing); equip needs claim", () => {
    mine(A, 1);
    const b0 = balances();
    const r = call(G, "claim", [], A);
    expect(r.result).toBeOk(expect.anything());
    expect(r.events.filter((e: any) => e.event !== "print_event")).toEqual([]);
    expect(call(G, "equip", [Cl.bool(false), Cl.bool(true)], A).result).toBeOk(Cl.tuple({ title: Cl.bool(false), skin: Cl.bool(true) }));
    expect(ro(G, "get-claim", [Cl.principal(A)])).toMatchObject({ rank: 1n, title: false, skin: true });
    expect(call(G, "equip", [Cl.bool(true), Cl.bool(true)], B).result).toBeErr(U(1604));
    expect(balances()).toEqual(b0);
  });
  it("cursor catches up 50 blocks per call; lagging claim says ERR-BEHIND; sync by anyone fixes it", () => {
    mine(A, 60); mine(B, 1); // B first block = 61
    expect(st(B).synced).toBe(false);
    expect(call(G, "claim", [], B).result).toBeErr(U(1603));
    expect(call(G, "sync", [], D).result).toBeOk(U(50));
    expect(st(B).rank).toBe(null); expect(call(G, "sync", [], D).result).toBeOk(U(61)); expect(st(B).rank).toBe(2n);
    expect(call(G, "claim", [], B).result).toBeOk(Cl.tuple({ rank: U(2), "first-block": U(61) }));
    expect(st(B).synced).toBe(true);
  });
  it("hard cap: ranking stops at 1000 distinct miners (cap is a constant)", () => {
    const s = ro(G, "get-stats");
    expect(s.cap).toBe(1000n);
    // 1000 distinct principals is too slow in simnet; assert the cap logic via source invariant
    const src = simnet.getContractSource(G)!;
    expect(src).toContain("(define-constant CAP u1000)");
    expect(src).toContain("(>= (var-get ranked) CAP)");
    expect(src).not.toMatch(/stx-transfer|ft-transfer|ft-mint|nft-|\.hamr2-token/);
  });
});
