// hamr7-hammer: import / seal (incl. the legacy fix), claim, buy, upgrade, repair, forge, Lv6 rejects, equip,
// listings, bids, skins, hooks, admin
import { describe, expect, it, afterAll } from "vitest";
import { Cl } from "@stacks/transactions";
import { v } from "./helpers";
import { deployer, A, B, C, D, E, F, G, TOK, HAM, CORE, ORE, BURNER, ATK, U, P, H, call, ro, bal, ore, ok, errOf, contract, drop,
  player, member, mine, advance, buyNew, makeLv, saveCache, saveTouched, stx } from "./lib";

afterAll(() => { saveCache(); saveTouched("t3"); });
const T = Cl.bool;
function world() { ok(drop([[A, H(20000)], [B, H(5000)], [C, H(12000)], [D, H(500)]])); for (const w of [A, B, C, D, E]) member(w); }
// mine with A (Lv5) until `who` holds at least the ore asked (A mines; ore then moved to `who`)
function farmOre(need: { iron?: number; gold?: number; crystal?: number }, who: string) {
  const hs: bigint[] = [];
  const enough = () => { const o = ore(A); return o.iron >= BigInt(need.iron ?? 0) && o.gold >= BigInt(need.gold ?? 0) && o.crystal >= BigInt(need.crystal ?? 0); };
  for (let i = 0; i < 400 && !enough(); i++) { hs.push(mine(A).height); advance(1); if (hs.length >= 10) { ok(call(CORE, "settle-drops", [Cl.list(hs.map(U))], E)); hs.length = 0; } }
  if (hs.length) ok(call(CORE, "settle-drops", [Cl.list(hs.map(U))], E));
  expect(enough()).toBe(true);
  if (who !== A) for (const [k, n] of [[1, need.iron], [2, need.gold], [3, need.crystal]] as [number, number | undefined][])
    if (n) ok(call(ORE, "transfer", [U(k), U(n), P(A), P(who)], A));
}

describe("import from hamr5 / hamr2 and the seal", () => {
  it("import-old / import-many copy hamr5 hammers once, within snapshot ids; seal closes both import paths", () => {
    world();
    ok(call("hamr5-token", "airdrop", [Cl.list([Cl.tuple({ to: P(B), amount: U(H(500)) })])], deployer));
    ok(call("hamr5-hammer", "claim", [], B));
    const b2 = ok(call("hamr5-hammer", "buy-hammer", [U(H(30))], B)).id;
    ok(call("hamr5-hammer", "upgrade-with-hamr", [U(b2), U(H(100))], B));
    ok(call("hamr2-hammer", "claim", [], C));                                         // C: hamr2 only
    expect(errOf(call(HAM, "claim", [], B))).toBe(1806);
    expect(ok(call(HAM, "import-many", [Cl.list([U(1), U(2), U(77)])], E))).toBe(2n);
    expect(errOf(call(HAM, "import-old", [U(1)], E))).toBe(1818);
    expect(errOf(call(HAM, "import-old", [U(0)], E))).toBe(1818);
    expect(errOf(call(HAM, "import-old", [U(44)], E))).toBe(1818);                      // above IMPORT-MAX-ID
    expect((ro(HAM, "get-hammers", [P(B)]) as any[]).map((h) => h.level).sort()).toEqual([1n, 2n]);
    expect(ro(HAM, "can-legacy", [P(C)])).toBe(true);
    expect(errOf(call(HAM, "seal-import", [], A))).toBe(1800);
    ok(call(HAM, "seal-import", [], deployer));
    ok(call("hamr5-hammer", "claim", [], D));                                          // a hamr5 hammer created after the seal
    expect(errOf(call(HAM, "import-old", [U(3)], E))).toBe(1825);
    // FIX (security review): the hamr2 legacy path is closed by the seal too
    expect(ro(HAM, "can-legacy", [P(C)])).toBe(false);
    expect(errOf(call(HAM, "import-legacy", [P(C)], E))).toBe(1818);
    expect(ro(HAM, "get-level", [P(C)])).toBe(0n);
    ok(call(HAM, "claim", [], C));                                                     // a hamr2-only player gets the normal free Lv1
    expect(ro(HAM, "get-level", [P(C)])).toBe(1n);
  });
  it("before the fix this was the bypass: a hamr2 hammer bought up with STX there imported at that level (still possible only before seal)", () => {
    world();
    member(F);
    ok(call("hamr2-hammer", "claim", [], F));
    ok(call("hamr2-hammer", "upgrade-with-stx", [U(10_000_000)], F));                  // Lv2 on the old contract for 10 STX
    expect(ro(HAM, "can-legacy", [P(F)])).toBe(true);
    const id = ok(call(HAM, "import-legacy", [P(F)], E));
    expect((ro(HAM, "get-hammer", [U(id)]) as any).level).toBe(2n);                   // Lv2 without paying 100 HAMR here
    expect(errOf(call(HAM, "import-legacy", [P(F)], E))).toBe(1818);                  // once
    ok(call(HAM, "seal-import", [], deployer));
    member(G); ok(call("hamr2-hammer", "claim", [], G));
    expect(errOf(call(HAM, "import-legacy", [P(G)], E))).toBe(1818);                  // after the seal: closed
  });
});

