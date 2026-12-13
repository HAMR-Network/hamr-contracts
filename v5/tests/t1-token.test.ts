// hamr7-token, hamr7-ore, hamr7-withdraw, hamr7-burner + privileged-hook / admin-phishing attacks
import { describe, expect, it, afterAll } from "vitest";
import { Cl } from "@stacks/transactions";
import { deployer, A, B, C, D, E, TOK, ORE, WD, BURNER, HAM, CORE, ATK, U, P, H, call, ro, bal, ore, ok, errOf, contract,
  drop, player, mine, advance, saveCache, saveTouched, stx } from "./lib";

afterAll(() => { saveCache(); saveTouched("t1"); });
const CAP = 14908454638970n;
// simnet is reset before every test: each test builds its own world
const base = () => ok(drop([[A, H(1000)], [B, H(1000)], [D, H(6000)]]));

describe("hamr7-token", () => {
  it("airdrop: owner only, once per address, capped, zero rejected, phishing contract rejected", () => {
    expect(errOf(call(TOK, "airdrop", [Cl.list([Cl.tuple({ to: P(A), amount: U(1) })])], A))).toBe(100);
    expect(errOf(call(ATK, "phish-airdrop", [], deployer))).toBe(100);            // owner tricked into a contract call
    expect(errOf(drop([[A, 0n]]))).toBe(102);
    ok(drop([[A, H(1000)], [B, H(1000)], [D, H(6000)]]));
    expect(errOf(drop([[A, H(1)]]))).toBe(100);                                  // same address twice
    expect(errOf(drop([[C, CAP]]))).toBe(101);                                   // over the snapshot cap
    expect(ro(TOK, "get-drop", [P(A)])).toBe(H(1000));
    expect((ro(TOK, "get-airdrop-info") as any).airdropped).toBe(H(8000));
  });
  it("transfer: only the owner of the coins, no zero, no overdraft; memo ok", () => { base();
    expect(errOf(call(TOK, "transfer", [U(H(1)), P(A), P(C), Cl.none()], B))).toBe(100);   // B moving A's coins
    expect(errOf(call(TOK, "transfer", [U(0), P(A), P(C), Cl.none()], A))).toBe(102);
    expect(errOf(call(TOK, "transfer", [U(H(5000)), P(A), P(C), Cl.none()], A))).toBe(1);  // insufficient
    ok(call(TOK, "transfer", [U(H(10)), P(A), P(C), Cl.some(Cl.bufferFromHex("0102"))], A));
    expect(bal(C)).toBe(H(10));
  });
  it("mint: only hamr7-core (not the owner, not another contract)", () => {
    expect(errOf(call(TOK, "mint", [U(1), P(deployer)], deployer))).toBe(100);
    expect(errOf(call(ATK, "fake-mint", [], A))).toBe(100);
  });
  it("burn: only own coins, counted in total and per account", () => { base();
    ok(call(TOK, "transfer", [U(H(10)), P(A), P(C), Cl.none()], A));
    expect(errOf(call(TOK, "burn", [U(0)], C))).toBe(102);
    expect(errOf(call(TOK, "burn", [U(H(11))], C))).toBe(1);
    ok(call(TOK, "burn", [U(H(4))], C));
    expect(bal(C)).toBe(H(6));
    expect(ro(TOK, "get-burned-by", [P(C)])).toBe(H(4));
    expect(ro(TOK, "get-total-burned")).toBe(H(4));
  });
  it("seal-airdrop: anyone only when the cap is reached, owner any time; nothing after", () => {
    expect(errOf(call(TOK, "seal-airdrop", [], A))).toBe(100);
    ok(call(TOK, "seal-airdrop", [], deployer));
    expect(errOf(drop([[D, H(1)]]))).toBe(103);
    expect((ro(TOK, "get-supply-info") as any)["max-supply"]).toBe(2100000000000000n);
  });
  it("SIP-010 read-onlys", () => { base();
    expect(ro(TOK, "get-symbol")).toBe("HAMR"); expect(ro(TOK, "get-decimals")).toBe(8n);
    expect(ro(TOK, "get-total-supply")).toBe(H(8000));
  });
});

