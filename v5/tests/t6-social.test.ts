// hamr7-redpacket (commit-reveal lucky draw), hamr7-items, hamr7-chat, hamr7-pass, hamr7-quests
import { describe, expect, it, afterAll } from "vitest";
import { Cl } from "@stacks/transactions";
import { tx } from "@stacks/clarinet-sdk";
import { v } from "./helpers";
import { deployer, A, B, C, D, E, F, G, X, TOK, HAM, CORE, ORE, RP, ITEMS, CHAT, PASS, QST, ATK, U, P, H, call, ro, bal, ore, ok, errOf,
  contract, drop, player, member, mine, advance, saveCache, saveTouched } from "./lib";

afterAll(() => { saveCache(); saveTouched("t6"); });
const T = Cl.bool;
function world() { ok(drop([[A, H(20000)], [B, H(1000)], [C, H(1000)], [D, H(100)]])); for (const w of [A, B, C, D, E]) member(w); }

describe("hamr7-redpacket", () => {
  it("create: 1-100 shares, >= 0.01 each, <= 100,000 total, escrowed; pause stops only new packets", () => {
    world();
    expect(errOf(call(RP, "create", [U(H(1)), U(0), T(false)], A))).toBe(902);
    expect(errOf(call(RP, "create", [U(H(10)), U(101), T(false)], A))).toBe(902);
    expect(errOf(call(RP, "create", [U(H(1) / 100n * 2n - 1n), U(2), T(false)], A))).toBe(903);
    expect(errOf(call(RP, "create", [U(H(100001)), U(2), T(false)], A))).toBe(904);
    expect(errOf(call(RP, "create", [U(H(5000)), U(2), T(false)], D))).toBe(1);
    ok(call(RP, "set-paused", [T(true)], deployer));
    expect(errOf(call(RP, "create", [U(H(1)), U(1), T(false)], A))).toBe(901);
    expect(errOf(call(RP, "set-paused", [T(false)], A))).toBe(900);
    ok(call(RP, "set-paused", [T(false)], deployer));
    const a0 = bal(A);
    ok(call(RP, "create", [U(H(10)), U(3), T(false)], A));
    expect(a0 - bal(A)).toBe(H(10)); expect(bal(contract(RP))).toBe(H(10));
  });
  it("equal split: instant, once per address, direct calls only, last share takes the rest, expiry, refund only to the sender", () => {
    world();
    const id = ok(call(RP, "create", [U(H(10)), U(3), T(false)], A)) as bigint;
    expect(errOf(call(ATK, "wrap-claim", [U(id)], B))).toBe(911);
    expect(ok(call(RP, "claim", [U(id)], B))).toBe(H(10) / 3n);
    expect(errOf(call(RP, "claim", [U(id)], B))).toBe(908);
    expect(errOf(call(RP, "refund", [U(id)], E))).toBe(909);                             // not expired
    ok(call(RP, "claim", [U(id)], C));
    expect(ok(call(RP, "claim", [U(id)], D))).toBe(H(10) - 2n * (H(10) / 3n));           // remainder
    expect(errOf(call(RP, "claim", [U(id)], E))).toBe(907);
    expect(bal(contract(RP))).toBe(0n);
    const id2 = ok(call(RP, "create", [U(H(5)), U(5), T(false)], A)) as bigint;
    ok(call(RP, "claim", [U(id2)], B));
    advance(150);                                                                         // > 24 h of block time
    expect(errOf(call(RP, "claim", [U(id2)], C))).toBe(906);
    const a0 = bal(A);
    expect(ok(call(RP, "refund", [U(id2)], E))).toBe(H(4));                              // anyone triggers, sender is paid
    expect(bal(A) - a0).toBe(H(4));
    expect(errOf(call(RP, "refund", [U(id2)], E))).toBe(910);
    expect(errOf(call(RP, "claim", [U(99)], C))).toBe(905);
  });
  it("lucky draw (FIX): claim reserves, amount drawn from the claim block's hash one block later, settled in order by anyone", () => {
    world();
    const id = ok(call(RP, "create", [U(H(10)), U(4), T(true)], A)) as bigint;
    // two claims in one block: both only reserve
    const blk = simnet.mineBlock([tx.callPublicFn(RP, "claim", [U(id)], B), tx.callPublicFn(RP, "claim", [U(id)], C)]);
    const res = (i: number) => ((blk as any)[i].execution ?? (blk as any)[i]).result;
    expect(v(res(0))).toBe(0n); expect(v(res(1))).toBe(0n);
    expect(ro(RP, "get-claimed", [U(id), P(B)])).toBe(0n);
    expect(bal(contract(RP))).toBe(H(10));
    expect((ro(RP, "get-settle-state", [U(id)]) as any).pending).toBe(2n);
    advance(1);
    expect((ro(RP, "get-settle-state", [U(id)]) as any).ready).toBe(true);
    const b0 = bal(B), c0 = bal(C);
    expect(ok(call(RP, "settle", [U(id)], E))).toBe(2n);                                  // a third party settles both
    const gb = ro(RP, "get-claimed", [U(id), P(B)]) as bigint, gc = ro(RP, "get-claimed", [U(id), P(C)]) as bigint;
    expect(bal(B) - b0).toBe(gb); expect(bal(C) - c0).toBe(gc);
    expect(gb >= H(1) / 100n && gc >= H(1) / 100n).toBe(true);
    expect(ok(call(RP, "settle", [U(id)], E))).toBe(0n);                                  // nothing left to settle
    // a pending claim is settled automatically by the next claim
    expect(ok(call(RP, "claim", [U(id)], D))).toBe(0n);
    expect(ok(call(RP, "claim", [U(id)], E))).toBe(0n);                                   // last share also pending
    expect(errOf(call(RP, "claim", [U(id)], F))).toBe(907);
    expect(errOf(call(RP, "claim", [U(id)], B))).toBe(907);
    advance(1);
    ok(call(RP, "settle", [U(id)], X));
    const total = [B, C, D, E].reduce((s, w) => s + (ro(RP, "get-claimed", [U(id), P(w)]) as bigint), 0n);
    expect(total).toBe(H(10));                                                            // every unit paid, nothing stuck
    expect(bal(contract(RP))).toBe(0n);
    expect((ro(RP, "get-packet", [U(id)]) as any).left).toBe(0n);
  });
  it("lucky draw: refund after expiry settles pending claims first and pays the sender only the unclaimed rest", () => {
    world();
    const id = ok(call(RP, "create", [U(H(3)), U(3), T(true)], A)) as bigint;
    ok(call(RP, "claim", [U(id)], B));
    advance(150);
    const a0 = bal(A), b0 = bal(B);
    const rest = ok(call(RP, "refund", [U(id)], E)) as bigint;
    const gb = ro(RP, "get-claimed", [U(id), P(B)]) as bigint;
    expect(gb > 0n).toBe(true);
    expect(bal(B) - b0).toBe(gb);
    expect(rest).toBe(H(3) - gb); expect(bal(A) - a0).toBe(rest);
    expect(bal(contract(RP))).toBe(0n);
  });
});

