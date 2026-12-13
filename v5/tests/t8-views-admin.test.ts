// Additions after the App review: per-address read-only views (my ore orders / open ore, my hammer listings / bids,
// pool member list), node reward-asset seal, malicious owner-registered token, and the mainnet timelock reference.
import { describe, expect, it, afterAll } from "vitest";
import { Cl } from "@stacks/transactions";
import { v } from "./helpers";
import { deployer, A, B, C, D, E, F, X, TOK, HAM, CORE, ORE, NODE, OMK, MKT, U, P, H, CP, call, ro, bal, ore, ok, errOf, contract,
  drop, player, member, mine, advance, buyNew, saveCache, saveTouched } from "./lib";

afterAll(() => { saveCache(); saveTouched("t8"); });
const T = Cl.bool, TOKP = CP(TOK), EVIL = CP("evil-token");
function world() { ok(drop([[A, H(20000)], [B, H(5000)], [C, H(5000)], [D, H(500)], [E, H(100)]])); for (const w of [A, B, C, D, E]) member(w); }
const open = (w: string) => ro(OMK, "get-open", [P(w)]) as any;

describe("ore market per-maker views", () => {
  it("get-open always equals what the maker has locked; get-my-orders lists every order id (none once closed)", () => {
    world(); player(A, 0n, 5);
    const hs: bigint[] = [];
    for (let i = 0; i < 60 && ore(A).iron < 6n; i++) { hs.push(mine(A).height); advance(1); if (hs.length >= 10) { ok(call(CORE, "settle-drops", [Cl.list(hs.map(U))], E)); hs.length = 0; } }
    if (hs.length) ok(call(CORE, "settle-drops", [Cl.list(hs.map(U))], E));
    const s1 = ok(call(OMK, "place-sell", [U(1), U(4), U(H(2))], A)) as bigint;
    const s2 = ok(call(OMK, "place-sell", [U(1), U(2), U(H(3))], A)) as bigint;
    expect(open(A).iron).toBe(6n);
    expect(open(A).iron).toBe(ro(ORE, "balance-of", [P(contract(OMK)), U(1)]));
    ok(call(OMK, "fill", [U(s1), U(3), U(H(2))], B));
    expect(open(A).iron).toBe(3n);
    ok(call(OMK, "cancel", [U(s2)], A));
    expect(open(A).iron).toBe(1n);
    const b1 = ok(call(OMK, "place-buy", [U(1), U(5), U(H(1))], C)) as bigint;
    const esc = H(5) + H(5) / 100n;
    expect(open(C).hamr).toBe(esc);
    ok(call(OMK, "fill", [U(b1), U(2), U(H(1))], B));                                    // B got iron from s1
    expect(open(C).hamr).toBe((ro(OMK, "get-order", [U(b1)]) as any).escrow);
    ok(call(OMK, "fill", [U(b1), U(1), U(H(1))], B));
    ok(call(OMK, "cancel", [U(b1)], C));
    expect(open(C).hamr).toBe(0n);
    ok(call(OMK, "fill", [U(s1), U(1), U(H(2))], B));                                    // last unit: order closes
    expect(open(A).iron).toBe(0n);
    const mine1 = ro(OMK, "get-my-orders", [P(A), U(0)]) as any;
    expect(mine1.count).toBe(2n);
    expect(mine1.rows.map((r: any) => r.id)).toEqual([s1, s2]);
    expect(mine1.rows.every((r: any) => r.order === null)).toBe(true);                // both closed
    // paging
    for (let i = 0; i < 22; i++) ok(call(OMK, "place-buy", [U(2), U(1), U(1)], C));
    const p0 = ro(OMK, "get-my-orders", [P(C), U(0)]) as any, p1 = ro(OMK, "get-my-orders", [P(C), U(20)]) as any;
    expect(p0.count).toBe(23n); expect(p0.rows.length).toBe(20); expect(p1.rows.length).toBe(3);
    expect(open(C).hamr).toBe(22n);                                                     // 1 unit each, 1% fee rounds to 0
  });
});

describe("hammer per-address views", () => {
  it("get-my-listings = owned hammers that are listed; get-my-bids pages the buyer's bids", () => {
    world();
    const a1 = ok(call(HAM, "claim", [], A)) as bigint, a2 = buyNew(A), a3 = buyNew(A);
    ok(call(HAM, "list-hammer", [U(a2), U(H(10)), T(false)], A));
    ok(call(HAM, "list-hammer", [U(a3), U(H(10)), T(false)], A));
    expect(ro(HAM, "get-my-listings", [P(A)])).toEqual([a2, a3]);
    ok(call(HAM, "cancel-listing", [U(a2)], A));
    ok(call(HAM, "buy-listed", [U(a3), U(H(10)), T(false)], B));
    expect(ro(HAM, "get-my-listings", [P(A)])).toEqual([]);
    const b1 = ok(call(HAM, "place-bid", [U(1), U(0), U(0), U(H(5))], C)) as bigint;
    const b2 = ok(call(HAM, "place-bid", [U(2), U(0), U(0), U(H(5))], C)) as bigint;
    ok(call(HAM, "fill-bid", [U(b1), U(a1), U(H(5))], A));
    const mb = ro(HAM, "get-my-bids", [P(C), U(0)]) as any;
    expect(mb.count).toBe(2n);
    expect(mb.rows.map((r: any) => r.id)).toEqual([b1, b2]);
    expect(mb.rows[0].bid).toBeNull(); expect(mb.rows[1].bid.price).toBe(H(5));
  });
});

