# Thunder Hammer (HAMR) — Smart Contracts

Thunder Hammer is a mobile mining game whose token, items and markets live on [Stacks](https://www.stacks.co/).
The contracts are written in [Clarity](https://docs.stacks.co/clarity).

> **Status: live on Stacks mainnet since 2026-12-25 (14:00 UTC).** The exact on-chain source of every mainnet contract
> is in [`deployed/mainnet/`](deployed/mainnet/), with explorer links and checksums.

Deployer: [`SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM`](https://explorer.hiro.so/address/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM?chain=mainnet)

## How mining works

Mining is called **PoT — Proof of Thunder**.

- About every 60 seconds there is one block ("one strike of thunder"). Among the miners active in that block, **one
  miner wins the whole block reward**. The chance is weighted by the miner's valid hammer swings in that block times
  the hammer's multiplier.
- Each address counts at most its **first 20 valid swings per block**.
- The chain does not verify mining work; the block draw is run by the game server.

### Settlement on-chain ("mode B")

Mining itself is recorded **off-chain** by the game server: every player's mined HAMR, ore, block count and hammer
wear accumulate in an off-chain balance. Players move it on-chain whenever they like with **one transaction to
[`hamr-claim`](deployed/mainnet/hamr-claim.clar)**:

1. The server signs a **cumulative voucher** ("address X has earned TOTAL in all"), bound to this contract, the chain
   id, the address and an expiry height.
2. `hamr-claim` checks the signature and mints only the difference between TOTAL and what that address already
   claimed. Sending the same voucher twice pays nothing the second time.
3. There is no claim fee. The player pays only the Stacks network fee (in STX) from their own wallet.

Whatever the server signs, `hamr-claim` refuses to mint beyond limits that are fixed in its source:

- **Emission curve.** Total ever claimed can never exceed the schedule since launch: 50 HAMR per 60-second slot,
  halving every 210,000 slots. Unclaimed slots can be claimed later, never early.
- **Checkpoints.** Total ever claimed can never exceed the last checkpoint published on-chain. Checkpoints are signed by
  a second key kept off the game server, can only grow, and are themselves bounded by the emission curve.
- **Daily caps.** All addresses together: at most 2 × one day's emission per UTC day; if a day's claims pass
  1.5 × one day's emission, claims freeze automatically. One address: at most 25% of one day's emission per day since
  its last claim (at most 30 days carried).
- **Ore and blocks.** Ore is capped per credited block (rarer kinds at fixed percentages), thunder, meteorite and the
  sixth ore each have a lifetime cap of 2,100, and credited blocks can never exceed the number of 60-second slots
  since launch.
- A claim is all-or-nothing: if the whole amount does not fit the limits right now, nothing changes.

## Token

[`hamr-token`](deployed/mainnet/hamr-token.clar) — SIP-010, symbol HAMR, 8 decimals.

- **Max supply 21,000,000 HAMR**, enforced in the token itself.
- **`mint` is callable only by `hamr-claim`.** There is no owner mint.
- No premine: the mainnet set started from zero. The airdrop cap is **0** and the airdrop was **sealed** right after
  deployment ([`seal-airdrop` tx](https://explorer.hiro.so/txid/0x84faa86be472f4730f30ee9de6608c2e59d0e95b20b4f78304dee0a89e8751a8?chain=mainnet)),
  so it can never mint anything.
- `transfer` and `burn` act on the signer only: nobody can move, freeze or burn anyone else's HAMR.

## Contracts

| Contract | Purpose |
|---|---|
| `hamr-admin` | Owner, guardian, fee wallet and gameplay-module registry; every change is time-locked. |
| `hamr-claim` | Mining settlement with server-signed cumulative vouchers (see above). |
| `hamr-token` | HAMR token. |
| `hamr-ore` | Six ore tokens; minted only through `hamr-claim`; no admin function. |
| `hamr-hammer` | Hammer NFTs: levels, durability, repair, forging, Lv6 fusion (hard cap 210), skins, listings and bids. |
| `hamr-orderbook` | HAMR limit-order book (escrowed; no AMM pool). |
| `hamr-oremarket` | Player-to-player ore market priced in HAMR. |
| `hamr-node` | Node staking (min 4,000 HAMR, 210 seats, top 21 super nodes) sharing the node half of market fees, paid daily. |
| `hamr-pool` | Mining pools (teams) with cosmetic rewards. |
| `hamr-burner` | STX buyback-burn reserve and fee-wallet proxy. |
| `hamr-withdraw`, `hamr-withdraw-multi` | Send your own HAMR / STX / whitelisted assets to another address for a fixed fee. |
| `hamr-items`, `hamr-chat`, `hamr-pass`, `hamr-genesis` | Burn-only items, paid chat horn / pin, monthly season pass, Genesis Hammer title and skin. |
| `hamr-redpacket` | Chat red packets (escrowed, 24 h expiry, refund only to the sender). |
| `hamr-referral`, `hamr-vault` | Invite registry; email-login vault (password-encrypted key blobs). |
| `hamr-forge` | Lv7 / Lv8 workshop module. Deployed; its registration as a module was proposed through the time lock on 2026-12-29 and it can do nothing until that executes. |

The full table with explorer links, deploy blocks and checksums is in [`deployed/mainnet/README.md`](deployed/mainnet/README.md).

## Fees and burns (as deployed)

| Action | Fee | Where it goes |
|---|---|---|
| Claim mined HAMR | none | — (only the STX network fee) |
| Order book trade (`hamr-orderbook`) | 1% of what each side receives | half to nodes, half to the fee wallet |
| Ore market trade (`hamr-oremarket`) | 1% per side, in HAMR | half to nodes, half to the fee wallet |
| Withdraw HAMR (`hamr-withdraw`) | 1%, minimum 0.1 HAMR | fee wallet |
| Withdraw STX / other whitelisted assets (`hamr-withdraw-multi`) | 1% with a per-asset minimum | fee wallet |
| Hammer resale (listings and bids) | 5% | 100% burned |
| New hammer, upgrades, forging, Lv6 fusion, skins paid in HAMR | price | 50% burned, 50% fee wallet |
| Hammer upgrades paid in STX | price | 50% to the buyback-burn reserve, 50% fee wallet |
| Hammer repair | fee (plus ore, or 2× fee without ore) | 100% burned |
| Rename cards, chat bubble, red-packet covers (`hamr-items`), chat horn / pin (`hamr-chat`) | price | 100% burned |
| Season pass (`hamr-pass`) | price | 50% burned, 50% fee wallet |
| Create a mining pool | 100 HAMR | 100% burned |
| Join a mining pool | 1 HAMR + 0.1 × members, max 20 HAMR | 50% burned, 50% pool treasury |
| Red packets | none | — |

The fee rates of the order book, ore market, withdraw contracts and hammer resale are constants: nobody can change them.
Every spent ore is burned. Direct `hamr-token` transfers by a key holder carry no fee.

The STX buyback-burn reserve can only be spent buying HAMR from sell orders on the order book and burning all of it in
the same transaction, through a public, delayed proposal (at most 10% of the reserve each) that the guardian can veto.
Nobody can withdraw it.

## Permissions

The owner is read from `hamr-admin`. A separate **guardian** key can cancel pending proposals and freeze claims, but can
never execute anything.

**Behind the public time lock** (1,008 burn blocks, about 7 days; owner proposes, owner or guardian may cancel, anyone
executes after the delay): changing the fee wallet, handing over the owner or guardian, adding or removing gameplay
modules, enabling hammer levels above Lv6, and rotating the claim voucher / checkpoint / standby keys.

**The owner can also:** freeze claims (the guardian and a freeze-only sentinel can too; only the owner unfreezes) and,
while frozen, switch to the pre-registered standby voucher key; pause new orders, purchases or stakes; change prices of
hammers, skins, items, chat promos and the season pass (item, chat and pass prices are capped in the source); add one of the
fixed trading pairs; propose a buyback-burn; blank an abusive pool name.

**The owner can never:** mint HAMR or ore; change the 21,000,000 cap, the emission curve or the claim limits; change the
constant fee rates; move, freeze or burn anyone's HAMR, ore, hammers, stakes or escrow; withdraw the buyback-burn reserve.
Pausing new activity never blocks cancelling orders, red-packet claims and refunds, withdraw transfers or exiting a
stake. (A claim freeze is separate: it stops `hamr-claim` until the owner unfreezes.)

A registered module can only act on the signing player's own unlisted hammers and items within the limits enforced by
the target contract; it can never mint HAMR or ore or touch anyone else's assets.

## Known limitations

- **Off-chain records.** Mined HAMR, ore, block counts and hammer wear are recorded by the game server until they are
  claimed. Until then, players rely on the server's records. The on-chain limits above bound what can ever be minted,
  but they cannot prove an individual player's off-chain balance.
- **The block draw runs on the server** and is not verified on-chain.
- **Signing keys.** A stolen voucher key can claim only what the latest checkpoint still leaves unclaimed, within the
  daily caps; checkpoints need a second, separate key.
- **Token authorization is `tx-sender`-based** (standard SIP-010): any contract you sign a transaction for can move your
  HAMR or ore. Sign with deny-mode post-conditions.
- **Email-login accounts** store a password-encrypted private key blob on-chain (`hamr-vault`); its safety depends on the
  strength of the password.
- The contracts have been reviewed internally only. Use them at your own risk.

## Repository layout

| Path | What it is |
|---|---|
| [`deployed/mainnet/`](deployed/mainnet/) | **Live mainnet.** Exact on-chain source of every mainnet contract, byte-for-byte. |
| [`testnet-history/`](testnet-history/) | Notes on the earlier testnet generations (archived). |
| `deployed/hamr8/`, `v5/`, `contracts/`, `tests/`, `legacy/`, `docs/SECURITY.md` | Testnet history, see below. |

## Testnet history

Before mainnet the game ran on Stacks testnet through several contract generations. That material is kept for
reference only and **does not describe the mainnet design** (the testnet sets used a different mining model):

- [`deployed/hamr8/`](deployed/hamr8/) — exact source of the last testnet set (`hamr8-*`).
- [`v5/`](v5/) — the testnet release candidate and its test suite.
- `contracts/`, `tests/` — earlier testnet generations (v2/v3) with their tests.
- `legacy/` — early prototypes.
- [`docs/SECURITY.md`](docs/SECURITY.md) — the internal review of the testnet sets.
- [`testnet-history/README.md`](testnet-history/README.md) — the previous README of this repository, unchanged.

## Reporting a security issue

Please open an issue in this repository, or a private security advisory via the repository's *Security* tab for anything
that could put user assets at risk. Never post private keys or seed phrases.

## License

MIT — see [LICENSE](LICENSE). © 2026 HAMR contributors.
