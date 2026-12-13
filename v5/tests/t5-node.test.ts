// hamr7-node: staking, exits, reward accounting, pools (guilds), treasury, seasons, admin
import { describe, expect, it, afterAll } from "vitest";
import { Cl } from "@stacks/transactions";
import { deployer, A, B, C, D, E, F, TOK, CORE, NODE, ITEMS, U, P, H, CP, call, ro, bal, ok, errOf, contract, drop, player, member,
  mine, advance, saveCache, saveTouched, stx, nonceFor } from "./lib";

afterAll(() => { saveCache(); saveTouched("t5"); });
const T = Cl.bool, TOKP = CP(TOK), FAKE = CP("fake-token"), SB = CP("mock-sbtc");
function world() { ok(drop([[A, H(20000)], [B, H(20000)], [C, H(20000)], [D, H(500)], [E, H(100)]])); for (const w of [A, B, C, D, E]) member(w); }

describe("staking, exits, rewards", () => {
  it("stake: >= 4,000, no zero, pause blocks only new stakes; top-up; weight = sqrt(stake); node joins its own pool", () => {
    world();
    expect(errOf(call(NODE, "stake", [U(H(3999))], B))).toBe(1703);
    expect(errOf(call(NODE, "stake", [U(0)], B))).toBe(1702);
    ok(call(NODE, "set-paused", [T(true)], deployer));
    expect(errOf(call(NODE, "stake", [U(H(4000))], B))).toBe(1701);
    ok(call(NODE, "set-paused", [T(false)], deployer));
    ok(call(NODE, "stake", [U(H(4000))], B));
    ok(call(NODE, "stake", [U(H(5000))], B));                                            // top-up, no upper limit
    expect(ro(NODE, "get-stake", [P(B)])).toBe(H(9000));
    expect(ro(NODE, "get-weight", [P(B)])).toBe(ro(NODE, "weight-of", [U(H(9000))]));
    expect((ro(NODE, "get-member", [P(B)]) as any).pool).toBe(B);
    expect(errOf(call(NODE, "stake", [U(H(1))], F))).toBe(1);                            // can't pay
  });
  it("rewards: only registered assets; no node -> undistributed; then 60% by sqrt(stake), 40% season pot; claims exact", () => {
    world();
    expect(errOf(call(NODE, "add-reward", [FAKE, U(100)], A))).toBe(1709);
    expect(errOf(call(NODE, "add-reward", [TOKP, U(0)], A))).toBe(1702);
    ok(call(NODE, "add-reward", [TOKP, U(H(10))], A));
    expect((ro(NODE, "get-asset", [P(contract(TOK))]) as any).undistributed).toBe(H(6));
    expect(errOf(call(NODE, "distribute", [P(contract(TOK))], A))).toBe(1711);            // no node yet
    ok(call(NODE, "stake", [U(H(4000))], B));
    ok(call(NODE, "stake", [U(H(16000))], C));                                          // 4x stake -> 2x weight
    ok(call(NODE, "distribute", [P(contract(TOK))], E));                                 // anyone
    const pb = ro(NODE, "pending-reward", [P(contract(TOK)), P(B)]) as bigint, pc = ro(NODE, "pending-reward", [P(contract(TOK)), P(C)]) as bigint;
    expect(pb + pc <= H(6)).toBe(true); expect(H(6) - (pb + pc) < 10n).toBe(true);
    expect(pc / pb).toBe(2n);
    const b0 = bal(B);
    expect(ok(call(NODE, "claim", [TOKP], B))).toBe(pb);
    expect(bal(B) - b0).toBe(pb);
    expect(errOf(call(NODE, "claim", [TOKP], B))).toBe(1711);
    expect(errOf(call(NODE, "claim", [FAKE], B))).toBe(1709);
    expect(errOf(call(NODE, "claim", [TOKP], D))).toBe(1711);                             // not a node
    // STX rewards
    ok(call(NODE, "add-reward-stx", [U(1_000_000)], A));
    expect(errOf(call(NODE, "add-reward-stx", [U(0)], A))).toBe(1702);
    const s0 = stx(C);
    const got = ok(call(NODE, "claim-stx", [], C)) as bigint;
    expect(stx(C) - s0).toBe(got);
    expect(errOf(call(NODE, "claim-stx", [], D))).toBe(1711);
  });
  it("exit: all, or part leaving >= 4,000; waits 10,080 blocks; only the owner withdraws; works while paused", () => {
    world();
    ok(call(NODE, "stake", [U(H(10000))], B));
    expect(errOf(call(NODE, "request-exit", [U(H(1))], D))).toBe(1705);
    expect(errOf(call(NODE, "request-exit", [U(H(10001))], B))).toBe(1702);
    expect(errOf(call(NODE, "request-exit", [U(H(7000))], B))).toBe(1706);               // would leave 3,000
    ok(call(NODE, "set-paused", [T(true)], deployer));
    ok(call(NODE, "request-exit", [U(H(6000))], B));
    expect(ro(NODE, "get-stake", [P(B)])).toBe(H(4000));
    expect(errOf(call(NODE, "withdraw", [], B))).toBe(1708);
    expect(errOf(call(NODE, "withdraw", [], C))).toBe(1707);
    advance(10080);
    const b0 = bal(B);
    expect(ok(call(NODE, "withdraw", [], B))).toBe(H(6000));
    expect(bal(B) - b0).toBe(H(6000));
    ok(call(NODE, "request-exit", [U(H(4000))], B));                                     // full exit
    expect(ro(NODE, "is-node", [P(B)])).toBe(false);
    expect((ro(NODE, "get-config") as any)["node-count"]).toBe(0n);
  });
});

