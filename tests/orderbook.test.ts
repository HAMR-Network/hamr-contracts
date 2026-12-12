// hamr2-orderbook: limit orders with escrow, taker fills, partial fills, cancel, fee, malicious cases.
import { describe, expect, it, beforeEach } from "vitest";
import { Cl } from "@stacks/transactions";
import { v, ONE, POW_LIMIT, findNonce } from "./helpers";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!; // owner = dev wallet
const A = accounts.get("wallet_1")!;
const B = accounts.get("wallet_2")!;
const C = accounts.get("wallet_3")!;
const TOK = "hamr2-token", HAM = "hamr2-hammer", CORE = "hamr2-core", OB = "hamr2-orderbook", SBTC = "mock-sbtc", FAKE = "fake-token";
const OBP = `${deployer}.${OB}`;
const P = (n: string) => Cl.contractPrincipal(deployer, n);
const call = (c: string, fn: string, args: any[], s: string) => simnet.callPublicFn(c, fn, args, s);
const ro = (c: string, fn: string, args: any[] = []) => v(simnet.callReadOnlyFn(c, fn, args, deployer).result);
const hamr = (w: string) => ro(TOK, "get-balance", [Cl.principal(w)]) as bigint;
const sbtc = (w: string) => ro(SBTC, "get-balance", [Cl.principal(w)]) as bigint;
const stx = (w: string) => BigInt(simnet.getAssetsMap().get("STX")!.get(w) ?? 0n);
const U = Cl.uint;
const SCALE = 10n ** 14n;
const fee = (x: bigint) => (x * 50n) / 10000n;
const qfloor = (a: bigint, p: bigint) => (a * p) / SCALE;
const qceil = (a: bigint, p: bigint) => (a * p + SCALE - 1n) / SCALE;
// price helper: quote base units per HAMR x 1e6. 0.25 STX/HAMR = 250000 uSTX * 1e6
const PX = (uPerHamr: number) => BigInt(Math.round(uPerHamr * 1e6));
const ids = (...n: number[]) => Cl.list(n.map((x) => U(x)));
const ANY = P(SBTC); // token arg ignored for the STX book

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
const sell = (who: string, price: bigint, amt: bigint, take: number[] = [], rest = true, tok = ANY, isStx = true) =>
  call(OB, "sell", [tok, Cl.bool(isStx), U(price), U(amt), ids(...take), Cl.bool(rest)], who);
const buy = (who: string, price: bigint, amt: bigint, take: number[] = [], rest = true, tok = ANY, isStx = true) =>
  call(OB, "buy", [tok, Cl.bool(isStx), U(price), U(amt), ids(...take), Cl.bool(rest)], who);
const cancel = (who: string, id: number, tok = ANY, isStx = true) => call(OB, "cancel", [tok, Cl.bool(isStx), U(id)], who);
const order = (id: number) => ro(OB, "get-order", [U(id)]);
// sum of all open escrows per (pair, buy) must equal the contract's holdings
function escrowSums() {
  const last = Number(ro(OB, "get-last-id"));
  let h = 0n, s = 0n, b = 0n;
  for (let i = 1; i <= last; i++) {
    const o = order(i); if (!o) continue;
    if (!o.buy) h += o.escrow; else if (o.pair === OBP) s += o.escrow; else b += o.escrow;
  }
  return { h, s, b };
}
function checkInvariant() {
  const e = escrowSums();
  expect(hamr(OBP)).toBe(e.h);
  expect(stx(OBP)).toBe(e.s);
  expect(sbtc(OBP)).toBe(e.b);
}

beforeEach(() => {
  expect(call(CORE, "configure-mining", [U(210000), U(2016), U(10), U(50n * ONE), U(POW_LIMIT)], deployer).result).toBeOk(Cl.bool(true));
  expect(call(CORE, "configure-guard", [U(0), U(144), U(5)], deployer).result).toBeOk(Cl.bool(true));
});

