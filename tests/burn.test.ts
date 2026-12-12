// Burn scenarios (2026-12-11): hamr3-burner (hamr2-hammer dev wallet -> burn / buyback reserve / dev),
// hamr3-shop (upgrade & skin 50% burn, resale 5% fee 100% burn), hamr3-items (HAMR-only, 100% burned by the buyer).
import { describe, expect, it, beforeEach } from "vitest";
import { Cl } from "@stacks/transactions";
import { v, ONE, POW_LIMIT, findNonce } from "./helpers";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!;
const A = accounts.get("wallet_1")!;
const B = accounts.get("wallet_2")!;
const C = accounts.get("wallet_3")!;
const TOK = "hamr2-token", HAM = "hamr2-hammer", CORE = "hamr2-core", MKT = "hamr3-market", BURN = "hamr3-burner", SHOP = "hamr3-shop", ITEMS = "hamr3-items";
const BURNP = `${deployer}.${BURN}`;
const call = (c: string, fn: string, args: any[], s: string) => simnet.callPublicFn(c, fn, args, s);
const ro = (c: string, fn: string, args: any[] = []) => v(simnet.callReadOnlyFn(c, fn, args, deployer).result);
const hamr = (w: string) => ro(TOK, "get-balance", [Cl.principal(w)]) as bigint;
const stx = (w: string) => BigInt(simnet.getAssetsMap().get("STX")!.get(w) ?? 0n);
const supply = () => ro(TOK, "get-supply-info");
const U = Cl.uint;
const H = (n: number | bigint) => BigInt(n) * ONE;

function join(who: string) {
  if (!v(simnet.callReadOnlyFn("mine-referral", "is-member", [Cl.principal(who)], deployer).result))
    expect(call("mine-referral", "bind-code", [Cl.stringAscii("GENESIS")], who).result).toBeOk(expect.anything());
  if ((ro(HAM, "get-level", [Cl.principal(who)]) as bigint) === 0n) expect(call(HAM, "claim", [], who).result).toBeOk(expect.anything());
}
function mineHamr(who: string, blocks: number) {
  join(who);
  const got = [] as bigint[];
  for (let i = 0; i < blocks; i++) {
    const info = ro(CORE, "get-mining-info");
    const t = ro(CORE, "effective-target", [Cl.principal(who)]) as bigint;
    const r = call(CORE, "mine", [U(findNonce(info["last-hash"], who, t)), Cl.none()], who);
    expect(r.result).toBeOk(expect.anything());
    got.push(v(r.result).height);
  }
  simnet.mineEmptyBlocks(10);
  for (const id of got) expect(call(CORE, "claim-cart", [U(id)], who).result).toBeOk(expect.anything());
}
const route = () => expect(call(HAM, "set-dev-wallet", [Cl.principal(BURNP)], deployer).result).toBeOk(Cl.bool(true));
// burner never keeps HAMR after a shop tx; its STX balance is reserve + whatever is waiting for flush
const burnerClean = () => expect(hamr(BURNP)).toBe(0n);

beforeEach(() => {
  expect(call(CORE, "configure-mining", [U(210000), U(2016), U(10), U(400000n * ONE), U(POW_LIMIT)], deployer).result).toBeOk(Cl.bool(true));
  expect(call(CORE, "configure-guard", [U(0), U(144), U(5)], deployer).result).toBeOk(Cl.bool(true));
});