describe("claim / buy / upgrade / transfer", () => {
  it("claim once (member only, not while paused); transfer is disabled (resale only through the market)", () => {
    world();
    expect(errOf(call(HAM, "claim", [], F))).toBe(1807);
    ok(call(HAM, "set-paused", [T(true)], deployer));
    expect(errOf(call(HAM, "claim", [], A))).toBe(1801);
    ok(call(HAM, "set-paused", [T(false)], deployer));
    const id = ok(call(HAM, "claim", [], A));
    expect(errOf(call(HAM, "claim", [], A))).toBe(1806);
    expect(errOf(call(HAM, "transfer", [U(id), P(A), P(B)], A))).toBe(1819);
    expect(ro(HAM, "get-equipped", [P(A)])).toBe(id);
  });
  it("buy-hammer: price guard, 50% burned / 50% dev, 20-hammer cap", () => {
    world();
    expect(errOf(call(HAM, "buy-hammer", [U(H(29))], A))).toBe(1805);
    const burned0 = ro(TOK, "get-total-burned") as bigint, dev0 = bal(deployer);
    const r = ok(call(HAM, "buy-hammer", [U(H(30))], A));
    expect(r.burned).toBe(H(15)); expect(r.dev).toBe(H(15));
    expect((ro(TOK, "get-total-burned") as bigint) - burned0).toBe(H(15));
    expect(bal(deployer) - dev0).toBe(H(15));
    for (let i = 0; i < 19; i++) buyNew(A);
    expect(errOf(call(HAM, "buy-hammer", [U(H(30))], A))).toBe(1808);
    expect(errOf(call(HAM, "buy-hammer", [U(H(30))], F))).toBe(1807);                 // non-member
  });
  it("upgrade-with-hamr / -stx: owner only, price guard, not listed, stops at Lv5 (no way into Lv6)", () => {
    world();
    const id = ok(call(HAM, "claim", [], A)) as bigint;
    expect(errOf(call(HAM, "upgrade-with-hamr", [U(id), U(H(100))], B))).toBe(1803);
    expect(errOf(call(HAM, "upgrade-with-hamr", [U(id), U(H(99))], A))).toBe(1805);
    ok(call(HAM, "list-hammer", [U(id), U(H(10)), T(false)], A));
    expect(errOf(call(HAM, "upgrade-with-hamr", [U(id), U(H(100))], A))).toBe(1812);
    ok(call(HAM, "cancel-listing", [U(id)], A));
    makeLv(A, id, 5);
    expect(errOf(call(HAM, "upgrade-with-hamr", [U(id), U(H(100000))], A))).toBe(1804);
    expect(errOf(call(HAM, "upgrade-with-stx", [U(id), U(1_000_000_000)], A))).toBe(1804);
    const id2 = buyNew(A);
    const s0 = stx(contract(BURNER));
    expect(errOf(call(HAM, "upgrade-with-stx", [U(id2), U(9_999_999)], A))).toBe(1805);
    const r = ok(call(HAM, "upgrade-with-stx", [U(id2), U(10_000_000)], A));
    expect(r.level).toBe(2n); expect(r.buyback).toBe(5_000_000n);
    expect(stx(contract(BURNER)) - s0).toBe(5_000_000n);                               // half to the buyback-burn reserve
    expect((ro(HAM, "get-hammer", [U(id)]) as any).cap).toBe(500n);
  });
});

