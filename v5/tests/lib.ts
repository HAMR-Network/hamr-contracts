// Shared helpers for the hamr7 security test-suite (simnet, sec/Clarinet.toml).
import { expect } from "vitest";
import { Cl } from "@stacks/transactions";
import fs from "node:fs";
import { v, ONE, findNonce } from "./helpers";

export const accounts = simnet.getAccounts();
export const deployer = accounts.get("deployer")!;
export const [A, B, C, D, E, F, G, X] = ["wallet_1", "wallet_2", "wallet_3", "wallet_4", "wallet_5", "wallet_6", "wallet_7", "wallet_8"].map((w) => accounts.get(w)!);
export const TOK = "hamr7-token", HAM = "hamr7-hammer", CORE = "hamr7-core", NODE = "hamr7-node", ORE = "hamr7-ore",
  QST = "hamr7-quests", OMK = "hamr7-oremarket", BURNER = "hamr7-burner", ITEMS = "hamr7-items", MKT = "hamr7-market",
  OB = "hamr7-orderbook", WD = "hamr7-withdraw", RP = "hamr7-redpacket", CHAT = "hamr7-chat", PASS = "hamr7-pass", ATK = "attacker7";
export const U = Cl.uint, P = Cl.principal, T = Cl.bool;
export const CP = (name: string) => Cl.contractPrincipal(deployer, name);
export const H = (n: number | bigint) => BigInt(n) * ONE;
export const touched = new Set<string>();
export const call = (c: string, fn: string, args: any[], s: string) => { touched.add(`${c.split(".").pop()}::${fn}`); return simnet.callPublicFn(c, fn, args, s); };
export const ro = (c: string, fn: string, args: any[] = []) => v(simnet.callReadOnlyFn(c, fn, args, deployer).result);
export const bal = (w: string) => ro(TOK, "get-balance", [P(w)]) as bigint;
export const stx = (w: string) => BigInt(simnet.getAssetsMap().get("STX")?.get(w) ?? 0n);
export const ore = (w: string) => ro(ORE, "get-balances", [P(w)]) as { iron: bigint; gold: bigint; crystal: bigint; thunder: bigint };
export const ok = (r: any) => { expect(r.result).toBeOk(expect.anything()); return v(r.result); };
export const errOf = (r: any) => { expect(r.result.type).toBe("err"); return Number(v(r.result)); };
export const contract = (name: string) => `${deployer}.${name}`;
export const advance = (n: number) => simnet.mineEmptyBlocks(n);

// public functions exercised (for the per-function coverage table): recorded by call()
export function saveTouched(tag: string) {
  const f = new URL(`./.touched-${tag}.json`, import.meta.url);
  fs.writeFileSync(f, JSON.stringify([...touched].sort(), null, 1));
}

const CACHE = new URL("./.nonce-cache.json", import.meta.url);
const cache: Record<string, string> = fs.existsSync(CACHE) ? JSON.parse(fs.readFileSync(CACHE, "utf8")) : {};
let dirty = 0;
export function saveCache() { if (dirty) { fs.writeFileSync(CACHE, JSON.stringify(cache)); dirty = 0; } }
export function nonceFor(prev: string, who: string, t: bigint) {
  const k = `${prev}|${who}|${t}`;
  if (!cache[k]) { cache[k] = findNonce(prev, who, t).toString(); if (++dirty >= 20) saveCache(); }
  return BigInt(cache[k]);
}
export function member(who: string) {
  if (!v(simnet.callReadOnlyFn("mine-referral", "is-member", [P(who)], deployer).result))
    expect(call("mine-referral", "bind-code", [Cl.stringAscii("GENESIS")], who).result).toBeOk(expect.anything());
}
export function mineTx(who: string, ref: any = Cl.none()) {
  const info = ro(CORE, "get-mining-info");
  const t = ro(CORE, "effective-target", [P(who)]) as bigint;
  return call(CORE, "mine", [U(nonceFor(info["last-hash"], who, t)), ref], who);
}
export const mine = (who: string) => ok(mineTx(who)) as { height: bigint; reward: bigint; "miner-part": bigint; "ref-cut": bigint; low: boolean; dur: bigint };
export const drop = (list: [string, bigint][]) => call(TOK, "airdrop", [Cl.list(list.map(([to, a]) => Cl.tuple({ to: P(to), amount: U(a) })))], deployer);
export function makeLv(who: string, id: bigint, lvl: number) {
  const prices = [100, 300, 1000, 3000];
  for (let l = 2; l <= lvl; l++) ok(call(HAM, "upgrade-with-hamr", [U(id), U(H(prices[l - 2]))], who));
}
export function buyNew(who: string) { return ok(call(HAM, "buy-hammer", [U(H(30))], who)).id as bigint; }
// standard world: airdrop HAMR, referral membership, a claimed hammer upgraded to `lvl`
export function player(who: string, hamr: bigint, lvl = 1) {
  member(who);
  if (hamr > 0n) ok(drop([[who, hamr]]));
  const id = ok(call(HAM, "claim", [], who)) as bigint;
  if (lvl > 1) makeLv(who, id, lvl);
  return id;
}
// mine until the next core height is a multiple of `m`, alternating miners (they all need hammers)
export function mineTo(who: string, pred: (h: bigint) => boolean, max = 200) {
  for (let i = 0; i < max; i++) { const h = (ro(CORE, "get-mining-info") as any).height as bigint; if (pred(h)) return h; mine(who); }
  throw new Error("mineTo: not reached");
}