describe("pools (guilds), treasury, seasons", () => {
  it("join / leave / info: active pool only, not the same pool, fee guard, 50% burned 50% treasury", () => {
    world();
    expect(errOf(call(NODE, "join-pool", [P(B), U(H(1))], A))).toBe(1713);
    ok(call(NODE, "create-pool", [U(H(4000)), Cl.stringUtf8("Iron Guild"), U(3), Cl.stringUtf8("hi")], B));
    const fee = H(1) + H(1) / 10n;                                                       // 1 + 0.1 x 1 member (the node)
    expect(ro(NODE, "join-fee", [P(B)])).toBe(fee);
    expect(errOf(call(NODE, "join-pool", [P(B), U(fee - 1n)], A))).toBe(1718);
    const burned0 = ro(TOK, "get-total-burned") as bigint;
    const r = ok(call(NODE, "join-pool", [P(B), U(fee)], A));
    expect(r.fee).toBe(fee);
    expect((ro(TOK, "get-total-burned") as bigint) - burned0).toBe(fee / 2n);
    expect(ro(NODE, "get-treasury", [P(B)])).toBe(fee / 2n);
    expect(errOf(call(NODE, "join-pool", [P(B), U(H(2))], A))).toBe(1714);
    expect(ro(NODE, "join-fee", [P(B)])).toBe(H(1) + H(1) / 10n * 2n);                   // grows with members (B + A)
    ok(call(NODE, "leave-pool", [], A));
    expect(errOf(call(NODE, "leave-pool", [], A))).toBe(1715);
    expect(errOf(call(NODE, "set-pool-info", [Cl.stringUtf8("x"), U(1), Cl.stringUtf8("")], A))).toBe(1705);
    expect(errOf(call(NODE, "set-pool-info", [Cl.stringUtf8("x"), U(1001), Cl.stringUtf8("")], B))).toBe(1702);
    ok(call(NODE, "set-pool-info", [Cl.stringUtf8("Iron"), U(1), Cl.stringUtf8("bio")], B));
    expect(errOf(call(NODE, "clear-pool-info", [P(B)], A))).toBe(1700);
    ok(call(NODE, "clear-pool-info", [P(B)], deployer));
    expect((ro(NODE, "get-pool", [P(B)]) as any).name).toBe("");
  });
  it("treasury: only the node, only for its members' items, all burned; never withdrawable", () => {
    world();
    ok(call(NODE, "create-pool", [U(H(4000)), Cl.stringUtf8("P"), U(0), Cl.stringUtf8("")], B));
    ok(drop([[F, H(50)]])); member(F);
    for (const w of [A, D, E, F]) ok(call(NODE, "join-pool", [P(B), U(H(2))], w));      // fees 1.1+1.2+1.3+1.4 -> treasury 2.5
    const tr = ro(NODE, "get-treasury", [P(B)]) as bigint;
    expect(errOf(call(NODE, "treasury-gift", [P(A), U(1), U(1), U(H(2))], C))).toBe(1705);    // not a node
    expect(errOf(call(NODE, "treasury-gift", [P(C), U(1), U(1), U(H(2))], B))).toBe(1720);    // not a member
    expect(errOf(call(NODE, "treasury-gift", [P(A), U(3), U(1), U(H(2))], B))).toBe(1702);
    expect(errOf(call(NODE, "treasury-gift", [P(A), U(1), U(2), U(H(2))], B))).toBe(1721);    // 4 HAMR > treasury
    const burned0 = ro(TOK, "get-total-burned") as bigint;
    ok(call(NODE, "treasury-gift", [P(A), U(1), U(1), U(H(2))], B));
    expect((ro(TOK, "get-total-burned") as bigint) - burned0).toBe(H(2));
    expect((ro(ITEMS, "get-items", [P(A)]) as any)["rename-owned"]).toBe(1n);
    expect(ro(NODE, "get-treasury", [P(B)])).toBe(tr - H(2));
    const fns = simnet.getContractsInterfaces().get(contract(NODE))!.functions.map((f: any) => f.name);
    expect(fns.filter((n: string) => /withdraw-treasury|sweep|rescue/.test(n))).toEqual([]);
  });
  it("seasons: member blocks credited by the core; activity pot claimable only after close + grace, once; rollover of empty seasons", () => {
    world(); player(A, 0n, 5);
    expect(errOf(call(NODE, "on-block", [P(A), U(1)], A))).toBe(1719);                   // only hamr7-core
    ok(call(NODE, "create-pool", [U(H(4000)), Cl.stringUtf8("P"), U(0), Cl.stringUtf8("")], B));
    ok(call(NODE, "join-pool", [P(B), U(H(2))], A));
    const s = ro(NODE, "current-season") as bigint;
    for (let i = 0; i < 3; i++) mine(A);
    expect(ro(NODE, "get-pool-pts", [U(s), P(B)])).toBe(3n);
    ok(call(NODE, "add-reward", [TOKP, U(H(100))], C));                                  // 40 HAMR into the season pot
    ok(call(NODE, "add-reward-stx", [U(1_000_000)], C));
    expect(errOf(call(NODE, "claim-season", [TOKP, U(s)], B))).toBe(1716);
    advance(10080 + 1440 + 2);
    const b0 = bal(B);
    const got = ok(call(NODE, "claim-season", [TOKP, U(s)], B)) as bigint;
    expect(got).toBe(H(40)); expect(bal(B) - b0).toBe(H(40));
    expect(errOf(call(NODE, "claim-season", [TOKP, U(s)], B))).toBe(1717);
    expect(errOf(call(NODE, "claim-season", [TOKP, U(s)], C))).toBe(1711);               // no points
    ok(call(NODE, "claim-season-stx", [U(s)], B));
    // an empty season's pot rolls into the current one (anyone)
    const s1 = ro(NODE, "current-season") as bigint;
    ok(call(NODE, "add-reward", [TOKP, U(H(10))], C));
    expect(errOf(call(NODE, "rollover", [P(contract(TOK)), U(s1)], E))).toBe(1716);
    advance(10080 + 1440 + 2);
    expect(ok(call(NODE, "rollover", [P(contract(TOK)), U(s1)], E))).toBe(H(4));
    expect(errOf(call(NODE, "rollover", [P(contract(TOK)), U(s1)], E))).toBe(1711);
  });
  it("pool vein (core grab-pool-vein): opens for the miner's pool every 30 blocks; members only, PoW, cooldown, once, 5% of the game pool", () => {
    world(); player(A, 0n, 5); player(C, 0n, 2); player(D, 0n, 1);
    ok(call(NODE, "create-pool", [U(H(4000)), Cl.stringUtf8("P"), U(0), Cl.stringUtf8("")], B));
    ok(call(NODE, "join-pool", [P(B), U(H(2))], A));
    ok(call(NODE, "join-pool", [P(B), U(H(2))], C));
    advance(150);
    expect(errOf(call(CORE, "grab-pool-vein", [U(0)], C))).toBe(334);
    for (let i = 0; i < 40 && !(ro(CORE, "get-pool-vein") as any).live; i++) mine(A);
    const pv = ro(CORE, "get-pool-vein") as any;
    expect(pv.live).toBe(true); expect(pv.vein.pool).toBe(B);
    ok(call(CORE, "fund-pool", [U(H(100))], E));
    const seed = pv.vein.seed;
    const nD = nonceFor(seed, D, ro(CORE, "vein-target", [P(D)]) as bigint);
    expect(errOf(call(CORE, "grab-pool-vein", [U(nD)], D))).toBe(335);                    // not in that pool
    expect(errOf(call(CORE, "grab-pool-vein", [U(1)], C))).toBe(301);
    const p0 = ro(CORE, "get-pool") as bigint;
    const n = nonceFor(seed, C, ro(CORE, "vein-target", [P(C)]) as bigint);
    expect(ok(call(CORE, "grab-pool-vein", [U(n)], C))).toBe(p0 * 5n / 100n);
    expect(errOf(call(CORE, "grab-pool-vein", [U(n)], C))).toBe(334);                     // taken
  });
  it("admin: add-reward-asset owner only, once; pause owner only", () => {
    expect(errOf(call(NODE, "add-reward-asset", [SB, Cl.stringAscii("sBTC")], A))).toBe(1700);
    ok(call(NODE, "add-reward-asset", [SB, Cl.stringAscii("sBTC")], deployer));
    expect(errOf(call(NODE, "add-reward-asset", [SB, Cl.stringAscii("sBTC")], deployer))).toBe(1710);
    expect(errOf(call(NODE, "set-paused", [T(true)], A))).toBe(1700);
  });
});