describe("admin surface", () => {
  it("no function in the three new contracts can move a player's assets; only owner can pause / set prices / buyback", () => {
    const ifs = simnet.getContractsInterfaces();
    const pub = (n: string) => ifs.get(`${deployer}.${n}`)!.functions.filter((f: any) => f.access === "public").map((f: any) => f.name).sort();
    expect(pub(BURN)).toEqual(["buyback-burn", "flush", "set-dev-wallet", "settle-hamr", "settle-stx"]);
    expect(pub(SHOP)).toEqual(["buy-hammer", "buy-skin", "set-paused", "upgrade-with-hamr", "upgrade-with-stx"]);
    expect(pub(ITEMS)).toEqual(["buy-bubble", "buy-cover", "buy-rename-cards", "set-cover", "set-paused", "set-prices", "use-cover", "use-rename-card"]);
    for (const [c, fn, args] of [[SHOP, "set-paused", [Cl.bool(true)]], [ITEMS, "set-paused", [Cl.bool(true)]], [ITEMS, "set-prices", [U(1), U(1), U(144)]],
      [BURN, "set-dev-wallet", [Cl.principal(A)]], [BURN, "buyback-burn", [U(1), U(1)]]] as any)
      expect(call(c, fn, args, A).result).toBeErr(expect.anything());
    // settle is shop-only: a direct call (even by the owner) is refused
    expect(call(BURN, "settle-hamr", [U(1), U(0)], deployer).result).toBeErr(U(1000));
    expect(call(BURN, "settle-stx", [U(1), U(0)], A).result).toBeErr(U(1000));
  });
  it("shop refuses while hamr2-hammer's dev wallet is not the burner", () => {
    mineHamr(A, 1);
    expect(call(SHOP, "upgrade-with-hamr", [U(H(100))], A).result).toBeErr(U(1102));
    expect(ro(SHOP, "is-routed")).toBe(false);
    route();
    expect(ro(SHOP, "is-routed")).toBe(true);
  });
});

