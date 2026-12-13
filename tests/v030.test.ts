// v0.3.0 HAMR use cases (2026-12-12): hamr3-chat (horn / pin, 100% burned by the buyer) and hamr3-pass (monthly season
// pass, 50% burned by the buyer + 50% to the dev wallet, cosmetic rewards only).
import { describe, expect, it, beforeEach } from "vitest";
import { Cl } from "@stacks/transactions";
import { createHash } from "node:crypto";
import { v, ONE, POW_LIMIT, findNonce } from "./helpers";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!;
const A = accounts.get("wallet_1")!;
const B = accounts.get("wallet_2")!;
const C = accounts.get("wallet_3")!;
const TOK = "hamr2-token", HAM = "hamr2-hammer", CORE = "hamr2-core", BURN = "hamr3-burner", CHAT = "hamr3-chat", PASS = "hamr3-pass";
const call = (c: string, fn: string, args: any[], s: string) => simnet.callPublicFn(c, fn, args, s);
const ro = (c: string, fn: string, args: any[] = []) => v(simnet.callReadOnlyFn(c, fn, args, deployer).result);
const hamr = (w: string) => ro(TOK, "get-balance", [Cl.principal(w)]) as bigint;
const supply = () => ro(TOK, "get-supply-info");
const U = Cl.uint;
const H = (n: number | bigint) => BigInt(n) * ONE;
const sha = (s: string) => createHash("sha256").update(Buffer.from(s, "utf8")).digest();

function join(who: string) {
  if (!v(simnet.callReadOnlyFn("mine-referral", "is-member", [Cl.principal(who)], deployer).result))
    expect(call("mine-referral", "bind-code", [Cl.stringAscii("GENESIS")], who).result).toBeOk(expect.anything());
  if ((ro(HAM, "get-level", [Cl.principal(who)]) as bigint) === 0n) expect(call(HAM, "claim", [], who).result).toBeOk(expect.anything());
}
function mine(who: string, blocks: number, claim = true) {
  join(who);
  const got = [] as bigint[];
  for (let i = 0; i < blocks; i++) {
    const info = ro(CORE, "get-mining-info");
    const t = ro(CORE, "effective-target", [Cl.principal(who)]) as bigint;
    const r = call(CORE, "mine", [U(findNonce(info["last-hash"], who, t)), Cl.none()], who);
    expect(r.result).toBeOk(expect.anything());
    got.push(v(r.result).height);
  }
  if (claim) { simnet.mineEmptyBlocks(31); for (const id of got) expect(call(CORE, "claim-cart", [U(id)], who).result).toBeOk(expect.anything()); }
}
const blockTime = () => ro(PASS, "get-stats").season as bigint;

beforeEach(() => {
  expect(call(CORE, "configure-mining", [U(210000), U(2016), U(10), U(50n * ONE), U(POW_LIMIT)], deployer).result).toBeOk(Cl.bool(true));
  expect(call(CORE, "configure-guard", [U(0), U(144), U(5)], deployer).result).toBeOk(Cl.bool(true));
});

