// hamr7-market (AMM), hamr7-orderbook, hamr7-oremarket: escrow, refunds, self-trade, races, fees, pause
import { describe, expect, it, afterAll } from "vitest";
import { Cl } from "@stacks/transactions";
import { tx } from "@stacks/clarinet-sdk";
import { v } from "./helpers";
import { deployer, A, B, C, D, E, F, TOK, HAM, CORE, ORE, NODE, MKT, OB, OMK, U, P, H, CP, call, ro, bal, ore, ok, errOf, contract,
  drop, player, member, mine, advance, saveCache, saveTouched, stx } from "./lib";

afterAll(() => { saveCache(); saveTouched("t4"); });
const T = Cl.bool;
const SB = CP("mock-sbtc"), FAKE = CP("fake-token"), TOKP = CP(TOK);
const sbtc = (w: string) => v(simnet.callReadOnlyFn("mock-sbtc", "get-balance", [P(w)], deployer).result) as bigint;
function world() {
  ok(drop([[A, H(20000)], [B, H(5000)], [C, H(5000)], [D, H(500)]]));
  for (const w of [A, B, C, D, E]) member(w);
  for (const w of [A, B, C]) ok(call("mock-sbtc", "mint", [U(10_000_000_000n), P(w)], w));
  ok(call("fake-token", "mint", [U(10_000_000_000n), P(A)], A));
}
const pairs = () => { ok(call(NODE, "add-reward-asset", [SB, Cl.stringAscii("sBTC")], deployer)); ok(call(MKT, "add-pair", [SB, Cl.stringAscii("sBTC")], deployer)); ok(call(OB, "add-pair", [SB, Cl.stringAscii("sBTC")], deployer)); };