describe("hamr2-orderbook", () => {
  it("exposes only maker/taker functions plus owner whitelist/pause/fee-wallet (no escrow access)", () => {
    const ifs = simnet.getContractsInterfaces();
    const pub = ifs.get(OBP)!.functions.filter((f: any) => f.access === "public").map((f: any) => f.name).sort();
    expect(pub).toEqual(["add-pair", "buy", "cancel", "sell", "set-dev-wallet", "set-pair-enabled", "set-paused"]);
    expect(ro(OB, "get-config")["fee-bps"]).toBe(50n);
  });

  it("sell order escrows HAMR, full fill pays both sides minus 0.5% each, fee to dev wallet", () => {
    giveHamr(A, 3);
    const amt = 100n * ONE, price = PX(250000); // 0.25 STX / HAMR
    const a0 = hamr(A), aStx0 = stx(A), b0 = hamr(B), bStx0 = stx(B), dH0 = hamr(deployer), dS0 = stx(deployer);
    const r = sell(A, price, amt);
    expect(r.result).toBeOk(Cl.tuple({ filled: U(0), quote: U(0), fills: U(0), order: Cl.some(U(1)), unfilled: U(0) }));
    expect(hamr(A)).toBe(a0 - amt);
    expect(hamr(OBP)).toBe(amt);
    expect(order(1)).toMatchObject({ maker: A, buy: false, price, remaining: amt, escrow: amt });
    checkInvariant();
    // B takes it
    const q = qceil(amt, price); expect(q).toBe(25_000_000n);
    const t = buy(B, price, amt, [1], false);
    expect(t.result).toBeOk(Cl.tuple({ filled: U(amt), quote: U(q), fills: U(1), order: Cl.none(), unfilled: U(0) }));
    expect(stx(B)).toBe(bStx0 - q);
    expect(hamr(B)).toBe(b0 + amt - fee(amt));
    expect(stx(A)).toBe(aStx0 + q - fee(q));
    expect(hamr(deployer)).toBe(dH0 + fee(amt));
    expect(stx(deployer)).toBe(dS0 + fee(q));
    expect(order(1)).toBeNull();
    expect(hamr(OBP)).toBe(0n);
    checkInvariant();
  });

  it("partial fills, then the maker cancels and gets exactly the rest back", () => {
    giveHamr(A, 3);
    const amt = 120n * ONE, price = PX(300000);
    sell(A, price, amt);
    const a0 = hamr(A);
    expect(buy(B, price, 30n * ONE, [1], false).result).toBeOk(expect.anything());
    expect(order(1)).toMatchObject({ remaining: 90n * ONE, escrow: 90n * ONE });
    expect(buy(C, price, 50n * ONE, [1], false).result).toBeOk(expect.anything());
    expect(order(1)).toMatchObject({ remaining: 40n * ONE });
    checkInvariant();
    // only the maker can cancel; owner can't
    expect(cancel(B, 1).result).toBeErr(U(806));
    expect(cancel(deployer, 1).result).toBeErr(U(806));
    expect(cancel(A, 1).result).toBeOk(U(40n * ONE));
    expect(hamr(A)).toBe(a0 + 40n * ONE);
    expect(order(1)).toBeNull();
    expect(cancel(A, 1).result).toBeErr(U(805)); // no double refund
    checkInvariant();
  });

  it("buy order escrows quote rounded up; fills pay floor; dust returns to the maker when filled", () => {
    giveHamr(B, 3);
    const amt = 33n * ONE + 33333333n, price = PX(123457); // awkward numbers -> rounding
    const aStx0 = stx(A), a0 = hamr(A);
    const r = buy(A, price, amt);
    expect(r.result).toBeOk(expect.anything());
    const esc = qceil(amt, price);
    expect(stx(A)).toBe(aStx0 - esc);
    expect(stx(OBP)).toBe(esc);
    checkInvariant();
    // B sells into it in two parts
    const p1 = 10n * ONE + 1n, p2 = amt - p1;
    const b0 = hamr(B), bStx0 = stx(B), dS0 = stx(deployer), dH0 = hamr(deployer);
    expect(sell(B, price, p1, [1], false).result).toBeOk(expect.anything());
    expect(sell(B, price, p2, [1], false).result).toBeOk(expect.anything());
    const q1 = qfloor(p1, price), q2 = qfloor(p2, price);
    expect(hamr(B)).toBe(b0 - amt);
    expect(stx(B)).toBe(bStx0 + q1 - fee(q1) + q2 - fee(q2));
    expect(hamr(A)).toBe(a0 + p1 - fee(p1) + p2 - fee(p2));
    expect(stx(deployer)).toBe(dS0 + fee(q1) + fee(q2));
    expect(hamr(deployer)).toBe(dH0 + fee(p1) + fee(p2));
    // maker paid exactly q1+q2 in total (dust refunded), contract holds nothing
    expect(stx(A)).toBe(aStx0 - q1 - q2);
    expect(stx(OBP)).toBe(0n);
    expect(order(1)).toBeNull();
  });

  it("limit price is respected; crossing limit order fills then rests the remainder", () => {
    giveHamr(A, 3);
    sell(A, PX(200000), 20n * ONE); // id1 ask 0.20
    sell(A, PX(250000), 20n * ONE); // id2 ask 0.25
    // limit 0.19 cannot touch anything, no rest -> nothing to do
    expect(buy(B, PX(190000), 10n * ONE, [1, 2], false).result).toBeErr(U(809));
    // limit 0.22 buys 30: fills id1 (20) at 0.20, skips id2 (above limit), rests 10 as bid at 0.22
    const bS0 = stx(B);
    const r = buy(B, PX(220000), 30n * ONE, [1, 2], true);
    expect(r.result).toBeOk(Cl.tuple({ filled: U(20n * ONE), quote: U(qceil(20n * ONE, PX(200000))), fills: U(1), order: Cl.some(U(3)), unfilled: U(0) }));
    expect(order(1)).toBeNull();
    expect(order(2)).toMatchObject({ remaining: 20n * ONE });
    expect(order(3)).toMatchObject({ maker: B, buy: true, price: PX(220000), remaining: 10n * ONE });
    expect(stx(B)).toBe(bS0 - qceil(20n * ONE, PX(200000)) - qceil(10n * ONE, PX(220000)));
    checkInvariant();
  });

  it("enforces price-then-time priority among the orders the taker names", () => {
    giveHamr(A, 3);
    sell(A, PX(250000), 10n * ONE); // 1 worse
    sell(A, PX(200000), 10n * ONE); // 2 better
    sell(A, PX(200000), 10n * ONE); // 3 same price, newer
    expect(buy(B, PX(300000), 30n * ONE, [1, 2, 3], false).result).toBeErr(U(807)); // worse before better
    expect(buy(B, PX(300000), 30n * ONE, [3, 2, 1], false).result).toBeErr(U(807)); // newer before older at same price
    expect(buy(B, PX(300000), 30n * ONE, [2, 3, 1], false).result).toBeOk(expect.anything());
    checkInvariant();
  });

  it("skips own orders, the other side, other books and missing ids; never moves assets for them", () => {
    giveHamr(A, 3); giveHamr(B, 3);
    sell(A, PX(200000), 10n * ONE); // 1 ask STX
    buy(A, PX(150000), 10n * ONE);  // 2 bid STX
    const a0 = hamr(A), as0 = stx(A);
    // A cannot fill its own ask; id 2 is a bid (wrong side); 99 missing -> nothing filled
    expect(buy(A, PX(300000), 5n * ONE, [1, 2, 99], false).result).toBeErr(U(809));
    expect([hamr(A), stx(A)]).toEqual([a0, as0]);
    // sBTC book order cannot be taken through the STX book (and vice versa)
    expect(call(OB, "add-pair", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeOk(Cl.bool(true));
    call(SBTC, "mint", [U(10_000_000), Cl.principal(C)], C);
    expect(buy(C, PX(1000), 10n * ONE, [], true, P(SBTC), false).result).toBeOk(expect.anything()); // id3 sBTC bid
    expect(sell(B, PX(1), 10n * ONE, [3], false).result).toBeErr(U(809));           // via STX book: skipped
    expect(sell(B, PX(1), 10n * ONE, [2], false, P(SBTC), false).result).toBeErr(U(809)); // STX bid via sBTC book: skipped
    expect(sell(B, PX(1000), 10n * ONE, [3], false, P(SBTC), false).result).toBeOk(expect.anything());
    checkInvariant();
  });

  it("token books: whitelist only; fake token rejected; cancel must use the order's own asset", () => {
    giveHamr(A, 3);
    expect(sell(A, PX(1000), 10n * ONE, [], true, P(SBTC), false).result).toBeErr(U(801)); // not whitelisted yet
    expect(call(OB, "add-pair", [P(SBTC), Cl.stringAscii("sBTC")], A).result).toBeErr(U(800)); // only owner
    expect(call(OB, "add-pair", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeOk(Cl.bool(true));
    expect(call(OB, "add-pair", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeErr(U(808));
    expect(call(OB, "add-pair", [P(TOK), Cl.stringAscii("HAMR")], deployer).result).toBeErr(U(801));
    call(SBTC, "mint", [U(10_000_000), Cl.principal(B)], B);
    call(FAKE, "mint", [U(10_000_000), Cl.principal(B)], B);
    expect(buy(B, PX(1000), 10n * ONE, [], true, P(FAKE), false).result).toBeErr(U(801));
    expect(buy(B, PX(1000), 10n * ONE, [], true, P(SBTC), false).result).toBeOk(expect.anything()); // id1, escrow 10000 sats
    expect(sbtc(OBP)).toBe(qceil(10n * ONE, PX(1000)));
    // trying to cancel the sBTC bid as if it were an STX order (to pull STX escrow of others) fails
    buy(C, PX(200000), 10n * ONE); // id2 STX bid adds STX escrow
    expect(cancel(B, 1, ANY, true).result).toBeErr(U(801));
    expect(cancel(B, 1, P(FAKE), false).result).toBeErr(U(801));
    const b0 = sbtc(B);
    expect(cancel(B, 1, P(SBTC), false).result).toBeOk(U(qceil(10n * ONE, PX(1000))));
    expect(sbtc(B)).toBe(b0 + qceil(10n * ONE, PX(1000)));
    checkInvariant();
  });

  it("pause stops new orders and fills, never cancels; pair disable likewise; owner-only switches", () => {
    giveHamr(A, 3);
    sell(A, PX(200000), 10n * ONE);
    expect(call(OB, "set-paused", [Cl.bool(true)], A).result).toBeErr(U(800));
    expect(call(OB, "set-paused", [Cl.bool(true)], deployer).result).toBeOk(Cl.bool(true));
    expect(sell(A, PX(200000), 10n * ONE).result).toBeErr(U(802));
    expect(buy(B, PX(200000), 10n * ONE, [1], false).result).toBeErr(U(802));
    const a0 = hamr(A);
    expect(cancel(A, 1).result).toBeOk(U(10n * ONE));
    expect(hamr(A)).toBe(a0 + 10n * ONE);
    expect(call(OB, "set-paused", [Cl.bool(false)], deployer).result).toBeOk(Cl.bool(true));
    sell(A, PX(200000), 10n * ONE); // id 2
    expect(call(OB, "set-pair-enabled", [Cl.principal(OBP), Cl.bool(false)], deployer).result).toBeOk(Cl.bool(true));
    expect(buy(B, PX(200000), 10n * ONE, [2], false).result).toBeErr(U(802));
    expect(cancel(A, 2).result).toBeOk(U(10n * ONE));
    expect(call(OB, "set-dev-wallet", [Cl.principal(C)], A).result).toBeErr(U(800));
    checkInvariant();
  });

  it("dev wallet change redirects only future fees; makers' escrow is untouched", () => {
    giveHamr(A, 3);
    sell(A, PX(200000), 50n * ONE);
    expect(call(OB, "set-dev-wallet", [Cl.principal(C)], deployer).result).toBeOk(Cl.bool(true));
    const c0 = hamr(C);
    expect(buy(B, PX(200000), 50n * ONE, [1], false).result).toBeOk(expect.anything());
    expect(hamr(C)).toBe(c0 + fee(50n * ONE));
    checkInvariant();
  });

  it("rejects dust, zero price and unpayable orders", () => {
    giveHamr(A, 3);
    expect(sell(A, PX(200000), ONE / 100n).result).toBeErr(U(803)); // < 0.1 HAMR
    expect(sell(A, 0n, 10n * ONE).result).toBeErr(U(804));
    expect(sell(A, 1n, ONE).result).toBeErr(U(803)); // quote would be 0
    expect(buy(B, PX(200000), 10n ** 20n).result).toBeErr(U(1)); // cannot escrow more STX than owned
    expect(sell(B, PX(200000), 10n * ONE).result).toBeErr(U(1)); // B has no HAMR
    checkInvariant();
  });

  it("random sequence keeps escrow == contract holdings and fee == 0.5% of what each side received", () => {
    giveHamr(A, 6); giveHamr(B, 6);
    let seed = 7;
    const rnd = (n: number) => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed % n; };
    let devH = hamr(deployer), devS = stx(deployer);
    for (let i = 0; i < 40; i++) {
      const who = rnd(2) ? A : B, other = who === A ? B : A;
      const price = PX(150000 + rnd(100000));
      const amt = BigInt(1 + rnd(20)) * ONE / 2n;
      const last = Number(ro(OB, "get-last-id"));
      const open = [] as any[];
      for (let k = 1; k <= last; k++) { const o = order(k); if (o) open.push({ id: k, ...o }); }
      const op = rnd(3);
      if (op === 2 && open.length) {
        const mine = open.filter((o) => o.maker === who);
        if (mine.length) expect(cancel(who, mine[0].id).result).toBeOk(expect.anything());
      } else {
        const takerBuy = op === 0;
        const cands = open.filter((o) => o.maker !== who && o.buy !== takerBuy && (takerBuy ? o.price <= price : o.price >= price))
          .sort((x, y) => (takerBuy ? Number(x.price - y.price) : Number(y.price - x.price)) || x.id - y.id).slice(0, 8);
        const before = { h: hamr(deployer), s: stx(deployer) };
        const r = (takerBuy ? buy : sell)(who, price, amt, cands.map((c) => c.id), true);
        expect(r.result).toBeOk(expect.anything());
        // fee check from events
        let fh = 0n, fq = 0n;
        for (const e of r.events) if (e.event === "print_event") { const d = v(e.data.value); if (d.event === "ob-fill") { expect(d["fee-hamr"]).toBe(fee(d.hamr)); expect(d["fee-quote"]).toBe(fee(d.quote)); fh += d["fee-hamr"]; fq += d["fee-quote"]; } }
        expect(hamr(deployer) - before.h).toBe(fh);
        expect(stx(deployer) - before.s).toBe(fq);
        devH += fh; devS += fq;
      }
      checkInvariant();
    }
    expect([hamr(deployer), stx(deployer)]).toEqual([devH, devS]);
    // everyone can still exit
    const last = Number(ro(OB, "get-last-id"));
    for (let k = 1; k <= last; k++) { const o = order(k); if (o) expect(cancel(o.maker, k).result).toBeOk(expect.anything()); }
    expect([hamr(OBP), stx(OBP)]).toEqual([0n, 0n]);
  });
  it("one taker transaction can sweep 8 levels on a token book within block cost limits", () => {
    giveHamr(A, 4);
    expect(call(OB, "add-pair", [P(SBTC), Cl.stringAscii("sBTC")], deployer).result).toBeOk(Cl.bool(true));
    for (let i = 0; i < 8; i++) expect(sell(A, PX(1000 + i * 10), 2n * ONE, [], true, P(SBTC), false).result).toBeOk(expect.anything());
    call(SBTC, "mint", [U(10_000_000), Cl.principal(B)], B);
    const r = buy(B, PX(2000), 16n * ONE, [1, 2, 3, 4, 5, 6, 7, 8], false, P(SBTC), false);
    expect(r.result).toBeOk(expect.anything());
    expect(v(r.result).fills).toBe(8n);
    expect(hamr(OBP)).toBe(0n);
    checkInvariant();
  });
});