describe("hamr7-items", () => {
  it("rename cards / bubble / covers: 100% burned, guards, gifts, use, pause stops only purchases", () => {
    world();
    expect(errOf(call(ITEMS, "buy-rename-cards", [U(0), U(H(2))], A))).toBe(1202);
    expect(errOf(call(ITEMS, "buy-rename-cards", [U(11), U(H(2))], A))).toBe(1202);
    expect(errOf(call(ITEMS, "buy-rename-cards", [U(1), U(H(2) - 1n)], A))).toBe(1203);
    const burned0 = ro(TOK, "get-total-burned") as bigint;
    expect(ok(call(ITEMS, "buy-rename-cards", [U(2), U(H(2))], A))).toBe(2n);
    expect((ro(TOK, "get-total-burned") as bigint) - burned0).toBe(H(4));
    expect(ok(call(ITEMS, "use-rename-card", [], A))).toBe(1n);
    expect(errOf(call(ITEMS, "use-rename-card", [], B))).toBe(1204);
    expect(ok(call(ITEMS, "gift-rename-cards", [P(B), U(1), U(H(2))], A)).owned).toBe(1n);
    expect(errOf(call(ITEMS, "gift-rename-cards", [P(B), U(0), U(H(2))], A))).toBe(1202);
    const u1 = ok(call(ITEMS, "buy-bubble", [U(1), U(H(3))], A)) as bigint;
    const u2 = ok(call(ITEMS, "buy-bubble", [U(1), U(H(3))], A)) as bigint;
    expect(u2 - u1).toBe(1008n);
    expect(errOf(call(ITEMS, "buy-bubble", [U(1), U(H(2))], A))).toBe(1203);
    ok(call(ITEMS, "gift-bubble", [P(C), U(2), U(H(3))], A));
    expect(errOf(call(ITEMS, "gift-bubble", [P(C), U(11), U(H(3))], A))).toBe(1202);
    expect(errOf(call(ITEMS, "buy-cover", [U(9), U(H(10))], A))).toBe(1205);
    expect(errOf(call(ITEMS, "buy-cover", [U(1), U(H(4))], A))).toBe(1203);
    ok(call(ITEMS, "buy-cover", [U(1), U(H(5))], A));
    expect(errOf(call(ITEMS, "buy-cover", [U(1), U(H(5))], A))).toBe(1206);
    expect(errOf(call(ITEMS, "use-cover", [U(2)], A))).toBe(1205);
    ok(call(ITEMS, "use-cover", [U(0)], A));
    ok(call(ITEMS, "set-paused", [T(true)], deployer));
    expect(errOf(call(ITEMS, "buy-rename-cards", [U(1), U(H(2))], A))).toBe(1201);
    ok(call(ITEMS, "use-rename-card", [], B));                                            // using never paused
    ok(call(ITEMS, "use-cover", [U(1)], A));
    expect(bal(contract(ITEMS))).toBe(0n);                                                // holds nothing
  });
  it("admin: prices capped at 100 HAMR, owner only", () => {
    expect(errOf(call(ITEMS, "set-prices", [U(1), U(1), U(1008)], A))).toBe(1200);
    expect(errOf(call(ITEMS, "set-prices", [U(H(101)), U(1), U(1008)], deployer))).toBe(1202);
    expect(errOf(call(ITEMS, "set-prices", [U(1), U(1), U(5)], deployer))).toBe(1202);
    ok(call(ITEMS, "set-prices", [U(H(2)), U(H(3)), U(1008)], deployer));
    expect(errOf(call(ITEMS, "set-cover", [U(33), U(1)], deployer))).toBe(1202);
    expect(errOf(call(ITEMS, "set-cover", [U(5), U(1)], A))).toBe(1200);
    ok(call(ITEMS, "set-cover", [U(5), U(H(6))], deployer));
    expect(errOf(call(ITEMS, "set-paused", [T(true)], A))).toBe(1200);
  });
});