describe("durability, repair, forging, affixes", () => {
  it("mining wears the equipped hammer; repair: not full, fee guard, with ore needs ore, without ore costs 2x, all burned", () => {
    world();
    const id = ok(call(HAM, "claim", [], A)) as bigint; makeLv(A, id, 5);
    expect(errOf(call(HAM, "repair", [U(id), U(H(1)), T(false)], A))).toBe(1810);     // full
    mine(A); mine(A);
    expect((ro(HAM, "get-hammer", [U(id)]) as any).dur).toBe(498n);
    expect(errOf(call(HAM, "repair", [U(id), U(H(1)), T(false)], B))).toBe(1803);
    const fee = ro(HAM, "repair-fee", [U(id)]) as bigint;
    expect(errOf(call(HAM, "repair", [U(id), U(fee * 2n - 1n), T(false)], A))).toBe(1805);
    // with ore: A may have ore from its own blocks; burn it away first so the recipe can't be paid
    const o = ore(A); for (const [k, n] of [[1, o.iron], [2, o.gold], [3, o.crystal], [4, o.thunder]] as [number, bigint][]) if (n > 0n) ok(call(ORE, "burn", [U(k), U(n)], A));
    expect(errOf(call(HAM, "repair", [U(id), U(fee), T(true)], A))).toBe(1823);
    const burned0 = ro(TOK, "get-total-burned") as bigint;
    const r = ok(call(HAM, "repair", [U(id), U(fee * 2n), T(false)], A));
    expect(r.fee).toBe(fee * 2n); expect(r.dur).toBe(500n);
    expect((ro(TOK, "get-total-burned") as bigint) - burned0).toBe(fee * 2n);
  });
  it("forge: two different same-level hammers (Lv1-4), not listed, recipe ore + fee; affixes revealed next block, fixed", () => {
    world();
    const a = ok(call(HAM, "claim", [], A)) as bigint; makeLv(A, a, 5);                 // A is the ore farmer
    const b1 = ok(call(HAM, "claim", [], B)) as bigint, b2 = buyNew(B), b3 = buyNew(B);
    expect(errOf(call(HAM, "forge", [U(b1), U(b1), U(H(50))], B))).toBe(1811);
    ok(call(HAM, "upgrade-with-hamr", [U(b3), U(H(100))], B));
    expect(errOf(call(HAM, "forge", [U(b1), U(b3), U(H(50))], B))).toBe(1811);          // different levels
    expect(errOf(call(HAM, "forge", [U(b1), U(a), U(H(50))], B))).toBe(1803);           // not B's
    expect(errOf(call(HAM, "forge", [U(b1), U(b2), U(H(49))], B))).toBe(1805);
    expect(errOf(call(HAM, "forge", [U(b1), U(b2), U(H(50))], B))).toBe(1823);          // no ore
    ok(call(HAM, "list-hammer", [U(b2), U(H(10)), T(false)], B));
    expect(errOf(call(HAM, "forge", [U(b1), U(b2), U(H(50))], B))).toBe(1812);
    ok(call(HAM, "cancel-listing", [U(b2)], B));
    farmOre({ iron: 3 }, B);
    const live0 = (ro(HAM, "get-config") as any).live as bigint;
    const r = ok(call(HAM, "forge", [U(b1), U(b2), U(H(50))], B));
    expect(r.level).toBe(2n);
    expect(ore(B).iron).toBe(0n);
    expect((ro(HAM, "get-config") as any).live).toBe(live0 - 1n);                       // 2 burned, 1 minted
    expect(ro(HAM, "get-owner", [U(b1)])).toBeNull();
    expect((ro(HAM, "get-affixes", [U(r.id)]) as any).pending).toBe(true);             // not known in the forging block
    advance(1);
    const af = ro(HAM, "get-affixes", [U(r.id)]) as any;
    expect(af.pending).toBe(false); expect(af.n >= 1n && af.n <= 2n).toBe(true);
    advance(5);
    expect(ro(HAM, "get-affixes", [U(r.id)])).toEqual(af);                              // never re-rolls
    // Lv5 pairs can't be forged (Lv6 only by fusion)
    const c1 = ok(call(HAM, "claim", [], C)) as bigint, c2 = buyNew(C);
    makeLv(C, c1, 5); makeLv(C, c2, 5);
    expect(errOf(call(HAM, "forge", [U(c1), U(c2), U(H(10000))], C))).toBe(1811);
  });
  it("fuse-lv6 rejects: wrong count, non-Lv5, listed, fee guard, no thunder ore, durability < 50%, pause", () => {
    world(); ok(drop([[F, H(20000)]])); member(F);
    const ids = [ok(call(HAM, "claim", [], F)) as bigint, buyNew(F), buyNew(F)];
    expect(errOf(call(HAM, "fuse-lv6", [Cl.list(ids.slice(0, 2).map(U)), U(H(3000))], F))).toBe(1822);
    expect(errOf(call(HAM, "fuse-lv6", [Cl.list(ids.map(U)), U(H(3000))], F))).toBe(1822);   // Lv1s
    for (const i of ids) makeLv(F, i, 5);
    expect(errOf(call(HAM, "fuse-lv6", [Cl.list(ids.map(U)), U(H(2999))], F))).toBe(1805);
    expect(errOf(call(HAM, "fuse-lv6", [Cl.list(ids.map(U)), U(H(3000))], F))).toBe(1823);   // no thunder
    expect(errOf(call(HAM, "fuse-lv6", [Cl.list([ids[0], ids[0], ids[1]].map(U)), U(H(3000))], F))).toBe(1803); // duplicate id
    ok(call(HAM, "list-hammer", [U(ids[2]), U(H(10)), T(false)], F));
    expect(errOf(call(HAM, "fuse-lv6", [Cl.list(ids.map(U)), U(H(3000))], F))).toBe(1812);
    ok(call(HAM, "cancel-listing", [U(ids[2])], F));
    ok(call(HAM, "set-paused", [T(true)], deployer));
    expect(errOf(call(HAM, "fuse-lv6", [Cl.list(ids.map(U)), U(H(3000))], F))).toBe(1801);
    ok(call(HAM, "set-paused", [T(false)], deployer));
    expect(ro(HAM, "holds-own-lv6", [P(F)])).toBe(false);
    expect((ro(HAM, "get-lv6-info") as any).cap).toBe(210n);
  });
  it("equip: only own hammers", () => {
    world();
    const a = ok(call(HAM, "claim", [], A)) as bigint, b = ok(call(HAM, "claim", [], B)) as bigint, a2 = buyNew(A);
    expect(errOf(call(HAM, "equip", [U(b)], A))).toBe(1803);
    ok(call(HAM, "equip", [U(a2)], A));
    expect(ro(HAM, "get-equipped", [P(A)])).toBe(a2);
    expect(errOf(call(HAM, "on-mine", [P(A), U(1)], A))).toBe(1800);
  });
});

