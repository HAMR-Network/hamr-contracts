import { describe, expect, it } from "vitest";
import { Cl } from "@stacks/transactions";
const a = simnet.getAccounts();
const A = a.get("wallet_1")!, B = a.get("wallet_2")!;
const id = new Uint8Array(32).fill(7), auth = new Uint8Array(32).fill(1), enc = new Uint8Array(94).fill(9);
describe("email vault", () => {
  it("register once, owner-only update, readable entry", () => {
    expect(simnet.callPublicFn("mine-vault", "register", [Cl.buffer(id), Cl.buffer(auth), Cl.buffer(enc)], A).result).toBeOk(Cl.bool(true));
    expect(simnet.callPublicFn("mine-vault", "register", [Cl.buffer(id), Cl.buffer(auth), Cl.buffer(enc)], B).result).toBeErr(Cl.uint(500));
    expect(simnet.callPublicFn("mine-vault", "update", [Cl.buffer(id), Cl.buffer(auth), Cl.buffer(enc)], B).result).toBeErr(Cl.uint(501));
    expect(simnet.callPublicFn("mine-vault", "update", [Cl.buffer(id), Cl.buffer(new Uint8Array(32).fill(2)), Cl.buffer(enc)], A).result).toBeOk(Cl.bool(true));
    const e: any = simnet.callReadOnlyFn("mine-vault", "get-entry", [Cl.buffer(id)], A).result;
    expect(e.value.value.owner.value).toBe(A);
  });
});