describe("hamr7-market (AMM)", () => {
  it("HAMR/STX: add / swap both ways / remove; fee 1% split 0.5% node + 0.5% dev; k never shrinks; remove while paused", () => {
    world();
    expect(errOf(call(MKT, "swap-stx-for-hamr", [U(1_000_000), U(1)], B))).toBe(403);
    expect(errOf(call(MKT, "add-liquidity-stx", [U(0), U(1), U(0)], A))).toBe(401);
    const l = ok(call(MKT, "add-liquidity-stx", [U(H(1000)), U(100_000_000), U(1)], A));
    expect(l.token).toBe(100_000_000n);
    const l2 = ok(call(MKT, "add-liquidity-stx", [U(H(100)), U(10_000_001), U(1)], B));  // proportional (+1 rounding up)
    expect(l2.token).toBe(10_000_001n);
    expect(errOf(call(MKT, "add-liquidity-stx", [U(H(100)), U(10_000_000), U(1)], B))).toBe(402); // max-stx too low
    const p0 = ro(MKT, "get-pool", [P(contract(MKT))]) as any;
    const k0 = p0["reserve-hamr"] * p0["reserve-token"];
    expect(errOf(call(MKT, "swap-stx-for-hamr", [U(1_000_000), U(0)], C))).toBe(409);
    expect(errOf(call(MKT, "swap-stx-for-hamr", [U(1_000_000), U(H(100))], C))).toBe(402);
    const dev0 = stx(deployer), node0 = stx(contract(NODE));
    const s = ok(call(MKT, "swap-stx-for-hamr", [U(1_000_000), U(1)], C));
    expect(s.fee).toBe(10_000n);
    expect(stx(contract(NODE)) - node0).toBe(5_000n); expect(stx(deployer) - dev0).toBe(5_000n);
    ok(call(MKT, "swap-hamr-for-stx", [U(H(5)), U(1)], C));
    const p1 = ro(MKT, "get-pool", [P(contract(MKT))]) as any;
    expect(p1["reserve-hamr"] * p1["reserve-token"] >= k0).toBe(true);
    // donations don't move reserves (no first-depositor share inflation)
    ok(call(TOK, "transfer", [U(H(50)), P(D), P(contract(MKT)), Cl.none()], D));
    expect((ro(MKT, "get-pool", [P(contract(MKT))]) as any)["reserve-hamr"]).toBe(p1["reserve-hamr"]);
    ok(call(MKT, "set-paused", [T(true)], deployer));
    expect(errOf(call(MKT, "swap-stx-for-hamr", [U(1_000_000), U(1)], C))).toBe(406);
    expect(errOf(call(MKT, "add-liquidity-stx", [U(H(1)), U(1_000_000), U(1)], C))).toBe(406);
    const lpB = ro(MKT, "get-lp-balance", [P(contract(MKT)), P(B)]) as bigint;
    expect(errOf(call(MKT, "remove-liquidity-stx", [U(lpB + 1n), U(0), U(0)], B))).toBe(408);
    expect(errOf(call(MKT, "remove-liquidity-stx", [U(lpB), U(H(1000)), U(0)], B))).toBe(402);
    expect(errOf(call(MKT, "remove-liquidity-stx", [U(1), U(0), U(0)], C))).toBe(408);   // not an LP
    ok(call(MKT, "remove-liquidity-stx", [U(lpB), U(0), U(0)], B));                       // works while paused
    const lpA = ro(MKT, "get-lp-balance", [P(contract(MKT)), P(A)]) as bigint;
    ok(call(MKT, "remove-liquidity-stx", [U(lpA), U(0), U(0)], A));
    const p2 = ro(MKT, "get-pool", [P(contract(MKT))]) as any;
    expect(p2["lp-supply"]).toBe(0n); expect(p2["reserve-hamr"]).toBe(0n); expect(p2["reserve-token"]).toBe(0n);
  });
  it("HAMR/token pairs: whitelisted + node-accepted only; add / swap / remove; fake token rejected", () => {
    world();
    expect(errOf(call(MKT, "add-pair", [SB, Cl.stringAscii("sBTC")], deployer))).toBe(410);   // node must accept it first
    expect(errOf(call(MKT, "add-pair", [SB, Cl.stringAscii("sBTC")], A))).toBe(400);
    expect(errOf(call(MKT, "add-pair", [TOKP, Cl.stringAscii("HAMR")], deployer))).toBe(404);
    pairs();
    expect(errOf(call(MKT, "add-pair", [SB, Cl.stringAscii("sBTC")], deployer))).toBe(407);
    expect(errOf(call(MKT, "add-liquidity", [FAKE, U(H(10)), U(1000), U(1)], A))).toBe(405);
    ok(call(MKT, "add-liquidity", [SB, U(H(1000)), U(1_000_000), U(1)], A));
    const s = ok(call(MKT, "swap-token-for-hamr", [SB, U(10_000), U(1)], B));
    expect(s.out > 0n).toBe(true);
    const s2 = ok(call(MKT, "swap-hamr-for-token", [SB, U(H(10)), U(1)], B));
    expect(s2.out > 0n).toBe(true);
    expect(errOf(call(MKT, "swap-hamr-for-token", [FAKE, U(H(10)), U(1)], B))).toBe(405);
    ok(call(MKT, "set-pair-enabled", [P(contract("mock-sbtc")), T(false)], deployer));
    expect(errOf(call(MKT, "swap-token-for-hamr", [SB, U(10_000), U(1)], B))).toBe(406);
    const lp = ro(MKT, "get-lp-balance", [P(contract("mock-sbtc")), P(A)]) as bigint;
    ok(call(MKT, "remove-liquidity", [SB, U(lp), U(0), U(0)], A));                         // disabled pair: LP still exits
    expect(errOf(call(MKT, "remove-liquidity", [SB, U(1), U(0), U(0)], A))).toBe(408);
  });
  it("admin: fee <= 3% (node always half), dev wallet, pause - owner only", () => {
    expect(errOf(call(MKT, "set-fee-bps", [U(301)], deployer))).toBe(404);
    expect(errOf(call(MKT, "set-fee-bps", [U(100)], A))).toBe(400);
    ok(call(MKT, "set-fee-bps", [U(300)], deployer));
    expect(errOf(call(MKT, "set-dev-wallet", [P(A)], A))).toBe(400);
    ok(call(MKT, "set-dev-wallet", [P(deployer)], deployer));
    expect(errOf(call(MKT, "set-paused", [T(true)], A))).toBe(400);
    expect(errOf(call(MKT, "set-pair-enabled", [P(contract(MKT)), T(false)], A))).toBe(400);
    expect((ro(MKT, "get-config") as any)["node-share-bps"]).toBe(5000n);
  });
});