describe("resale listings and hammer bids", () => {
  it("list / cancel / buy: owner only, price > 0, no self-buy, price & currency guard, member buyer, 5% burned, affixes move", () => {
    world();
    const id = ok(call(HAM, "claim", [], A)) as bigint;
    expect(errOf(call(HAM, "list-hammer", [U(id), U(H(10)), T(false)], B))).toBe(1803);
    expect(errOf(call(HAM, "list-hammer", [U(id), U(0), T(false)], A))).toBe(1815);
    ok(call(HAM, "list-hammer", [U(id), U(H(40)), T(false)], A));
    expect(errOf(call(HAM, "cancel-listing", [U(id)], B))).toBe(1803);
    expect(errOf(call(HAM, "cancel-listing", [U(999)], A))).toBe(1813);
    expect(errOf(call(HAM, "buy-listed", [U(id), U(H(40)), T(false)], A))).toBe(1814);
    expect(errOf(call(HAM, "buy-listed", [U(id), U(H(39)), T(false)], B))).toBe(1805);   // price changed under the buyer
    expect(errOf(call(HAM, "buy-listed", [U(id), U(H(40)), T(true)], B))).toBe(1805);    // currency changed
    expect(errOf(call(HAM, "buy-listed", [U(id), U(H(40)), T(false)], F))).toBe(1807);   // non-member
    ok(call(HAM, "set-paused", [T(true)], deployer));
    expect(errOf(call(HAM, "buy-listed", [U(id), U(H(40)), T(false)], B))).toBe(1801);
    ok(call(HAM, "cancel-listing", [U(id)], A));                                        // cancel works while paused
    ok(call(HAM, "set-paused", [T(false)], deployer));
    expect(errOf(call(HAM, "buy-listed", [U(id), U(H(40)), T(false)], B))).toBe(1813);
    ok(call(HAM, "list-hammer", [U(id), U(H(40)), T(false)], A));
    const a0 = bal(A), burned0 = ro(TOK, "get-total-burned") as bigint;
    const r = ok(call(HAM, "buy-listed", [U(id), U(H(40)), T(false)], B));
    expect(r.fee).toBe(H(2)); expect(bal(A) - a0).toBe(H(38));
    expect((ro(TOK, "get-total-burned") as bigint) - burned0).toBe(H(2));
    expect(ro(HAM, "get-owner", [U(id)])).toBe(B);
    expect(ro(HAM, "get-equipped", [P(A)])).toBeNull();                                // seller's equip cleared
    expect(errOf(call(HAM, "buy-listed", [U(id), U(H(40)), T(false)], C))).toBe(1813);  // listing gone
    // STX listing: 5% to the buyback reserve, rest to the seller
    ok(call(HAM, "list-hammer", [U(id), U(10_000_000), T(true)], B));
    const s0 = stx(B), r0 = stx(contract(BURNER));
    ok(call(HAM, "buy-listed", [U(id), U(10_000_000), T(true)], C));
    expect(stx(B) - s0).toBe(9_500_000n); expect(stx(contract(BURNER)) - r0).toBe(500_000n);
  });
  it("bids: params, escrow, cancel (only buyer, never paused, full refund), fill matching only, no self-fill, no listed, guards", () => {
    world();
    const a = ok(call(HAM, "claim", [], A)) as bigint, c = ok(call(HAM, "claim", [], C)) as bigint;
    expect(errOf(call(HAM, "place-bid", [U(7), U(0), U(0), U(H(5))], B))).toBe(1815);
    expect(errOf(call(HAM, "place-bid", [U(1), U(0), U(1), U(H(5))], B))).toBe(1815);   // kind 0 needs tier 0
    expect(errOf(call(HAM, "place-bid", [U(1), U(6), U(1), U(H(5))], B))).toBe(1815);
    expect(errOf(call(HAM, "place-bid", [U(1), U(1), U(3), U(H(5))], B))).toBe(1815);
    expect(errOf(call(HAM, "place-bid", [U(1), U(0), U(0), U(0)], B))).toBe(1815);
    expect(errOf(call(HAM, "place-bid", [U(1), U(0), U(0), U(H(5))], F))).toBe(1807);
    expect(errOf(call(HAM, "place-bid", [U(1), U(0), U(0), U(H(99999))], B))).toBe(1);   // can't escrow
    const b0 = bal(B);
    const bid = ok(call(HAM, "place-bid", [U(1), U(0), U(0), U(H(20))], B)) as bigint;
    const bid2 = ok(call(HAM, "place-bid", [U(2), U(0), U(0), U(H(20))], B)) as bigint;
    const bid3 = ok(call(HAM, "place-bid", [U(1), U(1), U(1), U(H(20))], B)) as bigint; // needs a crit affix
    expect(b0 - bal(B)).toBe(H(60));
    expect(bal(contract(HAM))).toBe(H(60));
    expect(errOf(call(HAM, "cancel-bid", [U(bid)], A))).toBe(1803);
    expect(errOf(call(HAM, "fill-bid", [U(bid2), U(a), U(H(20))], A))).toBe(1827);       // level mismatch
    expect(errOf(call(HAM, "fill-bid", [U(bid3), U(a), U(H(20))], A))).toBe(1827);       // affix mismatch
    expect(errOf(call(HAM, "fill-bid", [U(bid), U(c), U(H(20))], A))).toBe(1803);        // not A's hammer
    expect(errOf(call(HAM, "fill-bid", [U(bid), U(a), U(H(19))], A))).toBe(1805);
    expect(errOf(call(HAM, "fill-bid", [U(999), U(a), U(H(20))], A))).toBe(1826);
    ok(call(HAM, "list-hammer", [U(a), U(H(50)), T(false)], A));
    expect(errOf(call(HAM, "fill-bid", [U(bid), U(a), U(H(20))], A))).toBe(1812);
    ok(call(HAM, "cancel-listing", [U(a)], A));
    const bB = ok(call(HAM, "claim", [], B)) as bigint;
    expect(errOf(call(HAM, "fill-bid", [U(bid), U(bB), U(H(20))], B))).toBe(1814);      // own bid
    ok(call(HAM, "set-paused", [T(true)], deployer));
    expect(errOf(call(HAM, "fill-bid", [U(bid), U(a), U(H(20))], A))).toBe(1801);
    expect(errOf(call(HAM, "place-bid", [U(1), U(0), U(0), U(H(1))], B))).toBe(1801);
    expect(ok(call(HAM, "cancel-bid", [U(bid2)], B))).toBe(H(20));                      // never paused
    ok(call(HAM, "set-paused", [T(false)], deployer));
    const a0 = bal(A);
    const r = ok(call(HAM, "fill-bid", [U(bid), U(a), U(H(20))], A));
    expect(r.fee).toBe(H(1)); expect(bal(A) - a0).toBe(H(19));
    expect(ro(HAM, "get-owner", [U(a)])).toBe(B);
    expect(errOf(call(HAM, "fill-bid", [U(bid), U(a), U(H(20))], A))).toBe(1826);       // once
    expect(errOf(call(HAM, "cancel-bid", [U(bid)], B))).toBe(1826);
    ok(call(HAM, "cancel-bid", [U(bid3)], B));
    expect(bal(contract(HAM))).toBe(0n);                                                // nothing left in escrow
    expect((ro(HAM, "get-config") as any)["bid-escrow"]).toBe(0n);
  });
});