describe("hamr7-ore", () => {
  it("mint only by hamr7-core; transfer/burn only own ore; bad kind; zero", () => {
    expect(errOf(call(ORE, "mint", [U(1), U(5), P(A)], deployer))).toBe(2000);
    expect(errOf(call(ATK, "fake-ore", [], A))).toBe(2000);
    expect(errOf(call(ORE, "transfer", [U(1), U(1), P(A), P(B)], B))).toBe(2000);
    expect(errOf(call(ORE, "transfer", [U(1), U(0), P(A), P(B)], A))).toBe(2002);
    expect(errOf(call(ORE, "transfer", [U(1), U(1), P(A), P(B)], A))).toBe(1);   // has no iron
    expect(errOf(call(ORE, "transfer", [U(9), U(1), P(A), P(B)], A))).toBe(2001);
    expect(errOf(call(ORE, "burn", [U(1), U(0)], A))).toBe(2002);
    expect(errOf(call(ORE, "burn", [U(1), U(1)], A))).toBe(1);
    expect(errOf(call(ORE, "burn", [U(7), U(1)], A))).toBe(2001);
  });
  it("ore really comes only from mining (drop settled next block) and can then be moved / burned by its holder", () => { base();
    player(D, 0n, 5);
    const hs: bigint[] = [];
    const sum = () => { const o = ore(D); return o.iron + o.gold + o.crystal + o.thunder; };
    for (let i = 0; i < 25 && sum() === 0n; i++) { hs.push(mine(D).height); advance(1); ok(call(CORE, "settle-drops", [Cl.list(hs.map(U))], E)); }
    expect(sum() > 0n).toBe(true);
    const o = ore(D); const kind = o.iron > 0n ? 1 : o.gold > 0n ? 2 : o.crystal > 0n ? 3 : 4;
    ok(call(ORE, "transfer", [U(kind), U(1), P(D), P(E)], D));
    expect(ro(ORE, "balance-of", [P(E), U(kind)])).toBe(1n);
    ok(call(ORE, "burn", [U(kind), U(1)], E));
    expect(ro(ORE, "balance-of", [P(E), U(kind)])).toBe(0n);
    const sup = ro(ORE, "get-supply") as any;
    expect(sup.burned[kind - 1]).toBe(1n);
  });
});

describe("hamr7-withdraw", () => {
  it("1% (min 0.1) to the dev wallet; max-fee guard; not to self; too small", () => { base();
    const dev0 = bal(deployer);
    expect(errOf(call(WD, "withdraw", [U(H(10)), P(B), U(H(1) / 100n)], A))).toBe(604);   // fee 0.1 > max 0.01
    expect(errOf(call(WD, "withdraw", [U(H(10)), P(A), U(H(1))], A))).toBe(603);
    expect(errOf(call(WD, "withdraw", [U(H(1) / 10n), P(B), U(H(1))], A))).toBe(602);    // amount == min fee
    const r = ok(call(WD, "withdraw", [U(H(100)), P(E), U(H(1))], A));
    expect(r.fee).toBe(H(1)); expect(r.receive).toBe(H(99));
    expect(bal(deployer) - dev0).toBe(H(1));
    expect(errOf(call(WD, "withdraw", [U(H(100000)), P(E), U(H(10000))], A))).toBe(1);   // overdraft
  });
  it("owner-only fee changes, capped at 10% / 10 HAMR; phishing rejected", () => {
    expect(errOf(call(WD, "set-fee", [U(50), U(1)], A))).toBe(600);
    expect(errOf(call(ATK, "phish-withdraw-fee", [], deployer))).toBe(600);
    expect(errOf(call(WD, "set-fee", [U(1001), U(1)], deployer))).toBe(601);
    expect(errOf(call(WD, "set-fee", [U(100), U(H(11))], deployer))).toBe(601);
    ok(call(WD, "set-fee", [U(100), U(H(1) / 10n)], deployer));
    expect(errOf(call(WD, "set-dev-wallet", [P(A)], A))).toBe(600);
    ok(call(WD, "set-dev-wallet", [P(deployer)], deployer));
  });
});