describe("hamr7-orderbook", () => {
  const P6 = 1_000_000n;            // price unit: quote base units per whole HAMR x 1e6  ->  0.1 STX per HAMR = 100_000 x 1e6
  it("asks / bids escrow; taker fills by priority; own orders skipped; limits; fees 1% each side; zero residue", () => {
    world();
    const price = 100_000n * P6, better = 90_000n * P6;
    expect(errOf(call(OB, "sell", [TOKP, T(true), U(price), U(H(1) / 100n), Cl.list([]), T(true)], A))).toBe(803); // < 0.1 HAMR
    expect(errOf(call(OB, "sell", [TOKP, T(true), U(0), U(H(1)), Cl.list([]), T(true)], A))).toBe(804);
    expect(errOf(call(OB, "sell", [TOKP, T(true), U(price), U(H(1)), Cl.list([]), T(false)], A))).toBe(809);  // nothing filled / posted
    const a0 = bal(A);
    const o1 = ok(call(OB, "sell", [TOKP, T(true), U(price), U(H(10)), Cl.list([]), T(true)], A)).order;
    const o2 = ok(call(OB, "sell", [TOKP, T(true), U(better), U(H(10)), Cl.list([]), T(true)], B)).order;
    expect(a0 - bal(A)).toBe(H(10));
    // priority: the cheaper ask (o2) must come first
    expect(errOf(call(OB, "buy", [TOKP, T(true), U(price), U(H(15)), Cl.list([o1, o2].map(U)), T(false)], C))).toBe(807);
    // limit below o1's price: o1 skipped
    const r0 = ok(call(OB, "buy", [TOKP, T(true), U(better), U(H(15)), Cl.list([o2, o1].map(U)), T(false)], C));
    expect(r0.filled).toBe(H(10)); expect(r0.unfilled).toBe(H(5));
    // A's own ask is skipped when A takes
    expect(errOf(call(OB, "buy", [TOKP, T(true), U(price), U(H(1)), Cl.list([U(o1)]), T(false)], A))).toBe(809);
    const c0 = bal(C), sA = stx(A);
    const r = ok(call(OB, "buy", [TOKP, T(true), U(price), U(H(4)), Cl.list([U(o1)]), T(false)], C));
    expect(bal(C) - c0).toBe(H(4) - H(4) / 100n);                                         // taker pays 1% of the HAMR it gets
    const q = H(4) * price / 100_000_000_000_000n;
    expect(stx(A) - sA).toBe(q - q / 100n);                                               // maker pays 1% of the STX it gets
    expect(r.fills).toBe(1n);
    // bid posting + a sell into it
    const bid = ok(call(OB, "buy", [TOKP, T(true), U(80_000n * P6), U(H(5)), Cl.list([]), T(true)], D)).order;
    expect(errOf(call(OB, "cancel", [TOKP, T(true), U(bid)], C))).toBe(806);
    ok(call(OB, "sell", [TOKP, T(true), U(80_000n * P6), U(H(2)), Cl.list([U(bid)]), T(false)], C));
    // pause: no new fills, cancel always works, refunds exact
    ok(call(OB, "set-paused", [T(true)], deployer));
    expect(errOf(call(OB, "buy", [TOKP, T(true), U(price), U(H(1)), Cl.list([U(o1)]), T(false)], C))).toBe(802);
    ok(call(OB, "cancel", [TOKP, T(true), U(o1)], A));
    ok(call(OB, "cancel", [TOKP, T(true), U(bid)], D));
    expect(errOf(call(OB, "cancel", [TOKP, T(true), U(bid)], D))).toBe(805);
    expect(bal(contract(OB))).toBe(0n);
    expect(stx(contract(OB))).toBe(0n);
  });
  it("token books: only whitelisted pairs; refund must be in the order's own asset; disabled pair still cancels", () => {
    world();
    expect(errOf(call(OB, "sell", [SB, T(false), U(1_000n * 1_000_000n), U(H(1)), Cl.list([]), T(true)], A))).toBe(801);
    expect(errOf(call(OB, "add-pair", [SB, Cl.stringAscii("sBTC")], deployer))).toBe(810);
    pairs();
    const bid = ok(call(OB, "buy", [SB, T(false), U(1_000n * 1_000_000n), U(H(10)), Cl.list([]), T(true)], B)).order;
    expect(errOf(call(OB, "cancel", [FAKE, T(false), U(bid)], B))).toBe(801);             // wrong asset for the refund
    expect(errOf(call(OB, "cancel", [TOKP, T(true), U(bid)], B))).toBe(801);
    const s0 = sbtc(C);
    ok(call(OB, "sell", [SB, T(false), U(1_000n * 1_000_000n), U(H(4)), Cl.list([U(bid)]), T(false)], C));
    expect(sbtc(C) > s0).toBe(true);
    ok(call(OB, "set-pair-enabled", [P(contract("mock-sbtc")), T(false)], deployer));
    expect(errOf(call(OB, "sell", [SB, T(false), U(1_000n * 1_000_000n), U(H(1)), Cl.list([U(bid)]), T(false)], C))).toBe(802);
    ok(call(OB, "cancel", [SB, T(false), U(bid)], B));
    expect(sbtc(contract(OB))).toBe(0n);
  });
  it("cancel/fill race in one block: whichever comes first wins, the other is a no-op / error, escrow conserved", () => {
    world();
    const o = ok(call(OB, "sell", [TOKP, T(true), U(100_000n * 1_000_000n), U(H(5)), Cl.list([]), T(true)], A)).order;
    const blk = simnet.mineBlock([tx.callPublicFn(OB, "cancel", [TOKP, T(true), U(o)], A),
      tx.callPublicFn(OB, "buy", [TOKP, T(true), U(100_000n * 1_000_000n), U(H(5)), Cl.list([U(o)]), T(false)], C)]);
    const res = (i: number) => ((blk as any)[i].execution ?? (blk as any)[i]).result;
    expect(res(0).type).toBe("ok");
    expect(Number(v(res(1)))).toBe(809);                                                  // order gone -> nothing filled
    expect(bal(contract(OB))).toBe(0n);
  });
  it("admin: owner only", () => {
    expect(errOf(call(OB, "set-paused", [T(true)], A))).toBe(800);
    expect(errOf(call(OB, "set-dev-wallet", [P(A)], A))).toBe(800);
    expect(errOf(call(OB, "set-pair-enabled", [P(contract(OB)), T(false)], A))).toBe(800);
    expect(errOf(call(OB, "add-pair", [SB, Cl.stringAscii("x")], A))).toBe(800);
    ok(call(OB, "set-dev-wallet", [P(deployer)], deployer));
  });
});