describe("skins and admin", () => {
  it("buy-skin-with-hamr / use-skin", () => {
    world();
    expect(errOf(call(HAM, "buy-skin-with-hamr", [U(9), U(H(100))], A))).toBe(1816);
    expect(errOf(call(HAM, "buy-skin-with-hamr", [U(1), U(H(11))], A))).toBe(1805);
    const r = ok(call(HAM, "buy-skin-with-hamr", [U(1), U(H(12))], A));
    expect(r.burned).toBe(H(6)); expect(r.dev).toBe(H(6));
    expect(errOf(call(HAM, "buy-skin-with-hamr", [U(1), U(H(12))], A))).toBe(1817);
    expect(errOf(call(HAM, "use-skin", [U(2)], A))).toBe(1816);
    ok(call(HAM, "use-skin", [U(0)], A)); ok(call(HAM, "use-skin", [U(1)], A));
    expect(ro(HAM, "get-skin", [P(A)])).toBe(1n);
  });
  it("owner functions: only the deployer, bounded; Lv6 parameters only go up", () => {
    for (const [fn, args] of [["set-paused", [T(true)]], ["set-new-price", [U(1)]], ["set-price", [U(2), U(1), U(1)]], ["set-skin-price", [U(1), U(1)]], ["raise-lv6", [U(3), U(10), U(H(3000)), U(7)]], ["seal-import", []]] as [string, any[]][])
      expect(errOf(call(HAM, fn, args, A))).toBe(1800);
    expect(errOf(call(HAM, "set-new-price", [U(0)], deployer))).toBe(1815);
    expect(errOf(call(HAM, "set-new-price", [U(H(10001))], deployer))).toBe(1815);
    ok(call(HAM, "set-new-price", [U(H(30))], deployer));
    expect(errOf(call(HAM, "set-price", [U(6), U(1), U(1)], deployer))).toBe(1815);     // no Lv6 price can ever exist
    expect(errOf(call(HAM, "set-price", [U(1), U(1), U(1)], deployer))).toBe(1815);
    ok(call(HAM, "set-price", [U(2), U(H(100)), U(10_000_000)], deployer));
    expect(errOf(call(HAM, "set-skin-price", [U(9), U(1)], deployer))).toBe(1815);
    ok(call(HAM, "set-skin-price", [U(5), U(H(20))], deployer));
    for (const args of [[2, 10, 3000, 7], [3, 9, 3000, 7], [3, 10, 2999, 7], [3, 10, 3000, 6]])
      expect(errOf(call(HAM, "raise-lv6", [U(args[0]), U(args[1]), U(H(args[2])), U(args[3])], deployer))).toBe(1824);
    expect(errOf(call(HAM, "raise-lv6", [U(11), U(10), U(H(3000)), U(7)], deployer))).toBe(1815);
    ok(call(HAM, "raise-lv6", [U(3), U(10), U(H(3000)), U(8)], deployer));
    expect((ro(HAM, "get-lv6-info") as any)["cool-days"]).toBe(8n);
  });
});
