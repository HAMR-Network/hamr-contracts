// HAMR-only skins (2026-12-11): hamr3-skins (50% burned by the buyer, 50% to dev), STX skin path parked on hamr2-hammer.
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
const SK = "hamr3-skins";
const park = () => { for (const s of [1, 2, 3, 4]) expect(call(HAM, "set-skin-price", [U(s), U(10n ** 18n)], deployer).result).toBeOk(Cl.bool(true)); };

describe("hamr3-skins", () => {
  it("admin surface: only buy / use / owner price+pause; non-owner refused", () => {
    const ifs = simnet.getContractsInterfaces();
    const pub = ifs.get(`${deployer}.${SK}`)!.functions.filter((f: any) => f.access === "public").map((f: any) => f.name).sort();
    expect(pub).toEqual(["buy-skin-with-hamr", "set-paused", "set-skin-price", "use-skin"]);
    expect(call(SK, "set-skin-price", [U(1), U(1)], A).result).toBeErr(U(1300));
    expect(call(SK, "set-paused", [Cl.bool(true)], A).result).toBeErr(U(1300));
    expect(call(SK, "set-skin-price", [U(9), U(1)], deployer).result).toBeErr(U(1302));
    expect(call(SK, "set-skin-price", [U(1), U(H(1001))], deployer).result).toBeErr(U(1302));
  });
  it("buy with HAMR: 50% burned by buyer (total-burned + burned-by buyer), 50% to burner's dev wallet, auto-equipped", () => {
    mineHamr(A, 1); route();
    const s0 = supply(), a0 = hamr(A), d0 = hamr(deployer), bb0 = ro(TOK, "get-burned-by", [Cl.principal(A)]) as bigint;
    const r = call(SK, "buy-skin-with-hamr", [U(4), U(H(30))], A);
    expect(r.result).toBeOk(Cl.tuple({ skin: U(4), paid: U(H(30)), burned: U(H(15)), dev: U(H(15)) }));
    expect(hamr(A)).toBe(a0 - H(30));
    expect(hamr(deployer)).toBe(d0 + H(15));
    expect(supply().burned).toBe(s0.burned + H(15));
    expect(ro(TOK, "get-burned-by", [Cl.principal(A)])).toBe(bb0 + H(15));
    expect(hamr(BURNP)).toBe(0n);
    expect(ro(SK, "get-skin", [Cl.principal(A)])).toBe(4n);
    expect(ro(SK, "has-skin", [Cl.principal(A), U(4)])).toBe(true);
    const st = ro(SK, "get-stats");
    expect(st.burned).toBe(H(15)); expect(st.dev).toBe(H(15)); expect(st.sold).toBe(1n);
    // no STX moved
    const ev = r.events.map((e: any) => e.event);
    expect(ev).not.toContain("stx_transfer_event");
    expect(ev).toContain("ft_burn_event");
    // owned -> refused; price guard; unknown skin
    expect(call(SK, "buy-skin-with-hamr", [U(4), U(H(30))], A).result).toBeErr(U(1305));
    expect(call(SK, "buy-skin-with-hamr", [U(3), U(H(19))], A).result).toBeErr(U(1303));
    expect(call(SK, "buy-skin-with-hamr", [U(5), U(H(99))], A).result).toBeErr(U(1304));
  });
  it("odd amount: burn takes the extra unit; dev wallet follows hamr3-burner.set-dev-wallet", () => {
    mineHamr(A, 1);
    expect(call(SK, "set-skin-price", [U(5), U(3)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(BURN, "set-dev-wallet", [Cl.principal(C)], deployer).result).toBeOk(Cl.bool(true));
    const c0 = hamr(C);
    expect(call(SK, "buy-skin-with-hamr", [U(5), U(3)], A).result).toBeOk(Cl.tuple({ skin: U(5), paid: U(3), burned: U(2), dev: U(1) }));
    expect(hamr(C)).toBe(c0 + 1n);
  });
  it("not enough HAMR: nothing happens", () => {
    join(B);
    const s0 = supply();
    expect(call(SK, "buy-skin-with-hamr", [U(1), U(H(12))], B).result).toBeErr(U(1));
    expect(ro(SK, "has-skin", [Cl.principal(B), U(1)])).toBe(false);
    expect(supply().burned).toBe(s0.burned);
  });
  it("STX skin owners keep their skin; parked STX path refuses; use-skin syncs hamr2-hammer for legacy skins", () => {
    mineHamr(A, 1); route();
    expect(call(SHOP, "buy-skin", [U(1), U(5_000000)], A).result).toBeOk(expect.anything()); // bought with STX before the switch
    park();
    expect(call(SHOP, "buy-skin", [U(2), U(5_000000)], A).result).toBeErr(U(215));
    expect(call(HAM, "buy-skin", [U(2), U(5_000000)], A).result).toBeErr(U(215));
    expect(ro(SK, "has-skin", [Cl.principal(A), U(1)])).toBe(true);
    expect(ro(SK, "get-skin", [Cl.principal(A)])).toBe(1n); // falls back to hamr2-hammer's pick
    expect(call(SK, "buy-skin-with-hamr", [U(1), U(H(12))], A).result).toBeErr(U(1305)); // already owned (STX)
    expect(call(SK, "buy-skin-with-hamr", [U(2), U(H(12))], A).result).toBeOk(expect.anything());
    expect(ro(SK, "get-skin", [Cl.principal(A)])).toBe(2n);
    expect(ro(HAM, "get-skin", [Cl.principal(A)])).toBe(1n); // HAMR skin not mirrored to hamr2-hammer
    expect(call(SK, "use-skin", [U(1)], A).result).toBeOk(Cl.bool(true));
    expect(ro(SK, "get-skin", [Cl.principal(A)])).toBe(1n);
    expect(ro(HAM, "get-skin", [Cl.principal(A)])).toBe(1n);
    expect(call(SK, "use-skin", [U(0)], A).result).toBeOk(Cl.bool(true));
    expect(ro(HAM, "get-skin", [Cl.principal(A)])).toBe(0n);
    expect(call(SK, "use-skin", [U(3)], A).result).toBeErr(U(1304));
  });
  it("pause stops buying only; switching still works", () => {
    mineHamr(A, 1);
    expect(call(SK, "buy-skin-with-hamr", [U(1), U(H(12))], A).result).toBeOk(expect.anything());
    expect(call(SK, "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(SK, "buy-skin-with-hamr", [U(2), U(H(12))], A).result).toBeErr(U(1301));
    expect(call(SK, "use-skin", [U(0)], A).result).toBeOk(Cl.bool(true));
    expect(call(SK, "use-skin", [U(1)], A).result).toBeOk(Cl.bool(true));
  });
  it("price table", () => {
    const t = ro(SK, "get-skin-table");
    expect(t.slice(0, 4).map((r: any) => r.hamr)).toEqual([H(12), H(12), H(20), H(30)]);
    expect(t[4].hamr).toBe(0n);
  });
});
