# Security

This document covers the v5 release candidate in [`v5/`](../v5/). It is an **internal review by the project's contributors,
not a third-party audit.**

## Method (2026-12-13)

1. Manual review of every public function of the 15 v5 contracts: authorization (`tx-sender` / `contract-caller`), integer
   overflow / underflow and division by zero, cross-contract calls and trait arguments, escrow custody and refunds, randomness,
   difficulty / halving / supply, referral split, cart lock, durability, Lv6 cap, pause semantics, owner powers, migration seals.
2. A simulation test suite (`v5/tests`, Clarinet SDK) with a normal path and attack paths for every public function:
   unauthorized callers, phishing contracts calling owner functions, privileged hooks called by other contracts, double claims /
   double settlement, zero and over-limit amounts, self-trades, same-block cancel/fill races, pause behaviour, escrow balances
   returning to zero, a malicious SIP-010 token.
   **77 tests, 130/130 public functions exercised; Clarity line coverage ≈ 89% across the 15 contracts.**
3. Real testnet transactions in deny-mode post-conditions for the flows simulation can't show (post-condition aborts,
   multi-block commit-reveal, migration seals), on a dedicated verification deployment.

## Findings

| ID | Severity | Area | Finding | Status |
|---|---|---|---|---|
| H-1 | High | `core.steal` | The raid roll used the previous block hash and paid out in the same transaction. An attacker could add a post-condition "core must pay me ≥ 1 HAMR": a losing roll aborted the whole transaction (fee and daily raid refunded), giving free retries every block. Reproduced on testnet. | **Fixed:** commit-reveal. `steal` only commits; `settle-raid` (anyone, one block later) reveals using the hash of the block that contains the commit; `claim-cart` settles a pending raid first. |
| H-2 | High | `hammer` migration | The legacy (v2) hammer import was not closed by `seal-import`, and the v2 hammer contract could still sell levels for testnet STX, so levels could be bought there cheaply and imported. Reproduced on testnet. | **Fixed:** `seal-import` closes both import paths; the deployment script seals in the same transaction batch as the import. |
| M-1 | Medium | `redpacket.claim` (lucky draw) | Same pattern as H-1: the share was computed and paid in the claim transaction, so a claimer could abort small shares. | **Fixed:** lucky-draw claims reserve a slot; amounts are drawn one block later in claim order by `settle` (anyone, also run by the next claim and by refund). |
| M-2 | Medium | `core` admin parameters | Ranges were wide enough (raid window up to 1,000 blocks, 100 raids/day, veins up to 50% of the pool, 1-block days, zero cooldown) to turn raids into a way to drain other players' carts. | **Fixed:** raid window ≤ 60 blocks, ≤ 10 raids/day per level, veins ≤ 20%, day ≥ 144 blocks, new-account cooldown ≥ 20 blocks. |
| M-3 | Medium | `node.add-reward-asset` / market pairs | Owner-registered assets are arbitrary contracts. A malicious token cannot take anything out of the node or market contracts (Clarity 4 `as-contract?` allowances only let the named asset leave — tested), but its `transfer` runs with the *trader's* authority and could move the trader's HAMR. | **Mitigated:** new one-way `seal-assets`; the deployment registers sBTC / USDCx / USDT and seals in the same batch. Deny-mode post-conditions in the app limit any outflow. |
| L-1 | Low | `core` difficulty | The first retarget measured time from deployment instead of the migrated chain's epoch start. | **Fixed:** continues the previous core's epoch clock when still in the snapshot epoch. |
| L-2 | Low | `market.remove-liquidity` | Division by zero on an empty pool (transaction failed, no funds at risk). | **Fixed.** |
| L-3 | Low | `pass` | Read the core's full player view (over public read-only cost limits). | **Fixed:** new cheap `core.get-stats`. |
| L-4 | Low | `hammer` listings | A listed hammer can still mine, so durability may drop before a purchase; price is guarded, durability isn't. | Open (needs a new `expect-dur` argument). |
| L-5 | Low | veins | The miner who opens a vein learns its seed seconds before others. | Accepted. |
| I-1 | Info | all tokens | SIP-010 authorizes by `tx-sender`; any contract a user signs for can move the user's HAMR / ore. | By design; deny-mode post-conditions. |
| I-2 | Info | randomness | Block producers could influence block hashes by withholding blocks. | Accepted (low value). |
| I-3 | Info | `node` | Displacing the smallest node scans all 2,100 seats; not tested at full scale. | Open. |
| I-4 | Info | `core` halving | Rewards halve per 210,000 blocks as in Bitcoin, counted from block 1; the `next-halving` read-only is off by one. | Accepted. |
| I-5 | Info | migration | Until `seal-airdrop`, the owner could airdrop up to the snapshot total to any address. | Mitigated: the airdrop fills the cap exactly and is sealed in the same batch; anyone can verify the airdrop events against the published snapshot. |

Verified with no issue found: owner checks on every admin function and phishing resistance; privileged hooks
(`token.mint`, `ore.mint`, `hammer.on-mine`, `node.on-block`, `core.quest-pay`) accept only their intended caller; escrow in the
order book, ore market, hammer bids, red packets, node stakes / exits and reward carts can only go back to its owner or to the
counterparty at the price the owner set; refunds and claims work while paused; referral 5% from the second block; 6-block cart
lock; durability and repair; Lv6 cap 210 and one self-fused Lv6 at a time; Lv6 parameters only increase.

## Mainnet admin model (planned)

1. **Multisig owner.** Deploy from a Stacks M-of-N multisig address (e.g. 2-of-3 with hardware keys). Because `OWNER` is the
   deploying principal, every owner function then needs M signatures with no contract change.
2. **Time-locked sensitive changes.** Fee-wallet and fee-rate changes become two-step: `propose` (visible on-chain) →
   wait `DELAY` (≈ 7 days of Bitcoin blocks) → `execute` (anyone). The owner can cancel; nothing takes effect early.
   Pause stays immediate because it only stops new actions. Reference implementation: `v5/contracts/test/timelock-example.clar`
   (tested in `v5/tests/t8-views-admin.test.ts`).
3. **Separate roles.** Chat moderation keys are not the contract owner key.
4. **Seal everything one-way** that is only needed at launch (airdrop, hammer import, reward assets).

## Reporting

Open an issue, or a private security advisory under the repository's *Security* tab for anything that could affect user
assets. Please never include private keys or seed phrases.
