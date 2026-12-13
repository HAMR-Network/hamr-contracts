# Thunder Hammer (HAMR) — Smart Contracts

Thunder Hammer is a mining game that brings Bitcoin's issuance rules on-chain: SHA-256d proof-of-work, a 21,000,000 HAMR hard cap,
a halving every 210,000 blocks and a difficulty retarget every 2,016 blocks. The contracts are written in
[Clarity](https://docs.stacks.co/clarity) and run on [Stacks](https://www.stacks.co/), a Bitcoin layer 2.

> **Status: Stacks testnet only.** Testnet tokens have no value. The code has been through an internal security review
> (see [`docs/SECURITY.md`](docs/SECURITY.md)) but **has not been audited by a third party.**

## Repository layout

| Path | What it is |
|---|---|
| [`v5/`](v5/) | **Release candidate (v5).** The 15 contracts of the next game generation, their direct dependencies, and the security test suite (Clarinet SDK + Vitest). This is the code the next deployment is generated from. |
| `contracts/`, `tests/` | The previous generation (v2/v3) that the game ran on until now, with its tests. |
| `legacy/` | Early prototypes, superseded; kept for reference only. |
| `docs/SECURITY.md` | Security model, internal review findings and how to report an issue. |

## v5 contracts

| Contract | Purpose |
|---|---|
| `hamr7-token` | HAMR, a SIP-010 fungible token (8 decimals). Minted only by `hamr7-core` for valid proof-of-work blocks, plus a one-time snapshot migration that is capped and permanently sealed. |
| `hamr7-core` | Mining: PoW validation, block rewards, halving, difficulty retarget, reward carts (short lock), raids (commit-reveal), shields, veins, daily check-in, ore drops. |
| `hamr7-hammer` | Hammer NFTs (SIP-009, resale only through the market): levels 1–6, durability and repair, forging with ore, random affixes, Lv6 fusion (hard cap 210), listings, buy orders (bids), cosmetic skins. |
| `hamr7-ore` | Four ore tokens (iron, gold, crystal, thunder). The only source is mining; there is no admin mint. |
| `hamr7-oremarket` | Player-to-player ore market: escrowed sell orders and buy orders, partial fills, cancel any time. |
| `hamr7-orderbook` | HAMR limit order book against STX and whitelisted SIP-010 assets, escrowed. |
| `hamr7-market` | Constant-product AMM (HAMR/STX and whitelisted pairs). |
| `hamr7-node` | Nodes = mining pools (guilds): staking, exit queue, fee sharing, seasons, pool treasury. |
| `hamr7-quests` | Daily commissions: hand in ore (burned), get HAMR from the existing game pool. |
| `hamr7-redpacket` | Chat red packets (escrowed, 24-hour expiry, refund only to the sender; lucky draw is commit-reveal). |
| `hamr7-items` | Burn-only cosmetic items (rename cards, chat bubble, red-packet covers). |
| `hamr7-chat` | Paid chat horn / pin, 100% burned, receipt bound to the message hash. |
| `hamr7-pass` | Monthly season pass with cosmetic-only rewards. |
| `hamr7-withdraw` | HAMR withdrawal with a platform fee (kept outside the token so HAMR stays a plain SIP-010). |
| `hamr7-burner` | Fee-wallet registry and STX buyback-and-burn reserve. |

Dependencies in `v5/contracts/` (`hamr2-*`, `hamr3-*`, `hamr4-node`, `hamr5-*`, `mine-referral`) are earlier, already-deployed
contracts that v5 reads during migration (snapshot import, player age, owned skins). The next deployment uses the v5 source with
only two kinds of change: the contract-name prefix and the snapshot constants marked `@SNAP`.

### Testnet verification deployment

The exact v5 source in this repository was deployed to Stacks testnet under the prefix `hamrx3-` by
`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A` and exercised with real transactions (all in deny-mode post-conditions).
The production deployment will be announced separately.

## Rules that are fixed in code

- **Supply:** 21,000,000 HAMR hard cap. New HAMR appears only as block rewards for valid proof-of-work (50 HAMR, halving every
  210,000 blocks; difficulty retargets every 2,016 blocks against a 60-Stacks-block spacing, clamped to 4x per step).
- **Referral:** 5% of a block reward goes to the miner's referrer from the miner's second block on. It is part of the reward, not extra issuance.
- **Rewards from the game pool, never minted:** veins, check-ins, commission rewards and crit bonuses are paid from HAMR already held by the core.
- **Randomness:** ore drops, affixes, raids and lucky-draw red packets use the hash of the Stacks block that *contains* the
  transaction, revealed one block later, so the outcome can't be known or retried when the transaction is sent.

## Permissions

Every contract stores `OWNER` (the deployer) at deploy time. Owner functions require `tx-sender == OWNER` **and**
`contract-caller == OWNER`, so a malicious contract can't borrow the owner's authority. Contracts are not upgradable.

**The owner can:**
- pause *new* actions (mining, raids, new orders, new purchases);
- change prices and fees within hard-coded caps (trade fee ≤ 3%, withdrawal fee ≤ 10%, item prices ≤ 100 HAMR, Lv6 parameters may only go up);
- change the fee-receiving wallet;
- whitelist trading pairs / reward assets until `seal-assets` is called (one-way);
- run the one-time snapshot migration (airdrop capped at the snapshot total, hammer import limited to snapshot IDs), then seal it (one-way);
- spend the STX buyback reserve only on buying HAMR that is burned in the same transaction;
- blank an abusive pool name.

**The owner cannot:**
- mint HAMR or ore outside the rules above, or exceed the 21M cap;
- move, freeze, burn or re-level any player's HAMR, ore, hammers, stakes, carts or escrowed orders;
- block withdrawals of user funds: cancelling orders and bids, claiming carts, removing liquidity, exiting a node stake,
  refunds and claims all keep working while paused.

## Where fees go

| Action | Fee | Destination |
|---|---|---|
| New hammer, upgrades, forging, Lv6 fusion, skins, season pass | price | 50% burned, 50% fee wallet (STX upgrade path: 50% to the buyback-and-burn reserve) |
| Repair, items, chat horn / pin | price | 100% burned |
| Hammer resale (listing or bid) | 5% of price | 100% burned (STX listings: buyback-and-burn reserve) |
| Raid fee, shield | price | ⅓ burned, ⅓ game pool, ⅓ fee wallet |
| AMM swap | 1% of input | 0.5% node reward pool, 0.5% fee wallet |
| Order book, ore market | 1% per side | 0.5% node reward pool, 0.5% fee wallet |
| Withdrawal | 1% (min 0.1 HAMR) | fee wallet |
| Joining a pool | 1 + 0.1 × members HAMR (≤ 20) | 50% burned, 50% pool treasury (spendable only on members' items, which are burned) |
| Ore spent (forging, repair, fusion, commissions) | — | 100% burned |

## Known limitations

- **Not third-party audited.** Read `docs/SECURITY.md` for the internal findings and what is still open.
- **Single-key owner on testnet.** Mainnet is planned with a multisig owner and time-locked changes to fee wallet and fee rates (design in `docs/SECURITY.md`).
- **Token authorization is `tx-sender`-based** (standard SIP-010): any contract you sign a transaction for can move your HAMR or ore. Always sign with deny-mode post-conditions.
- **Listed hammers can still be used for mining**, so durability may drop between viewing a listing and buying it.
- **Block producers** could in theory influence on-chain randomness by withholding blocks.
- Some paths are only tested in simulation: the 2,100-seat node displacement at full scale, the first halving and the supply cap end.
- Testnet deployments omit the `impl-trait` lines (the canonical trait contracts are not on testnet); mainnet restores them.

## Running the tests

Requires Node.js 20+.

```bash
cd v5
npm install
npx vitest run                    # security suite
npx vitest run -- --coverage      # with Clarity coverage (lcov.info)
```

The previous generation's tests run from the repository root with `npm install && npm test`.
Tests use Clarinet's public default devnet accounts (`settings/Devnet.toml`); no real keys are involved.

## Reporting a security issue

Please open an issue in this repository, or a private security advisory via the repository's *Security* tab for anything
that could put user assets at risk. Never post private keys or seed phrases.

## License

MIT — see [LICENSE](LICENSE). © 2026 HAMR contributors.