describe("hamr7-chat", () => {
  it("horn / pin: 100% burned, receipt bound to the text hash, guards, admin", () => {
    world();
    const hash = Cl.bufferFromHex("11".repeat(32));
    expect(errOf(call(CHAT, "buy", [U(3), hash, U(H(5))], A))).toBe(1402);
    expect(errOf(call(CHAT, "buy", [U(1), hash, U(H(4))], A))).toBe(1403);
    const burned0 = ro(TOK, "get-total-burned") as bigint;
    const r = ok(call(CHAT, "buy", [U(1), hash, U(H(5))], A));
    expect((ro(TOK, "get-total-burned") as bigint) - burned0).toBe(H(5));
    expect((ro(CHAT, "get-receipt", [U(r.id)]) as any).who).toBe(A);
    ok(call(CHAT, "buy", [U(2), hash, U(H(3))], A));
    expect(errOf(call(CHAT, "buy", [U(1), hash, U(H(5))], E))).toBe(1);
    ok(call(CHAT, "set-paused", [T(true)], deployer));
    expect(errOf(call(CHAT, "buy", [U(1), hash, U(H(5))], A))).toBe(1401);
    expect(errOf(call(CHAT, "set-prices", [U(1), U(1)], A))).toBe(1400);
    expect(errOf(call(CHAT, "set-prices", [U(H(101)), U(1)], deployer))).toBe(1402);
    ok(call(CHAT, "set-prices", [U(H(5)), U(H(3))], deployer));
    expect(errOf(call(CHAT, "set-paused", [T(false)], A))).toBe(1400);
    expect(bal(contract(CHAT))).toBe(0n);
  });
});