describe("hamr3-shop: upgrades and skins", () => {
  it("HAMR upgrade: 50% burned (total-burned + burned-by burner), 50% to dev; level set in hamr2-hammer (core sees it)", () => {
    mineHamr(A, 1); route();
    const s0 = supply(), a0 = hamr(A), d0 = hamr(deployer);
    const r = call(SHOP, "upgrade-with-hamr", [U(H(100))], A);
    expect(r.result).toBeOk(Cl.tuple({ level: U(2), paid: U(H(100)), burned: U(H(50)), dev: U(H(50)) }));
    expect(hamr(A)).toBe(a0 - H(100));
    expect(hamr(deployer)).toBe(d0 + H(50));
    const s1 = supply();
    expect(s1.burned - s0.burned).toBe(H(50));
    expect(s0.circulating - s1.circulating).toBe(H(50));
    expect(s1.mined).toBe(s0.mined); // nothing minted
    expect(s1["max-supply"]).toBe(2_100_000_000_000_000n);
    expect(ro(TOK, "get-burned-by", [Cl.principal(BURNP)])).toBe(H(50));
    expect(ro(HAM, "get-level", [Cl.principal(A)])).toBe(2n);
    expect(ro(HAM, "get-multiplier", [Cl.principal(A)])).toBe(150n);
    expect(ro(BURN, "get-stats")["burned-direct"]).toBe(H(50));
    burnerClean();
    // price guard still enforced by hamr2-hammer
    expect(call(SHOP, "upgrade-with-hamr", [U(H(299))], A).result).toBeErr(U(215));
  });
  it("odd amounts: burn takes the rounding unit, dev gets floor half", () => {
    mineHamr(A, 1); route();
    expect(call(HAM, "set-price", [U(2), U(101), U(11)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(SHOP, "upgrade-with-hamr", [U(101)], A).result).toBeOk(Cl.tuple({ level: U(2), paid: U(101), burned: U(51), dev: U(50) }));
    burnerClean();
  });
  it("STX upgrade and skins: 50% into the buyback reserve, 50% to dev", () => {
    mineHamr(A, 1); route();
    const d0 = stx(deployer), a0 = stx(A);
    expect(call(SHOP, "upgrade-with-stx", [U(10_000000)], A).result).toBeOk(Cl.tuple({ level: U(2), paid: U(10_000000), buyback: U(5_000000), dev: U(5_000000) }));
    expect(call(SHOP, "buy-skin", [U(3), U(8_000000)], A).result).toBeOk(Cl.tuple({ skin: U(3), paid: U(8_000000), buyback: U(4_000000), dev: U(4_000000) }));
    expect(stx(A)).toBe(a0 - 18_000000n);
    expect(stx(deployer)).toBe(d0 + 9_000000n);
    expect(ro(BURN, "get-stats")["stx-reserve"]).toBe(9_000000n);
    expect(stx(BURNP)).toBe(9_000000n);
    expect(ro(HAM, "get-skin", [Cl.principal(A)])).toBe(3n);
    expect(ro(HAM, "has-skin", [Cl.principal(A), U(3)])).toBe(true);
    // skins still switch directly on hamr2-hammer
    expect(call(HAM, "use-skin", [U(0)], A).result).toBeOk(Cl.bool(true));
    // reserve cannot be flushed to dev
    expect(call(BURN, "flush", [], B).result).toBeErr(U(1004));
  });
  it("shop pause stops purchases only; listing cancel and skin switch still work on hamr2-hammer", () => {
    mineHamr(A, 1); route();
    expect(call(HAM, "list-hammer", [U(H(10)), Cl.bool(false)], A).result).toBeOk(expect.anything());
    expect(call(SHOP, "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(SHOP, "upgrade-with-hamr", [U(H(100))], A).result).toBeErr(U(1101));
    expect(call(SHOP, "buy-hammer", [U(1), U(H(10)), Cl.bool(false)], B).result).toBeErr(U(1101));
    expect(call(HAM, "cancel-listing", [], A).result).toBeOk(Cl.bool(true));
    expect(call(HAM, "use-skin", [U(0)], A).result).toBeOk(Cl.bool(true));
  });
});

describe("hamr3-shop: hammer resale 5% fee", () => {
  it("HAMR sale: fee 100% burned, seller gets 95%, NFT moves; dev gets nothing", () => {
    mineHamr(A, 1); route();
    join(B); // B claims a hammer, then sells it
    const idB = ro(HAM, "get-hammer-info", [Cl.principal(B)]).id;
    expect(call(HAM, "list-hammer", [U(H(200)), Cl.bool(false)], B).result).toBeOk(U(idB));
    join(C);
    // C already has a hammer -> refused by hamr2-hammer (one hammer per account)
    expect(call(SHOP, "buy-hammer", [U(idB), U(H(200)), Cl.bool(false)], C).result).toBeErr(U(210));
    // wrong expected price -> refused
    expect(call(SHOP, "buy-hammer", [U(idB), U(H(199)), Cl.bool(false)], C).result).toBeErr(U(215));
    // fresh member D without hammer buys B's hammer with HAMR
    const D = accounts.get("wallet_4")!;
    expect(call("mine-referral", "bind-code", [Cl.stringAscii("GENESIS")], D).result).toBeOk(expect.anything());
    expect(call(TOK, "transfer", [U(H(1000)), Cl.principal(A), Cl.principal(D), Cl.none()], A).result).toBeOk(Cl.bool(true));
    const s0 = supply(), b0 = hamr(B), dv0 = hamr(deployer), d0 = hamr(D);
    const r = call(SHOP, "buy-hammer", [U(idB), U(H(200)), Cl.bool(false)], D);
    expect(r.result).toBeOk(Cl.tuple({ fee: U(H(10)), "to-seller": U(H(190)), burned: U(H(10)), buyback: U(0) }));
    expect(hamr(D)).toBe(d0 - H(200));
    expect(hamr(B)).toBe(b0 + H(190));
    expect(hamr(deployer)).toBe(dv0);
    expect(supply().burned - s0.burned).toBe(H(10));
    expect(ro(HAM, "get-hammer-info", [Cl.principal(D)]).id).toBe(idB);
    expect(ro(HAM, "get-level", [Cl.principal(B)])).toBe(0n);
    burnerClean();
  });
  it("STX sale: fee 100% into the buyback reserve", () => {
    mineHamr(A, 1); route();
    join(B);
    const idB = ro(HAM, "get-hammer-info", [Cl.principal(B)]).id;
    expect(call(HAM, "list-hammer", [U(20_000000), Cl.bool(true)], B).result).toBeOk(U(idB));
    const D = accounts.get("wallet_4")!;
    expect(call("mine-referral", "bind-code", [Cl.stringAscii("GENESIS")], D).result).toBeOk(expect.anything());
    const b0 = stx(B), dv0 = stx(deployer);
    expect(call(SHOP, "buy-hammer", [U(idB), U(20_000000), Cl.bool(true)], D).result)
      .toBeOk(Cl.tuple({ fee: U(1_000000), "to-seller": U(19_000000), burned: U(0), buyback: U(1_000000) }));
    expect(stx(B)).toBe(b0 + 19_000000n);
    expect(stx(deployer)).toBe(dv0);
    expect(ro(BURN, "get-stats")["stx-reserve"]).toBe(1_000000n);
  });
  it("tiny sale whose 5% fee rounds to 0 still goes through (nothing to settle)", () => {
    mineHamr(A, 1); route();
    join(B);
    const idB = ro(HAM, "get-hammer-info", [Cl.principal(B)]).id;
    expect(call(HAM, "list-hammer", [U(19), Cl.bool(false)], B).result).toBeOk(U(idB));
    const D = accounts.get("wallet_4")!;
    expect(call("mine-referral", "bind-code", [Cl.stringAscii("GENESIS")], D).result).toBeOk(expect.anything());
    expect(call(TOK, "transfer", [U(H(1)), Cl.principal(A), Cl.principal(D), Cl.none()], A).result).toBeOk(Cl.bool(true));
    expect(call(SHOP, "buy-hammer", [U(idB), U(19), Cl.bool(false)], D).result)
      .toBeOk(Cl.tuple({ fee: U(0), "to-seller": U(19), burned: U(0), buyback: U(0) }));
  });
});

describe("hamr3-burner: unattributed income, flush, buyback", () => {
  it("raid/shield dev third still reaches dev 100% via flush (1/3 split unchanged); direct hammer calls are not burned", () => {
    mineHamr(A, 1); route();
    const s0 = supply();
    expect(call(CORE, "buy-shield", [U(H(5))], A).result).toBeOk(expect.anything()); // 5 HAMR: 1/3 burn, 1/3 pool, 1/3 dev(=burner)
    const third = H(5) / 3n;
    expect(supply().burned - s0.burned).toBe(third); // core's own 1/3 burn, nothing extra
    expect(hamr(BURNP)).toBe(third);
    // old client: direct upgrade on hamr2-hammer -> 100% lands in burner, NOT burned
    expect(call(HAM, "upgrade-with-mine", [U(H(100))], A).result).toBeOk(U(2));
    expect(supply().burned - s0.burned).toBe(third);
    const d0 = hamr(deployer);
    expect(call(BURN, "flush", [], C).result).toBeOk(Cl.tuple({ hamr: U(third + H(100)), stx: U(0) }));
    expect(hamr(deployer)).toBe(d0 + third + H(100));
    burnerClean();
  });
  it("flush never touches the STX buyback reserve", () => {
    mineHamr(A, 1); route();
    expect(call(SHOP, "buy-skin", [U(1), U(5_000000)], A).result).toBeOk(expect.anything()); // 2.5 STX reserved
    expect(call(HAM, "buy-skin", [U(2), U(5_000000)], A).result).toBeOk(expect.anything()); // direct: 5 STX unattributed
    expect(call(BURN, "flush", [], B).result).toBeOk(Cl.tuple({ hamr: U(0), stx: U(5_000000) }));
    expect(stx(BURNP)).toBe(2_500000n);
    expect(ro(BURN, "get-stats")["stx-reserve"]).toBe(2_500000n);
  });
  it("buyback-burn: owner spends reserve STX on hamr3-market, all bought HAMR is burned; can't exceed reserve", () => {
    mineHamr(A, 1); route();
    expect(call(MKT, "add-liquidity-stx", [U(H(100000)), U(10_000_000_000n), U(1)], A).result).toBeOk(expect.anything());
    expect(call(SHOP, "upgrade-with-stx", [U(10_000000)], A).result).toBeOk(expect.anything()); // 5 STX reserve
    expect(call(BURN, "buyback-burn", [U(5_000001), U(1)], deployer).result).toBeErr(U(1003));
    const s0 = supply();
    const r = call(BURN, "buyback-burn", [U(5_000000), U(1)], deployer);
    expect(r.result).toBeOk(expect.anything());
    const got = v(r.result).burned as bigint;
    expect(got).toBeGreaterThan(H(40)); // ~49.5 HAMR at 1000 HAMR/STX minus 1% fee & slippage
    expect(supply().burned - s0.burned).toBe(got);
    expect(ro(BURN, "get-stats")["stx-reserve"]).toBe(0n);
    expect(ro(BURN, "get-stats")["burned-buyback"]).toBe(got);
    expect(stx(BURNP)).toBe(0n);
    burnerClean();
    // slippage guard: min-out too high fails and reserve is kept
    expect(call(SHOP, "upgrade-with-stx", [U(30_000000)], A).result).toBeOk(expect.anything());
    expect(call(BURN, "buyback-burn", [U(15_000000), U(H(100000))], deployer).result).toBeErr(expect.anything());
    expect(ro(BURN, "get-stats")["stx-reserve"]).toBe(15_000000n);
  });
});

describe("hamr3-items: HAMR-only, 100% burned by the buyer", () => {
  it("rename cards: burn 2 HAMR each, buyer's burned-by grows, use decrements", () => {
    mineHamr(A, 1);
    const s0 = supply(), a0 = hamr(A), dv0 = hamr(deployer);
    expect(call(ITEMS, "use-rename-card", [], A).result).toBeErr(U(1204));
    expect(call(ITEMS, "buy-rename-cards", [U(3), U(H(2))], A).result).toBeOk(U(3));
    expect(hamr(A)).toBe(a0 - H(6));
    expect(hamr(deployer)).toBe(dv0);
    expect(supply().burned - s0.burned).toBe(H(6));
    expect(ro(TOK, "get-burned-by", [Cl.principal(A)])).toBe(H(6));
    expect(call(ITEMS, "use-rename-card", [], A).result).toBeOk(U(1));
    const it = ro(ITEMS, "get-items", [Cl.principal(A)]);
    expect(it["rename-owned"]).toBe(2n);
    expect(it["rename-used"]).toBe(1n);
    expect(call(ITEMS, "buy-rename-cards", [U(11), U(H(2))], A).result).toBeErr(U(1202));
    expect(call(ITEMS, "buy-rename-cards", [U(1), U(H(1))], A).result).toBeErr(U(1203));
  });
  it("color bubble: extends from current expiry; covers owned once and switchable", () => {
    mineHamr(A, 1);
    const r1 = call(ITEMS, "buy-bubble", [U(1), U(H(3))], A);
    const until1 = v(r1.result) as bigint;
    const r2 = call(ITEMS, "buy-bubble", [U(2), U(H(3))], A);
    expect(v(r2.result)).toBe(until1 + 2016n);
    expect(ro(ITEMS, "get-items", [Cl.principal(A)])["bubble-active"]).toBe(true);
    expect(call(ITEMS, "buy-cover", [U(4), U(H(10))], A).result).toBeOk(U(4));
    expect(call(ITEMS, "buy-cover", [U(4), U(H(10))], A).result).toBeErr(U(1206));
    expect(call(ITEMS, "buy-cover", [U(9), U(H(10))], A).result).toBeErr(U(1205));
    expect(call(ITEMS, "use-cover", [U(2)], A).result).toBeErr(U(1205));
    expect(call(ITEMS, "use-cover", [U(0)], A).result).toBeOk(Cl.bool(true));
    expect(ro(ITEMS, "get-burn-stats")).toEqual({ total: H(9 + 10), rename: 0n, bubble: H(9), cover: H(10) });
  });
  it("insufficient balance fails atomically; pause blocks buys but not use", () => {
    mineHamr(A, 1);
    expect(call(ITEMS, "buy-rename-cards", [U(1), U(H(2))], A).result).toBeOk(U(1));
    expect(call(ITEMS, "buy-cover", [U(1), U(H(5))], C).result).toBeErr(expect.anything()); // C has no HAMR
    expect(ro(ITEMS, "has-cover", [Cl.principal(C), U(1)])).toBe(false);
    expect(call(ITEMS, "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(ITEMS, "buy-bubble", [U(1), U(H(3))], A).result).toBeErr(U(1201));
    expect(call(ITEMS, "use-rename-card", [], A).result).toBeOk(U(1));
    // prices: owner can change within caps
    expect(call(ITEMS, "set-prices", [U(H(101)), U(1), U(144)], deployer).result).toBeErr(U(1202));
    expect(call(ITEMS, "set-cover", [U(5), U(H(6))], deployer).result).toBeOk(Cl.bool(true));
    expect(ro(ITEMS, "get-cover-price", [U(5)])).toBe(H(6));
  });
});