describe("hamr3-chat (horn / pin)", () => {
  it("public surface: buy + owner prices/pause only; non-owner refused; price caps", () => {
    const pub = simnet.getContractsInterfaces().get(`${deployer}.${CHAT}`)!.functions.filter((f: any) => f.access === "public").map((f: any) => f.name).sort();
    expect(pub).toEqual(["buy", "set-paused", "set-prices"]);
    expect(call(CHAT, "set-prices", [U(1), U(1)], A).result).toBeErr(U(1400));
    expect(call(CHAT, "set-paused", [Cl.bool(true)], A).result).toBeErr(U(1400));
    expect(call(CHAT, "set-prices", [U(H(101)), U(1)], deployer).result).toBeErr(U(1402));
    expect(call(CHAT, "set-prices", [U(0), U(1)], deployer).result).toBeErr(U(1402));
  });
  it("horn: buyer burns 100% (total-burned + burned-by), receipt bound to sha256(text); pin same; nothing to dev", () => {
    mine(A, 1);
    const s0 = supply(), a0 = hamr(A), d0 = hamr(deployer), bb0 = ro(TOK, "get-burned-by", [Cl.principal(A)]) as bigint;
    const h = sha("hello everyone 🔨");
    const r = call(CHAT, "buy", [U(1), Cl.buffer(h), U(H(5))], A);
    expect(r.result).toBeOk(Cl.tuple({ id: U(1), kind: U(1), burned: U(H(5)) }));
    expect(hamr(A)).toBe(a0 - H(5));
    expect(hamr(deployer)).toBe(d0);
    expect(supply().burned).toBe(s0.burned + H(5));
    expect(ro(TOK, "get-burned-by", [Cl.principal(A)])).toBe(bb0 + H(5));
    const ev = r.events.map((e: any) => e.event);
    expect(ev).toContain("ft_burn_event"); expect(ev).not.toContain("ft_transfer_event"); expect(ev).not.toContain("stx_transfer_event");
    const rc = ro(CHAT, "get-receipt", [U(1)]);
    expect(rc.who).toBe(A); expect(rc.kind).toBe(1n); expect(rc.hash).toBe(h.toString("hex")); expect(rc.price).toBe(H(5));
    expect(call(CHAT, "buy", [U(2), Cl.buffer(sha("pin me")), U(H(3))], A).result).toBeOk(Cl.tuple({ id: U(2), kind: U(2), burned: U(H(3)) }));
    const cf = ro(CHAT, "get-config");
    expect(cf.burned).toBe(H(8)); expect(cf["burned-horn"]).toBe(H(5)); expect(cf["burned-pin"]).toBe(H(3)); expect(cf["last-id"]).toBe(2n);
  });
  it("guards: bad kind, price changed, not enough HAMR, pause", () => {
    mine(A, 1); join(B);
    expect(call(CHAT, "buy", [U(3), Cl.buffer(sha("x")), U(H(5))], A).result).toBeErr(U(1402));
    expect(call(CHAT, "buy", [U(1), Cl.buffer(sha("x")), U(H(4))], A).result).toBeErr(U(1403));
    const s0 = supply();
    expect(call(CHAT, "buy", [U(1), Cl.buffer(sha("x")), U(H(5))], B).result).toBeErr(U(1)); // B has no HAMR
    expect(supply().burned).toBe(s0.burned);
    expect(call(CHAT, "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(CHAT, "buy", [U(1), Cl.buffer(sha("x")), U(H(5))], A).result).toBeErr(U(1401));
    expect(call(CHAT, "set-paused", [Cl.bool(false)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(CHAT, "set-prices", [U(H(2)), U(H(1))], deployer).result).toBeOk(Cl.bool(true));
    expect(call(CHAT, "buy", [U(1), Cl.buffer(sha("x")), U(H(5))], A).result).toBeOk(Cl.tuple({ id: U(1), kind: U(1), burned: U(H(2)) }));
  });
});

describe("hamr3-pass (season pass)", () => {
  it("season-at = YYYYMM in UTC+8 (month and year boundaries, leap years)", () => {
    const s = (iso: string) => ro(PASS, "season-at", [U(Math.floor(Date.parse(iso) / 1000))]);
    expect(s("2026-12-12T03:50:00Z")).toBe(202612n);
    expect(s("2026-12-31T15:59:59Z")).toBe(202612n);
    expect(s("2026-12-31T16:00:00Z")).toBe(202701n); // 2027-01-01 00:00 UTC+8
    expect(s("2027-01-31T16:00:00Z")).toBe(202702n);
    expect(s("2028-02-29T12:00:00Z")).toBe(202802n);
    expect(s("2028-02-29T16:00:00Z")).toBe(202803n);
    expect(s("2000-02-29T00:00:00Z")).toBe(200002n);
    expect(s("2100-03-01T00:00:00Z")).toBe(210003n);
    expect(s("1970-01-01T00:00:00Z")).toBe(197001n);
    // every day for 4 years matches JS
    for (let d = Date.parse("2026-01-01T00:00:00Z"); d < Date.parse("2030-01-01T00:00:00Z"); d += 86400000 * 7) {
      const t = new Date(d + 8 * 3600000);
      expect(s(new Date(d).toISOString())).toBe(BigInt(t.getUTCFullYear() * 100 + t.getUTCMonth() + 1));
    }
  });
  it("public surface + admin limits", () => {
    const pub = simnet.getContractsInterfaces().get(`${deployer}.${PASS}`)!.functions.filter((f: any) => f.access === "public").map((f: any) => f.name).sort();
    expect(pub).toEqual(["buy-pass", "claim-tier", "equip", "set-paused", "set-price", "set-season-tiers"]);
    expect(call(PASS, "set-price", [U(1)], A).result).toBeErr(U(1500));
    expect(call(PASS, "set-price", [U(H(1001))], deployer).result).toBeErr(U(1502));
    const cur = blockTime();
    expect(call(PASS, "set-season-tiers", [U(cur), U(1), U(1), U(0)], deployer).result).toBeErr(U(1502)); // not the current season
    expect(call(PASS, "set-season-tiers", [U(cur + 1n), U(1), U(1), U(0)], A).result).toBeErr(U(1500));
    expect(call(PASS, "set-season-tiers", [U(cur + 1n), U(1), U(1), U(0)], deployer).result).toBeOk(Cl.bool(true));
  });
  it("buy: 50% burned by buyer + 50% to the dev wallet (follows hamr3-burner); one pass per season; needs a hammer", () => {
    mine(A, 1); join(B);
    const s0 = supply(), a0 = hamr(A), d0 = hamr(deployer);
    const r = call(PASS, "buy-pass", [U(H(20))], A);
    expect(r.result).toBeOk(Cl.tuple({ season: U(blockTime()), paid: U(H(20)), burned: U(H(10)), dev: U(H(10)) }));
    expect(hamr(A)).toBe(a0 - H(20)); expect(hamr(deployer)).toBe(d0 + H(10)); expect(supply().burned).toBe(s0.burned + H(10));
    expect(call(PASS, "buy-pass", [U(H(20))], A).result).toBeErr(U(1504));
    // price guard, odd price split, dev wallet change
    expect(call(PASS, "set-price", [U(3)], deployer).result).toBeOk(Cl.bool(true));
    expect(call(BURN, "set-dev-wallet", [Cl.principal(C)], deployer).result).toBeOk(Cl.bool(true));
    mine(B, 1);
    expect(call(PASS, "buy-pass", [U(2)], B).result).toBeErr(U(1503));
    const c0 = hamr(C);
    expect(call(PASS, "buy-pass", [U(3)], B).result).toBeOk(Cl.tuple({ season: U(blockTime()), paid: U(3), burned: U(2), dev: U(1) }));
    expect(hamr(C)).toBe(c0 + 1n);
    // no hammer
    const st = ro(PASS, "get-stats"); expect(st.sold).toBe(2n); expect(st["sold-this-season"]).toBe(2n);
  });
  it("no hammer -> refused; pause stops buying only (claim + equip still work)", () => {
    expect(call(PASS, "buy-pass", [U(H(20))], C).result).toBeErr(U(1509));
    mine(A, 12);
    expect(call(PASS, "buy-pass", [U(H(20))], A).result).toBeOk(expect.anything());
    mine(A, 10, false);
    expect(call(PASS, "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    mine(B, 2);
    expect(call(PASS, "buy-pass", [U(H(20))], B).result).toBeErr(U(1501));
    expect(call(PASS, "claim-tier", [U(1)], A).result).toBeOk(expect.anything());
    expect(call(PASS, "equip", [U(0), U(0), U(0)], A).result).toBeOk(expect.anything());
  });
  it("progress counts only blocks / check-ins after buying; tiers claim in order of goals; cosmetics only (no token moves)", () => {
    mine(A, 5); // before the pass: not counted
    expect(call(PASS, "buy-pass", [U(H(20))], A).result).toBeOk(expect.anything());
    let p = ro(PASS, "get-progress", [Cl.principal(A)]);
    expect(p["has-pass"]).toBe(true); expect(p.blocks).toBe(0n); expect(p.claimed).toBe(0n);
    expect(call(PASS, "claim-tier", [U(1)], A).result).toBeErr(U(1506));
    mine(A, 10, false);
    p = ro(PASS, "get-progress", [Cl.principal(A)]); expect(p.blocks).toBe(10n);
    const a0 = hamr(A), s0 = supply();
    const r = call(PASS, "claim-tier", [U(1)], A);
    expect(r.result).toBeOk(Cl.tuple({ season: U(blockTime()), tier: U(1) }));
    expect(r.events.filter((e: any) => /ft_|stx_|nft_/.test(e.event))).toEqual([]); // cosmetic only
    expect(hamr(A)).toBe(a0); expect(supply().burned).toBe(s0.burned);
    expect(ro(PASS, "get-equipped", [Cl.principal(A)])).toEqual({ title: blockTime(), frame: 0n, skin: 0n });
    expect(call(PASS, "claim-tier", [U(1)], A).result).toBeErr(U(1507));
    // tier 2 needs 50 blocks AND 5 check-ins
    mine(A, 40, false);
    expect(call(PASS, "claim-tier", [U(2)], A).result).toBeErr(U(1506));
    // frame / skin not unlocked yet
    expect(call(PASS, "equip", [U(0), U(blockTime()), U(0)], A).result).toBeErr(U(1508));
    expect(call(PASS, "equip", [U(0), U(0), U(blockTime())], A).result).toBeErr(U(1508));
    expect(call(PASS, "equip", [U(202001), U(0), U(0)], A).result).toBeErr(U(1508));
    expect(call(PASS, "equip", [U(0), U(0), U(0)], A).result).toBeOk(expect.anything());
    expect(call(PASS, "claim-tier", [U(4)], A).result).toBeErr(U(1502));
    expect(call(PASS, "claim-tier", [U(1)], B).result).toBeErr(U(1505));
  });
  it("tier 2 with check-ins (day-length shortened), tier 3 skips straight when all goals met; next season resets", () => {
    expect(call(CORE, "configure-game", [U(30), U(H(1)), U(H(5)), U(100), U(5), U(10), U(H(1)), U(1)].map((x) => x), deployer).result).toBeOk(Cl.bool(true));
    mine(A, 2);
    expect(call(CORE, "fund-pool", [U(H(10))], A).result).toBeOk(Cl.bool(true));
    expect(call(PASS, "buy-pass", [U(H(20))], A).result).toBeOk(expect.anything());
    const season = blockTime();
    for (let i = 0; i < 15; i++) {
      mine(A, 10, false);
      expect(call(CORE, "checkin", [], A).result).toBeOk(expect.anything());
      simnet.mineEmptyBlocks(1);
    }
    const p = ro(PASS, "get-progress", [Cl.principal(A)]);
    expect(p.blocks).toBe(150n); expect(p.checkins).toBe(15n);
    expect(call(PASS, "claim-tier", [U(3)], A).result).toBeOk(Cl.tuple({ season: U(season), tier: U(3) }));
    expect(ro(PASS, "get-equipped", [Cl.principal(A)])).toEqual({ title: season, frame: season, skin: season });
    expect(call(PASS, "equip", [U(season), U(0), U(season)], A).result).toBeOk(expect.anything());
    // ~31 days later: new season, pass needed again, old cosmetics kept
    simnet.mineEmptyBlocks(4500);
    const s2 = blockTime();
    expect(s2).not.toBe(season);
    expect(ro(PASS, "get-progress", [Cl.principal(A)])["has-pass"]).toBe(false);
    expect(call(PASS, "claim-tier", [U(1)], A).result).toBeErr(U(1505));
    expect(call(PASS, "equip", [U(season), U(season), U(season)], A).result).toBeOk(expect.anything());
    expect(call(PASS, "buy-pass", [U(H(20))], A).result).toBeOk(Cl.tuple({ season: U(s2), paid: U(H(20)), burned: U(H(10)), dev: U(H(10)) }));
  });
  it("not enough HAMR: nothing happens", () => {
    join(B);
    const s0 = supply();
    expect(call(PASS, "buy-pass", [U(H(20))], B).result).toBeErr(U(1));
    expect(supply().burned).toBe(s0.burned);
    expect(ro(PASS, "get-pass", [Cl.principal(B), U(blockTime())])).toBe(null);
  });
});
