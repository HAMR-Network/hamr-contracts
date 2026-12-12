import { Cl, ClarityValue, serializeCV } from "@stacks/transactions";
import { createHash } from "node:crypto";

export const POW_LIMIT = 2n ** 124n;
export const ONE = 100_000_000n; // 1 MINE

// Convert a ClarityValue into plain JS (uint/int -> bigint, buff -> hex, principal -> string)
export function v(cv: any): any {
  switch (cv.type) {
    case "uint":
    case "int":
      return BigInt(cv.value);
    case "true":
      return true;
    case "false":
      return false;
    case "buffer":
      return cv.value;
    case "address":
    case "contract":
      return cv.value;
    case "none":
      return null;
    case "some":
    case "ok":
    case "err":
      return v(cv.value);
    case "tuple": {
      const o: any = {};
      for (const k of Object.keys(cv.value)) o[k] = v(cv.value[k]);
      return o;
    }
    case "list":
      return cv.value.map(v);
    case "ascii":
    case "utf8":
      return cv.value;
    default:
      throw new Error("unknown cv " + cv.type);
  }
}

const hex = (cv: ClarityValue) => {
  const s = serializeCV(cv) as any;
  return typeof s === "string" ? s : Buffer.from(s).toString("hex");
};

export function powHash(prevHex: string, who: string, nonce: bigint): Buffer {
  const buf = Buffer.concat([
    Buffer.from(prevHex.replace(/^0x/, ""), "hex"),
    Buffer.from(hex(Cl.principal(who)), "hex"),
    Buffer.from(hex(Cl.uint(nonce)), "hex"),
  ]);
  const h1 = createHash("sha256").update(buf).digest();
  return createHash("sha256").update(h1).digest();
}

export function head(h: Buffer): bigint {
  return BigInt("0x" + h.subarray(0, 16).toString("hex"));
}

export function findNonce(prevHex: string, who: string, target: bigint, start = 0n): bigint {
  const prefix = Buffer.concat([Buffer.from(prevHex.replace(/^0x/, ""), "hex"), Buffer.from(hex(Cl.principal(who)), "hex")]);
  const buf = Buffer.alloc(prefix.length + 17);
  prefix.copy(buf, 0);
  buf[prefix.length] = 0x01;
  for (let n = start; ; n++) {
    buf.writeBigUInt64BE(n >> 64n, prefix.length + 1);
    buf.writeBigUInt64BE(n & 0xffffffffffffffffn, prefix.length + 9);
    const h = createHash("sha256").update(createHash("sha256").update(buf).digest()).digest();
    if (head(h) < target) return n;
  }
}
