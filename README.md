# 雷神之锤 Thunder Hammer (HAMR) — Smart Contracts

[中文](#中文) · [English](#english)

## 中文

雷神之锤（Thunder Hammer，代币 HAMR）是一款比特币生态的挖矿链游。游戏合约用 Clarity 编写，运行在 Stacks（比特币 L2）上。**目前只部署在 Stacks 测试网**，测试网代币没有任何价值。

本仓库公开当前线上在用的全部合约源码、单元测试和安全自查记录，方便任何人审阅。

> ⚠️ **尚未经过第三方审计。** docs/SECURITY.md 是开发方自查记录，不能替代独立审计。

### 合约与测试网地址

部署者地址：`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A`

| 合约 | 用途 / Purpose | 测试网地址 / Testnet contract |
|---|---|---|
| `hamr2-token` | HAMR 代币（SIP-010），只有 hamr2-core 能按出块铸造，总量上限 2,100 万，无管理员增发/冻结<br>HAMR token (SIP-010); only hamr2-core mints per mined block, 21M hard cap, no admin mint/freeze | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-token`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-token?chain=testnet) |
| `hamr2-hammer` | 锤子 NFT：领取、升级、皮肤、二手转售<br>Hammer NFT: claim, upgrade, skins, resale | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-hammer`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-hammer?chain=testnet) |
| `hamr2-core` | 挖矿核心：出块、矿车、偷矿/护盾、签到<br>Mining core: blocks, carts, raid/shield, check-ins | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-core`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-core?chain=testnet) |
| `hamr2-market` | 多交易对 AMM（HAMR/STX 及白名单 SIP-010）<br>Multi-pair constant-product AMM (HAMR/STX + whitelisted SIP-010) | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-market`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-market?chain=testnet) |
| `hamr2-withdraw` | HAMR 提币（平台手续费在此合约收取）<br>HAMR withdrawal with platform fee | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-withdraw`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-withdraw?chain=testnet) |
| `hamr2-withdraw-multi` | STX 与白名单 SIP-010 资产提币<br>STX / whitelisted SIP-010 withdrawal | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-withdraw-multi`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-withdraw-multi?chain=testnet) |
| `hamr2-node` | 节点质押（最多 21 席）与交易手续费分成<br>Node staking (max 21 seats) and market-fee sharing | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-node`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-node?chain=testnet) |
| `hamr2-orderbook` | 链上限价订单簿（托管挂单）<br>On-chain limit order book (escrowed orders) | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-orderbook`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-orderbook?chain=testnet) |
| `hamr2-redpacket` | 聊天红包（托管、24 小时过期可退）<br>Chat red packets (escrow, 24h expiry) | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-redpacket`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr2-redpacket?chain=testnet) |
| `hamr3-market` | AMM v3：1% 手续费，一半进节点奖励池<br>AMM v3: 1% fee, half to the node reward pool | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-market`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-market?chain=testnet) |
| `hamr3-orderbook` | 订单簿 v3：手续费一半进节点奖励池<br>Order book v3: half of fees to the node reward pool | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-orderbook`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-orderbook?chain=testnet) |
| `hamr3-burner` | 销毁路由：锤子付款中 HAMR 部分销毁，STX 部分进回购销毁储备<br>Burn router: burns HAMR share, STX share to buyback-burn reserve | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-burner`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-burner?chain=testnet) |
| `hamr3-shop` | 商店封装：升级/皮肤/转售付款同笔拆分销毁<br>Shop wrapper splitting hammer payments into burn/dev in one tx | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-shop`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-shop?chain=testnet) |
| `hamr3-items` | 纯销毁道具：改名卡、彩色气泡、红包封面<br>Burn-only items: rename card, color bubble, red-packet covers | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-items`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-items?chain=testnet) |
| `hamr3-skins` | HAMR 支付皮肤（50% 销毁），外观用途<br>HAMR-priced cosmetic skins (50% burned) | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-skins`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-skins?chain=testnet) |
| `hamr3-chat` | 付费喇叭/置顶消息，100% 销毁<br>Paid chat horn/pin, 100% burned | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-chat`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-chat?chain=testnet) |
| `hamr3-pass` | 月度赛季通行证，奖励仅为外观<br>Monthly season pass, cosmetic rewards only | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-pass`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-pass?chain=testnet) |
| `hamr3-genesis3` | 创世锤子活动：前 1,000 名矿工免费领称号与皮肤，无管理员函数<br>Genesis Hammer campaign: first 1,000 miners claim a cosmetic title/skin; no admin functions | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-genesis3`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr3-genesis3?chain=testnet) |
| `mine-referral` | 邀请关系登记（无资产）<br>Invite/referral registry (no assets) | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.mine-referral`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.mine-referral?chain=testnet) |
| `mine-vault` | 邮箱账号保险库：只存密码加密后的私钥密文与登录凭证哈希<br>Email-account vault: stores only password-encrypted key blobs and proof hashes | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.mine-vault`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.mine-vault?chain=testnet) |
| `test-usdt` | 测试网专用模拟稳定币，无任何价值，水龙头可领<br>Testnet-only mock stablecoin, no value, faucet | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.test-usdt`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.test-usdt?chain=testnet) |
| `hamr-ft-trait` | 多交易对合约使用的最小 SIP-010 trait<br>Minimal SIP-010 trait used by multi-pair contracts | [`ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr-ft-trait`](https://explorer.hiro.so/txid/ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A.hamr-ft-trait?chain=testnet) |

说明：
- `hamr2-token` 与 `hamr2-hammer` 在测试网上省略了 `impl-trait` 一行（测试网没有对应的标准 trait 合约），其余代码与本仓库一致；其他合约源码与链上逐字一致（2026-12-12 通过 api.testnet.hiro.so 核对）。
- `contracts/test/` 下的合约（mock-sbtc、fake-token、attacker、rp-relay）只用于本地 simnet 测试，未部署。
- `legacy/` 是早期版本（mine-* v1–v4、hamr-*），已被 hamr2/hamr3 取代，仅作历史参考；它们仍在测试网上，但前端不再使用。旧合约没有管理员没收函数。

### 运行测试

需要 Node.js 20+。

```bash
npm install
npm test
```

测试基于 Clarinet SDK（simnet），使用 Clarinet 公开的默认 devnet 测试账户（settings/Devnet.toml）。2026-12-12 本地结果：15 个测试文件、220 个测试全部通过。

### 安全问题

发现安全问题请在 [GitHub Issues](../../issues) 提交。请不要在 Issue 中贴出任何私钥或助记词。

### 许可

MIT，见 [LICENSE](LICENSE)。

---

## English

Thunder Hammer (token: HAMR) is a Bitcoin-ecosystem mining game. Its contracts are written in Clarity and run on Stacks (a Bitcoin L2). **They are currently deployed on Stacks testnet only**; testnet tokens have no value.

This repository publishes the source of every contract the game currently uses, its unit tests, and the developer security self-review.

> ⚠️ **Not yet audited by a third party.** docs/SECURITY.md is a developer self-review, not an independent audit.

### Contracts and testnet addresses

Deployer: `ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A` — see the table above for each contract's purpose and testnet address.

Notes:
- On testnet, `hamr2-token` and `hamr2-hammer` omit the `impl-trait` line (no canonical trait contract on testnet); otherwise identical. All other contracts match the on-chain source exactly (checked via api.testnet.hiro.so on 2026-12-12).
- Contracts in `contracts/test/` (mock-sbtc, fake-token, attacker, rp-relay) are simnet-only test helpers and are not deployed.
- `legacy/` holds earlier versions (mine-* v1–v4, hamr-*) superseded by hamr2/hamr3, kept for reference only. They remain on testnet but the app no longer uses them; they have no admin seize functions.

### Running the tests

Requires Node.js 20+.

```bash
npm install
npm test
```

Tests use the Clarinet SDK simnet with Clarinet's public default devnet accounts (settings/Devnet.toml). Result on 2026-12-12: 15 test files, 220 tests passed.

### Reporting security issues

Please open a [GitHub Issue](../../issues). Never post private keys or seed phrases in an issue.

### License

MIT — see [LICENSE](LICENSE).