describe("hamr7-oremarket", () => {
  function oreWorld() {
    world(); player(A, 0n, 5);
    const hs: bigint[] = [];
    for (let i = 0; i < 60 && ore(A).iron < 6n; i++) { hs.push(mine(A).height); advance(1); if (hs.length >= 10) { ok(call(CORE, "settle-drops", [Cl.list(hs.map(U))], E)); hs.length = 0; } }
    if (hs.length) ok(call(CORE, "settle-drops", [Cl.list(hs.map(U))], E));
    expect(ore(A).iron >= 6n).toBe(true);
  }
  it("sell orders: ore escrowed; partial fills; no self-fill; qty / price guards; cancel refunds rest; fees", () => {
    oreWorld();
    expect(errOf(call(OMK, "place-sell", [U(5), U(1), U(H(1))], A))).toBe(2202);
    expect(errOf(call(OMK, "place-sell", [U(1), U(0), U(H(1))], A))).toBe(2202);
    expect(errOf(call(OMK, "place-sell", [U(1), U(1), U(0)], A))).toBe(2202);
    expect(errOf(call(OMK, "place-sell", [U(4), U(1), U(H(1))], B))).toBe(2208);         // no thunder
    const id = ok(call(OMK, "place-sell", [U(1), U(5), U(H(2))], A)) as bigint;
    expect(ro(ORE, "balance-of", [P(contract(OMK)), U(1)])).toBe(5n);
    expect(errOf(call(OMK, "fill", [U(id), U(1), U(H(2))], A))).toBe(2206);
    expect(errOf(call(OMK, "fill", [U(id), U(6), U(H(2))], B))).toBe(2205);
    expect(errOf(call(OMK, "fill", [U(id), U(0), U(H(2))], B))).toBe(2205);
    expect(errOf(call(OMK, "fill", [U(id), U(1), U(H(1))], B))).toBe(2207);
    expect(errOf(call(OMK, "fill", [U(99), U(1), U(H(2))], B))).toBe(2203);
    const a0 = bal(A), b0 = bal(B), dev0 = bal(deployer);
    const r = ok(call(OMK, "fill", [U(id), U(2), U(H(2))], B));
    expect(r["fee-each"]).toBe(H(4) / 100n);
    expect(bal(A) - a0).toBe(H(4) - H(4) / 100n);
    expect(b0 - bal(B)).toBe(H(4) + H(4) / 100n);
    expect(bal(deployer) - dev0).toBe(H(4) / 100n);                                       // half of 2 x 1%
    expect(ore(B).iron).toBe(2n);
    expect(errOf(call(OMK, "cancel", [U(id)], B))).toBe(2204);
    ok(call(OMK, "set-paused", [T(true)], deployer));
    expect(errOf(call(OMK, "fill", [U(id), U(1), U(H(2))], B))).toBe(2201);
    expect(errOf(call(OMK, "place-sell", [U(1), U(1), U(H(2))], A))).toBe(2201);
    const before = ore(A).iron;
    expect(ok(call(OMK, "cancel", [U(id)], A))).toBe(3n);                                // never paused
    expect(ore(A).iron - before).toBe(3n);
    expect(ro(ORE, "balance-of", [P(contract(OMK)), U(1)])).toBe(0n);
  });
  it("buy orders: HAMR escrow = qty x price + 1%; seller needs the ore; partial fills; cancel refunds exactly the rest", () => {
    oreWorld();
    const c0 = bal(C);
    const id = ok(call(OMK, "place-buy", [U(1), U(4), U(H(3))], C)) as bigint;
    expect(c0 - bal(C)).toBe(H(12) + H(12) / 100n);
    expect(errOf(call(OMK, "fill", [U(id), U(1), U(H(3))], D))).toBe(2208);              // D has no iron
    expect(errOf(call(OMK, "fill", [U(id), U(1), U(H(3))], C))).toBe(2206);
    expect(errOf(call(OMK, "place-buy", [U(1), U(1), U(H(99999))], D))).toBe(1);          // can't escrow
    const a0 = bal(A);
    ok(call(OMK, "fill", [U(id), U(3), U(H(3))], A));
    expect(bal(A) - a0).toBe(H(9) - H(9) / 100n);
    expect(ore(C).iron).toBe(3n);
    const left = (ro(OMK, "get-order", [U(id)]) as any).escrow as bigint;
    expect(left).toBe(H(12) + H(12) / 100n - H(9) - H(9) / 100n);
    const c1 = bal(C);
    expect(ok(call(OMK, "cancel", [U(id)], C))).toBe(left);
    expect(bal(C) - c1).toBe(left);
    expect(bal(contract(OMK))).toBe(0n);
    expect(errOf(call(OMK, "set-paused", [T(true)], A))).toBe(2200);
  });
});