describe("node: pool member list, reward-asset seal, malicious asset", () => {
  it("get-pool-members: each address once, active flag follows leave / switch", () => {
    world();
    ok(call(NODE, "create-pool", [U(H(4000)), Cl.stringUtf8("P"), U(0), Cl.stringUtf8("")], B));
    for (const w of [A, D, E]) ok(call(NODE, "join-pool", [P(B), U(H(2))], w));
    ok(call(NODE, "leave-pool", [], D));
    ok(call(NODE, "join-pool", [P(B), U(H(2))], D));                                      // rejoin: no duplicate
    ok(call(NODE, "create-pool", [U(H(4000)), Cl.stringUtf8("Q"), U(0), Cl.stringUtf8("")], C));
    ok(call(NODE, "join-pool", [P(C), U(H(2))], E));                                      // E switches to C
    const m = ro(NODE, "get-pool-members", [P(B), U(0)]) as any;
    expect(m.count).toBe(4n);
    expect(m.rows.map((r: any) => [r.who, r.active])).toEqual([[B, true], [A, true], [D, true], [E, false]]);
    expect(m.members).toBe(3n);
  });
  it("seal-assets: owner only, one-way; afterwards no token can be registered (so no new market pair either)", () => {
    expect(errOf(call(NODE, "seal-assets", [], A))).toBe(1700);
    ok(call(NODE, "seal-assets", [], deployer));
    expect(ro(NODE, "is-assets-sealed")).toBe(true);
    expect(errOf(call(NODE, "add-reward-asset", [CP("mock-sbtc"), Cl.stringAscii("sBTC")], deployer))).toBe(1722);
    expect(errOf(call(MKT, "add-pair", [CP("mock-sbtc"), Cl.stringAscii("sBTC")], deployer))).toBe(410);
  });
  it("a malicious owner-registered token: can't pull HAMR out of the node (as-contract allowance), but can hit its own depositor", () => {
    world();
    ok(call(NODE, "stake", [U(H(4000))], B));
    ok(call(NODE, "add-reward", [TOKP, U(H(10))], C));                                    // node now holds HAMR rewards
    ok(call(NODE, "add-reward-asset", [EVIL, Cl.stringAscii("EVIL")], deployer));
    ok(call("evil-token", "mint", [U(H(100)), P(A)], A));
    const a0 = bal(A), x0 = bal(X);
    ok(call(NODE, "add-reward", [EVIL, U(H(10))], A));                                    // depositor signs -> evil takes 1 HAMR from A
    expect(a0 - bal(A)).toBe(H(1)); expect(bal(X) - x0).toBe(H(1));
    const nodeHamr = bal(contract(NODE));
    const r = call(NODE, "claim", [EVIL], B);                                             // inside as-contract? only EVIL may leave
    expect(r.result.type).toBe("err");
    expect(bal(contract(NODE))).toBe(nodeHamr);                                           // node HAMR untouched
    expect(bal(X) - x0).toBe(H(1));
    ok(call(NODE, "claim", [TOKP], B));                                                   // honest assets still claim fine
  });
});

describe("mainnet admin pattern (reference contract)", () => {
  it("propose -> visible for DELAY burn blocks -> anyone executes; owner can cancel; nothing early", () => {
    const TL = "timelock-example";
    expect(errOf(call(TL, "propose", [P(A), U(150)], A))).toBe(1);
    expect(errOf(call(TL, "propose", [P(A), U(301)], deployer))).toBe(4);
    ok(call(TL, "propose", [P(A), U(150)], deployer));
    expect(errOf(call(TL, "execute", [], E))).toBe(3);
    ok(call(TL, "cancel", [], deployer));
    expect(errOf(call(TL, "execute", [], E))).toBe(2);
    ok(call(TL, "propose", [P(A), U(150)], deployer));
    (simnet as any).mineEmptyBurnBlocks ? (simnet as any).mineEmptyBurnBlocks(1010) : advance(1010);
    ok(call(TL, "execute", [], E));
    const g = ro(TL, "get-admin") as any;
    expect(g["dev-wallet"]).toBe(A); expect(g["fee-bps"]).toBe(150n);
  });
});