describe("hamr7-pass (reads hamr7-core get-stats)", () => {
  it("buy: needs a hammer, price guard, once per season, 50/50; tiers need blocks mined after buying; equip unlocked only", () => {
    world();
    expect(errOf(call(PASS, "buy-pass", [U(H(20))], A))).toBe(1509);                     // no hammer yet
    player(A, 0n, 5);
    expect(errOf(call(PASS, "buy-pass", [U(H(19))], A))).toBe(1503);
    const dev0 = bal(deployer), burned0 = ro(TOK, "get-total-burned") as bigint;
    const r = ok(call(PASS, "buy-pass", [U(H(20))], A));
    expect(r.burned).toBe(H(10)); expect(bal(deployer) - dev0).toBe(H(10));
    expect((ro(TOK, "get-total-burned") as bigint) - burned0).toBe(H(10));
    expect(errOf(call(PASS, "buy-pass", [U(H(20))], A))).toBe(1504);
    expect(errOf(call(PASS, "claim-tier", [U(1)], B))).toBe(1505);
    expect(errOf(call(PASS, "claim-tier", [U(4)], A))).toBe(1502);
    expect(errOf(call(PASS, "claim-tier", [U(1)], A))).toBe(1506);
    for (let i = 0; i < 10; i++) mine(A);
    expect((ro(PASS, "get-progress", [P(A)]) as any).blocks).toBe(10n);                  // cheap read now works
    ok(call(PASS, "claim-tier", [U(1)], A));
    expect(errOf(call(PASS, "claim-tier", [U(1)], A))).toBe(1507);
    expect(errOf(call(PASS, "claim-tier", [U(2)], A))).toBe(1506);
    const season = ro(PASS, "current-season") as bigint;
    expect(errOf(call(PASS, "equip", [U(season), U(season), U(0)], A))).toBe(1508);      // frame needs tier 2
    ok(call(PASS, "equip", [U(season), U(0), U(0)], A));
    ok(call(PASS, "set-paused", [T(true)], deployer));
    ok(call(PASS, "equip", [U(0), U(0), U(0)], A));                                       // equip never paused
    expect(errOf(call(PASS, "buy-pass", [U(H(20))], B))).toBe(1501);
  });
  it("admin: price capped, goals only for future seasons, owner only", () => {
    const cur = ro(PASS, "current-season") as bigint;
    expect(errOf(call(PASS, "set-price", [U(H(1001))], deployer))).toBe(1502);
    expect(errOf(call(PASS, "set-price", [U(H(1))], A))).toBe(1500);
    ok(call(PASS, "set-price", [U(H(20))], deployer));
    expect(errOf(call(PASS, "set-season-tiers", [U(cur), U(1), U(1), U(0)], deployer))).toBe(1502);
    ok(call(PASS, "set-season-tiers", [U(cur + 1n), U(1), U(5), U(0)], deployer));
    expect(errOf(call(PASS, "set-paused", [T(true)], A))).toBe(1500);
  });
});

describe("hamr7-quests", () => {
  it("submit: valid slot, needs the ore, burns it, paid from the game pool (no mint), once per slot per day; pause", () => {
    world(); player(A, 0n, 5);
    ok(call(CORE, "fund-pool", [U(H(10000))], A));
    const board = ro(QST, "get-board", [P(A)]) as any;
    // pick the slot needing the least ore
    const idx = board.slots.map((s: any, i: number) => [i, s]).sort((a: any, b: any) => Number(a[1].kind * 100n + a[1].qty) - Number(b[1].kind * 100n + b[1].qty))[0][0] as number;
    const slot = board.slots[idx];
    expect(errOf(call(QST, "submit", [U(3)], A))).toBe(2102);
    const burn = () => { const o = ore(A); for (const [k, n] of [[1, o.iron], [2, o.gold], [3, o.crystal], [4, o.thunder]] as [number, bigint][]) if (n > 0n) ok(call(ORE, "burn", [U(k), U(n)], A)); };
    burn();
    expect(errOf(call(QST, "submit", [U(idx)], A))).toBe(2105);
    const hs: bigint[] = [];
    const have = () => ro(ORE, "balance-of", [P(A), U(slot.kind)]) as bigint;
    for (let i = 0; i < 300 && have() < slot.qty; i++) { hs.push(mine(A).height); advance(1); if (hs.length >= 10) { ok(call(CORE, "settle-drops", [Cl.list(hs.map(U))], E)); hs.length = 0; } }
    if (hs.length) ok(call(CORE, "settle-drops", [Cl.list(hs.map(U))], E));
    expect(have() >= slot.qty).toBe(true);
    ok(call(QST, "set-paused", [T(true)], deployer));
    expect(errOf(call(QST, "submit", [U(idx)], A))).toBe(2101);
    ok(call(QST, "set-paused", [T(false)], deployer));
    const now = ro(QST, "get-board", [P(A)]) as any;
    if (now.day !== board.day) return;                                                     // day rolled while farming: board changed
    const mined0 = (ro(TOK, "get-supply-info") as any).mined as bigint, pool0 = ro(CORE, "get-pool") as bigint, a0 = bal(A), k0 = have();
    const r = ok(call(QST, "submit", [U(idx)], A));
    expect(r.reward).toBe(now.slots[idx].pay);
    expect(bal(A) - a0).toBe(r.reward);
    expect(pool0 - (ro(CORE, "get-pool") as bigint)).toBe(r.reward);
    expect((ro(TOK, "get-supply-info") as any).mined).toBe(mined0);                      // nothing minted
    expect(k0 - have()).toBe(slot.qty);                                                   // ore burned
    expect(errOf(call(QST, "submit", [U(idx)], A))).toBe(2103);
    expect(errOf(call(QST, "set-paused", [T(true)], A))).toBe(2100);
  });
});