describe("hamr7-burner", () => {
  it("deposit-reserve: payer signs; reserve can't be flushed to the dev wallet", () => { base();
    expect(errOf(call(BURNER, "deposit-reserve", [U(0)], A))).toBe(1002);
    ok(call(BURNER, "deposit-reserve", [U(1_000_000)], A));
    expect(errOf(call(BURNER, "flush", [], A))).toBe(1004);                // only the reserve is there: nothing to flush
    ok(call(TOK, "transfer", [U(H(2)), P(A), P(contract(BURNER)), Cl.none()], A));
    const d0 = bal(deployer);
    const r = ok(call(BURNER, "flush", [], E));                            // anyone; always to the dev wallet
    expect(r.hamr).toBe(H(2)); expect(r.stx).toBe(0n);
    expect(bal(deployer) - d0).toBe(H(2));
    expect((ro(BURNER, "get-stats") as any)["stx-reserve"]).toBe(1_000_000n);
  });
  it("buyback-burn: owner only, never more than the reserve, needs a funded HAMR/STX pool", () => { base();
    ok(call(BURNER, "deposit-reserve", [U(1_000_000)], A));
    expect(errOf(call(BURNER, "buyback-burn", [U(1000), U(1)], A))).toBe(1000);
    expect(errOf(call(BURNER, "buyback-burn", [U(0), U(1)], deployer))).toBe(1002);
    expect(errOf(call(BURNER, "buyback-burn", [U(2_000_000), U(1)], deployer))).toBe(1003);
    expect(errOf(call(BURNER, "buyback-burn", [U(500_000), U(1)], deployer))).toBe(403);   // empty AMM pool
    // fund the pool and buy back: every HAMR bought is burned in the same tx
    ok(call("hamr7-market", "add-liquidity-stx", [U(H(100)), U(10_000_000), U(1)], A));
    const burned0 = ro(TOK, "get-total-burned") as bigint;
    const r = ok(call(BURNER, "buyback-burn", [U(500_000), U(1)], deployer));
    expect(r.burned > 0n).toBe(true);
    expect((ro(TOK, "get-total-burned") as bigint) - burned0).toBe(r.burned);
    expect(bal(contract(BURNER))).toBe(0n);
  });
  it("set-dev-wallet: owner only (all v5 contracts read the dev wallet from here)", () => {
    expect(errOf(call(BURNER, "set-dev-wallet", [P(A)], A))).toBe(1000);
    ok(call(BURNER, "set-dev-wallet", [P(deployer)], deployer));
  });
});

describe("attack contracts against privileged hooks and owner functions", () => {
  it("non-core contracts can't call on-mine / on-block / quest-pay; owner-phishing via contract-caller fails", () => {
    expect(errOf(call(ATK, "fake-on-mine", [], A))).toBe(1800);
    expect(errOf(call(ATK, "fake-on-block", [], A))).toBe(1719);
    expect(errOf(call(ATK, "fake-quest-pay", [], A))).toBe(300);
    expect(errOf(call(ATK, "phish-core-pause", [], deployer))).toBe(300);
    expect(errOf(call(ATK, "phish-hammer-price", [], deployer))).toBe(1800);
    expect(errOf(call(ATK, "phish-market-fee", [], deployer))).toBe(400);
    expect(errOf(call(ATK, "phish-seal", [], deployer))).toBe(1800);
  });
  it("known SIP-010 property: a contract the user calls can move the user's HAMR (why the App always uses Deny post-conditions)", () => { base();
    const a0 = bal(A);
    ok(call(ATK, "drain", [U(H(1)), P(E)], A));
    expect(a0 - bal(A)).toBe(H(1));
  });
});
