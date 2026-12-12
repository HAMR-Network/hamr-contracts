# 雷神之锤 Thunder Hammer (HAMR) — 安全审查与加固（Stacks 测试网）

> 本文是 2026-12-10 的开发方自查记录快照，文中提到的 docs/*.json、截图等内部文件不在本仓库。之后新增的 hamr2-node / hamr2-orderbook / hamr2-redpacket / hamr3-* 合约的测试见 tests/。
> Snapshot of the developer self-review dated 2026-12-10; referenced internal logs/screenshots are not in this repo.

日期：2026-12-10（19:00–19:55 CST）· 范围：合约、前端、邮箱保险库、Cloudflare Worker · 只在测试网，没花真钱、没注册新账号、没碰主网。

> 这是开发方自查，不是第三方审计。主网前必须找独立审计（见第 6 节）。

## 0. 结论摘要（中文）

- **用户资产优先**：新部署的安全版合约 `hamr2-*` 里，开发者 / owner 没有任何函数能增发 HAMR、转走或冻结没收或销毁用户的币、锤子、矿车、流动性或保险库条目；暂停开关只停新操作，**领矿车、移除流动性、提币始终可用**。这一点有单元测试（列出全部 public 函数做白名单比对）和测试网实测。
- **每笔前端交易都改成 Deny 模式 + post-condition**（“最多付出 / 至少收到”），合约多转一分钱整笔交易就失败。测试网实测：故意写紧的 post-condition 被链上拒绝（abort_by_post_condition），不扣币。
- 修掉的主要问题：偷矿可被“输了就回滚”的包装合约刷成 100% 成功；二手锤卖家可在买单待确认时抢先改高价（旧前端 Allow 模式下买家会被多扣）；升级 / 皮肤 / 护盾 / 偷矿 / 提币费可被 owner 中途调高；所有交易 Allow 模式；owner 函数可被钓鱼合约借用；邮箱密码 KDF 偏弱、密码规则只有 8 位；Worker CORS 对所有网站开放。
- 还没修 / 待决定的事见第 5 节（旧合约资产、偷矿随机数可预测、主网多签、依赖库告警、自有域名等）。

## 0. Summary (English)

- New security release `hamr2-*` deployed on testnet. No owner/dev function in it can mint HAMR or move, freeze-and-seize, or burn any user's tokens, hammers, carts, LP shares or vault entry. Pause switches only stop new actions; claiming carts, removing liquidity and withdrawing always work. Verified by unit tests (exact public-function whitelist per contract) and on testnet.
- Every frontend transaction now uses deny-mode post-conditions. On testnet a deliberately too-tight post-condition was aborted on-chain with no funds moved.
- Fixed: revert-on-loss raid wrapper, hammer-listing price front-run, owner fee/price front-run, allow-mode transactions, owner phishing via tx-sender, weak email KDF/password policy, open CORS, XSS surfaces, missing CSP, clickjacking, phishing-domain warning.
- Open items needing a decision or an external audit are in sections 5–6.

## 1. 新部署（测试网，部署者 = 开发者钱包 ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A）

| 合约 | 部署交易 |
|---|---|
| hamr2-token | 0x12d9391f520d614c278e69866fa5a709ef0a2804faa726639a006fa760a5e625 |
| hamr2-hammer | 0xedc9c97234345947e620699cee351d5f59db7321a3adaeae9fbf656e416c760c |
| hamr2-core | 0x969a01c55ebc8e1fef87c74f25047c85bc7f25286a1720954a7c741ec688372e |
| hamr2-market | 0x53a525d318c16a8fcdbc543d8d6b154df7c3621fcf7e0bab62d1c16d2e07c54f |
| hamr2-withdraw | 0x5a563ff60134150be5ab0ce778b6d075c12606737b2b31211b37ad24ce680342 |
| hamr2-withdraw-multi | 0x295d94554825c223596e006924c768d72b52de3a6d895f2d1c05b1d6c240976a |

沿用不变：mine-referral（邀请登记，无资产）、mine-vault（保险库）、test-usdt、hamr-ft-trait。参数与旧版相同（矿车锁 30 块、偷矿费 1、护盾 5、富矿脉每 5 块、新号冷却 20 块）；四个交易对和三个提币币种已加白名单；开发者钱包挖了 12 块（测试 HAMR）并给四个池子注入流动性（docs/setup-hamr2.json、seed-hamr2.json、mine-hamr2.json）。

前端：GitHub Pages commit **d1624dfd324ac4b22d9195ded7c58b5b8be2d70c**（安全版 + 比特币主链只读资产）→ **78a6661ce5a243e035873a127e8d1b28558ef24f**（护盾/偷矿确认框用缓存参数，修复限流时确认框迟迟不弹）。线上 index.html md5 = d4d5a97acbcde8dd1920c0aa05af1d0d，与本地构建一致。
Worker：mine-testnet-api 已更新（CORS 白名单、/api/salt、/api/update、v2 记录），旧版备份 backend/worker.v2.backup.js。

## 2. 发现与处理（按严重程度）

### 高 High
| # | 问题 | 处理 |
|---|---|---|
| H1 | 前端所有交易（本站钱包 + Leather/Xverse）都是 `postConditionMode: allow`，签名时看不到、也限制不了实际转出的资产。 | **已修**：chain.js / auth.js 一律 Deny；main.js 给每个会转出资产的调用写 post-condition（见 3.3 表）。测试网实测 Deny 模式的兑换、提币、领矿车、升级、偷矿、护盾、挖矿全部成功，写紧的条件被链上拒绝。 |
| H2 | 二手锤 `buy-hammer(id)` 没有价格参数：卖家看到买单在内存池里，可用更高手续费重新挂单（改价或改币种）抢先上链，买家按新价付款（Allow 模式下不会被拦）。 | **已修**：`buy-hammer(id, expect-price, expect-stx)`，不一致即 err u215；前端同时加 post-condition（买家最多付这个价，卖家必须交出这把锤子 NFT）。单测覆盖。 |

### 中 Medium
| # | 问题 | 处理 |
|---|---|---|
| M1 | 偷矿 “输了就回滚”：写一个包装合约调用 `steal`，结果失败就让整笔交易报错回滚，偷矿费和当天次数都不扣，反复重试直到成功（锁定矿车 10% 被稳定偷走）。 | **已修**：`steal` 要求 `contract-caller == tx-sender`（只能直接调用，err u330）。单测用 attacker 合约验证被拒。 |
| M2 | owner 可在用户交易待确认时调高价格/费用：锤子升级价（无上限）、皮肤价、偷矿费/护盾价（无上限）、提币费（≤10%）。 | **已修**：`upgrade-with-mine/stx(max-price)`、`buy-skin(skin, max-price)`、`steal(id, max-fee)`、`buy-shield(max-price)`、`withdraw…(…, max-fee)`；偷矿费/护盾价上限 100 HAMR；多币提币最低手续费上限 1 个单位。前端传入页面显示的数值 + post-condition。 |
| M3 | owner 函数用 `tx-sender` 判断：开发者钱包如果调用了任何恶意合约，该合约可以借它的身份改费率、改收款钱包、暂停等（管理员钓鱼）。 | **已修**：hamr2-* 所有 owner 函数要求 `tx-sender == OWNER 且 contract-caller == OWNER`。单测：owner 通过 attacker 合约调用被拒。 |
| M4 | 没有紧急暂停（core 完全没有；市场只能逐个交易对停）。 | **已修**：core / market / hammer 各有 `set-paused`。暂停只拦新操作：core 停 挖矿/偷矿/护盾/富矿脉/签到；market 停 兑换/加流动性；hammer 停 领锤/升级/皮肤/挂单/购买。**claim-cart、remove-liquidity、cancel-listing、use-skin、提币永不暂停。** 提币合约故意不加暂停：它只转用户自己的币，暂停只会挡住用户、不能保护任何资产。测试网实测：暂停市场后兑换被拒（u406）、移除流动性成功、恢复。 |
| M5 | 兑换允许 `min-out = 0`（无滑点保护）；前端移除流动性传 0/0。 | **已修**：合约要求 min-out > 0（u409，测试网实测）；前端兑换默认 1% 滑点，可选 0.1/0.5/1/2/5%，移除流动性按池子比例 99% 设最小值。 |
| M6 | 邮箱保险库密文公开在链上，任何人可离线暴力破解；旧 KDF = PBKDF2-SHA256 20 万次、盐 = 邮箱，密码最少 8 位无其他要求。 | **已修（部分）**：v2 = PBKDF2-SHA256 **60 万次 + 每用户随机 16 字节盐**（密文头 0x02|salt|iv|ct，≤160 字节）；新注册密码 ≥10 位、须含字母和数字、弱密码表 + 不能含邮箱名；旧账号登录成功后自动重新加密并调用 mine-vault `update` 写回链上（只有本人地址能改），写入前本地自检能解开才提交，失败就继续用旧版、不影响登录。线上实测两个旧账号升级成功、升级后同一密码同一地址登录。仍然是“弱密码可被离线猜”，见 5。 |
| M7 | Worker CORS 反射任何来源（仿冒网站可直接用后端）。 | **已修**：只允许 wei1987607.github.io、localhost 开发端口、capacitor://localhost。实测 Origin: evil.example 拿到的是官方域名。 |
| M8 | 偷矿随机数 = 上一个 Stacks 块的 id-header-hash，交易提交前大致可算。 | **未修**（需要 commit-reveal 改玩法），只靠 M1 去掉了“免费重试”。见 5。 |

### 低 Low / 信息 Info
| # | 问题 | 处理 |
|---|---|---|
| L1 | toast 用 innerHTML，链上/接口错误字符串会被当 HTML。 | **已修**：toast 改 textContent；活动日志里的交易结果 esc()；explorer 链接只接受 64 位十六进制 txid。邀请码合约限制 A–Z0–9，地址都是 c32；比特币资产卡全部用 DOM + textContent，铭文 id 正则校验后才拼缩略图地址。 |
| L2 | 无 CSP。 | **已修**：meta CSP：default-src 'none'；script-src 只允许内联主脚本的 sha256；connect-src 只有 api.testnet.hiro.so、Worker、mempool.space、turbo.ordinalswallet.com；img-src 'self' data: cdn.ordinalswallet.com；worker-src blob:（挖矿线程）；object/frame/base/form 全禁；无 eval（实测连 Playwright 的字符串 eval 都被拦）。每次构建自动算哈希（scripts/build_web.sh）。 |
| L3 | 点击劫持：GitHub Pages 不能发 X-Frame-Options / frame-ancestors。 | **已修（JS 方式）**：页面在 iframe 里直接清空并尝试跳出。实测被嵌入时不渲染。 |
| L4 | 仿冒网站。 | **已加**：顶部常驻“官方网址 wei1987607.github.io/mine-testnet · 索要助记词即诈骗”；不在官方域名打开时显示红色警告。 |
| L5 | 本站钱包私钥在登录期间存在 sessionStorage（明文）。XSS 一旦发生可被读走。 | **缓解**：CSP + 转义；新增“会话自动锁定”（关 / 15 / 30 / 60 分钟无操作自动退出，实测 1 分钟档生效）；新邮箱账号未导出助记词时，挖矿页和账户页常驻备份提醒。未改成“只在内存、刷新即需重输密码”（体验代价大，见 5）。 |
| L6 | 保险库注册可被抢注：知道某人邮箱就能先用该 id 注册（或从内存池复制注册交易），对方无法在链上注册 / 之后无法用 update 升级。只能造成拒绝服务，拿不到私钥。 | **未修**，见 5。 |
| L7 | 市场首个 LP 决定价格；sBTC / USDCx 池子很小（几百 sats / 0.1 USDCx），价格容易被推动。 | 信息：兑换有 min-out 和 post-condition 保护；不影响他人资产。 |
| L8 | 平台费向下取整，极小额兑换手续费为 0。 | 信息：只影响开发者收入。 |
| L9 | Worker 限流用 KV，最终一致，短时间并发可略超限。 | 信息。 |
| L10 | npm 依赖：`npm audit` 24 条（17 high），全部来自 @stacks/connect 带进来的 WalletConnect / reown / viem / ws / zod（主要是 DoS 类）。 | **未修**：升级 @stacks/connect 可能是大版本、会影响钱包登录，沙箱无法实机测插件钱包，先不动。lockfile 已存 web/package-lock.json。 |
| I1 | 重入：Clarity 不允许合约回调自身；外部代币 trait 调用用 `as-contract?` + 资产额度（with-ft / with-stx）限定，恶意代币最多动到它自己的额度。交易对白名单由 owner 控制。 | 已复核。 |
| I2 | 整数：Clarity uint 溢出 / 下溢直接中止交易，不会回绕。 | 已复核。 |
| I3 | 无无界循环：fold / list 都有上限（recent-blocks 10、pool-keys 20）。 | 已复核。 |
| I4 | 挖矿 nonce 抢跑：哈希里含矿工地址，别人拿到 nonce 也没用。 | 已复核。 |
| I5 | 邀请刷量：分成从奖励里切 5%，不增发；开小号互邀总量不变。 | 已复核。 |
| I6 | 代币 transfer / burn 用 tx-sender（标准 SIP-010 写法）：用户调用的任何合约都能动用户自己的 HAMR。 | 本站交易靠 Deny post-condition 拦截；用户在其他 dapp 用 Allow 模式签名仍有风险。主网前审计决定是否改结构。 |

## 3. 用户资产安全清单 / User-asset safety checklist

“已验证”= 有测试或测试网实测；“代码复核”= 只读代码确认，没有单独测试。

| # | 项目 / Item | 状态 / Status | 证据 / Evidence |
|---|---|---|---|
| 1 | 开发者 / owner 不能增发 HAMR（只有 hamr2-core 在 PoW 出块时能 mint；configure-mining 只能在第 0 块前调用）。Dev cannot mint. | ✅ 已验证 | 单测：deployer 调 mint → err u100；public 函数白名单（token 只有 burn/mint/transfer）。 |
| 2 | 没有任何函数能不经本人签名转走、冻结没收或销毁用户 HAMR。No function moves/freezes/burns a user's HAMR without their signature. | ✅ 已验证 | transfer 要求 tx-sender = sender，burn 只烧 tx-sender；单测：deployer 转 A 的币 → u100。白名单测试确认没有隐藏管理函数。 |
| 3 | 锤子 NFT：owner 不能转移、销毁、改等级。Hammers cannot be taken. | ✅ 已验证 | SIP-009 transfer 永远 err u204；只有本人升级 / 本人挂单 + 买家付款才易手；白名单测试。 |
| 4 | 矿车：只有矿工本人能领；领取永不暂停；owner 不能动矿车或奖励池。Carts claimable by miner only, never paused. | ✅ 已验证 | 单测：三个合约都暂停时 claim-cart 成功、余额 +47.5；线上 Deny 模式领 10 辆成功。偷矿是玩法规则（锁定期内最多被偷 10%，规则页已写明）。 |
| 5 | AMM 储备：owner 不能提走池子，只能拿手续费。Owner cannot drain pools beyond fees. | ✅ 已验证 | 单测：owner 移除 LP → u408；唯一 LP 退出后合约 HAMR / sBTC 余额 = 0。 |
| 6 | 暂停时流动性始终可撤。LP removal never paused. | ✅ 已验证 | 单测 + 测试网 0x18a0b5…（暂停中移除成功）。 |
| 7 | 暂停时提币可用（提币合约没有暂停）。Withdrawals never paused. | ✅ 代码复核 | hamr2-withdraw / -multi 没有 paused 变量；用户也可直接 transfer。 |
| 8 | 价格 / 费用不能被抢先调高（升级、皮肤、二手锤、偷矿、护盾、提币）。No surprise price/fee. | ✅ 已验证 | 单测 4 条（u215 / u332 / u604 / u615）；测试网 max-fee 过低被拒 0x2fe434…。 |
| 9 | 兑换必须有滑点保护。Swaps require min-out. | ✅ 已验证 | 测试网 0xbf0033…（min-out 0 → u409）。 |
| 10 | 每笔前端交易 Deny + post-condition。Deny-mode PCs on every user tx. | ✅ 本站钱包已验证；⚠️ Leather/Xverse 未实机 | 线上交易记录显示 post_condition_mode = deny（领矿车 1 条、偷矿 2 条、升级 1 条、护盾 1 条、兑换 2 条、提币 1 条）；写紧条件被拒 0xd21fb6…。插件钱包代码同样传 deny + postConditions，但沙箱装不了插件，**没实测**。 |
| 11 | owner 函数不能被钓鱼合约借用。Owner functions phishing-proof. | ✅ 已验证 | 单测：owner 经 attacker 合约调用 → u400 / u300。 |
| 12 | 偷矿不能“失败回滚”刷成功率。No revert-on-loss raids. | ✅ 已验证 | 单测：attacker.steal-or-revert → u330。 |
| 13 | 保险库条目只有本人地址能改。Vault entry only updatable by owner. | ✅ 代码复核 + 实测本人升级成功 | mine-vault update 检查 owner；两次线上升级都是本人地址。 |
| 14 | 邮箱密码升级不会把用户锁在外面。KDF migration never locks users out. | ✅ 已验证 | 写入前自检；旧 → 新两个账号线上升级后同地址登录；Worker-only 旧账号仍可登录（kdf 1）。 |
| 15 | 私钥 / 助记词不离开浏览器明文。Keys never leave the browser in plaintext. | ✅ 代码复核 | 链上和 Worker 只存密文与 sha256(登录凭证)；导出需再输密码。 |
| 16 | 网页不能执行注入脚本（CSP + 转义）。 | ✅ 已验证（CSP 实测拦截 eval；所有页面 0 条 CSP 违规） | — |
| 17 | 开发者私钥安全（测试网为单一热钱包）。 | ❌ 测试网可接受，主网不行 | 主网需硬件钱包 / 多签，且 OWNER 现在是常量、不能转移。 |
| 18 | 旧合约（hamr-* / mine-*）里的测试资产。 | ⚠️ 未迁移 | 旧合约没有管理员没收函数，资产仍归各地址，可直接调用旧合约领取/提走；新前端不再显示旧资产（见 5）。 |

## 4. 测试与验证记录
- 单元测试 **140/140** 通过（新增 tests/hamr2.test.ts 10 条 + 原 130 条），docs/test-results-hamr2.txt。测试专用恶意合约 contracts/contracts/test/attacker.clar（只在 simnet）。
- 测试网链上验收 docs/e2e-hamr2-state.json（9/9 符合预期）：Deny 兑换成功 0x31dc31…；写紧 post-condition 被拒 0xd21fb6…；min-out=0 被拒 0xbf0033…；暂停 0xcb7f52… → 暂停中兑换被拒 0x3f300e… → 暂停中移除流动性成功 0x18a0b5… → 恢复 0x24f30a…；max-fee 过低被拒 0x2fe434…；提币成功 0x5279447f…。另有 post-condition 是否覆盖销毁的探针（旧 hamr-token）：有条件成功、无条件 abort_by_post_condition（销毁也受 post-condition 约束）。
- 线上页面（https://wei1987607.github.io/mine-testnet/ ，390px，屏蔽 workers.dev 模拟大陆）：旧邮箱账号登录 → 自动升级加密成功 → 再登录走 v2、地址不变；新账号注册（弱密码被拒两次，强密码通过）→ 上链保险库 → 新设备登录；Deny 兑换（1% 滑点）、提币 0.3 STX、浏览器挖矿 6 块连续上链、领矿车 10 辆、升级 Lv2、偷矿（失败一次，费用按 post-condition 扣 1 HAMR）、护盾；中英文切换、EN 页只剩语言按钮“中文”两个汉字、三个页签无横向溢出；全程 0 条 CSP 违规、0 个页面错误。Worker 路径登录（未上链的旧账号）正常。会话自动锁定与 iframe 防嵌入在本地构建上实测。
- 截图：docs/screens/sec-local-{en,zh}-me.png、sec-live-zh-mine.png、sec-live-en-me.png、btc-local-zh.png、btc-card.png。
- 副作用：测试网上开发者钱包和测试账号多发了几十笔交易（测试 STX 网络费，无真实价值）。

## 5. 未修 / 待决定
1. **旧合约资产**：hamr-* 旧版合约里还有测试账号的 HAMR、矿车、LP（测试网、无价值）。新币不能从旧币 1:1 迁移而不给开发者增发权（旧合约还能继续挖，迁移会被无限套利），所以这次是“新合约重新开始”。要不要在页面上加一个“旧版资产”只读 + 领取入口？
2. **偷矿随机数可预测**（M8）：彻底修要改成 commit-reveal（先提交，下一块再揭晓），玩法上要两步操作。是否改？
3. **主网管理权**：开发者钱包换成硬件钱包或多签；OWNER 做成可转移 + 时间锁（改费率 / 暂停要提前公示）。
4. **邮箱钱包**：链上密文永远可被离线猜密码；60 万次 PBKDF2 只是加大成本。主网可考虑 scrypt/Argon2（WASM）+ 更长密码，或只推荐 Leather/Xverse；可选把私钥改成“只在内存、刷新需重输密码”。保险库抢注（L6）要改合约（例如注册需本人签名的邮箱验证码），需要发信服务。
5. **依赖告警**（L10）：升级 @stacks/connect 需要有人用真实 Leather/Xverse 实测。
6. **自有域名 + HSTS**：比 github.io 更容易防仿冒，需要买域名。
7. **Leather/Xverse 的 Deny post-condition** 未实机测试（沙箱无插件）。需用真实钱包各签一笔兑换，确认钱包弹窗里显示“最多付出 / 至少收到”并能成功。

## 6. 主网前必须由第三方审计的内容
- 全部 Clarity 合约（hamr2-core 经济参数与矿车/偷矿/富矿脉、AMM 数学与舍入、多币白名单与 trait 调用、提币、邀请、保险库）。
- Clarity 7 实际行为（本地单测跑在 Clarity 6 simnet，测试网是 Clarity 7；链上验收一致，但审计要在目标版本上复核）。
- 前端签名流程与 post-condition 生成、邮箱钱包加密方案、Worker、依赖供应链。
- 经济与合规：挖矿收益展示、费用去向、所在地限制（页面已有声明，法律意见需另行获取）。

## 7. 比特币主链资产（只读）— 同一版本附带
- 位置：我的 › 账户（钱包卡下方）。标题「比特币主链资产（只读，不可在游戏内交易）/ Bitcoin L1 assets (read-only)」。
- 数据源（均无需 API Key，已测试）：BTC 余额 mempool.space `/api/address/{addr}`；BRC-20 / Runes / 铭文 Ordinals Wallet 公共接口 `turbo.ordinalswallet.com/wallet/{addr}/brc20-balance | rune-balance | inscriptions`；缩略图 `cdn.ordinalswallet.com/inscription/preview/{id}`（只对 image/* 显示）。Hiro 的 Ordinals/BRC-20/Runes API 已于 2026-03 停用（实测 403 Missing Authentication Token），ordinals.com 对沙箱返回 Cloudflare 403，所以没用。
- 安全：只读，不签名、不转账；所有返回的名字 / 代号用 textContent；CSP 只放行这三个主机。邮箱账号显示“没有比特币地址”的说明；Leather/Xverse 登录时记下钱包返回的 BTC 地址（payment + ordinals），UniSat/OKX 用签名时的地址；此前已登录的插件钱包会话需重新连接一次。
- 实测：用一个公开主网地址（bc1pvwh2…247aq8）模拟比特币钱包会话：BTC 0.00001968（与 mempool 一致）、Runes 1 条、铭文 3 个（2 张图片缩略图加载成功、1 个文本铭文显示类型）、BRC-20 为 0 时显示“没有 BRC-20 余额”。**没有找到持有非零 BRC-20 的地址来测表格行**（代码路径与 Runes 表相同）。


## 7. v0.2.3 新增：订单簿合约 hamr2-orderbook（2026-12-10 23:30，测试网）

部署 tx 0x1d2b629d4f6ac380b4ed39be28c4b218d46bd96092ae138a7e7bf937526f4727（部署者 = 测试网开发者钱包）。开发方自查，未经第三方审计。

- 资产托管：挂单时卖单托管 HAMR、买单托管计价币（STX / sBTC / USDCx / test-USDT）。托管只会流向：挂单人本人（撤单 / 完全成交后的取整零头）或按挂单人自己定的价格成交的对手方。
- 管理权限：public 函数白名单 = add-pair、buy、cancel、sell、set-dev-wallet、set-pair-enabled、set-paused（单测逐一比对）。owner 不能移动 / 冻结 / 销毁托管资产，手续费是常量 0.5%（不能调高），owner 检查同时要求 contract-caller。
- 撤单：只限挂单人（tx-sender），全额退回；暂停或交易对停用时仍可撤；撤单时必须传入该单自己的资产（否则 u801），防止用错币种从合约里取走别人的托管。
- 成交：吃单只成交点名的挂单，逐笔校验交易对、方向、限价、不是自己的单；点名顺序必须价格优先、同价按 id（时间）优先（u807）。已成交 / 已撤的单自动跳过。
- 取整：买单托管向上取整，成交按向下取整付款，完全成交时零头退回挂单人；卖方吃单时付款向上取整。随机 40 步测试验证「合约持有 = 全部有效托管之和」、每笔费用 = 所得的 0.5%。
- 前端：下单 / 吃单 / 撤单都是 Deny 模式 post-condition（我最多付出多少、合约最多付出多少）。
- 已知限制：合约不能自己扫描全簿，价格优先只在吃单方点名的范围内成立（前端负责挑最优）；一次最多吃 8 笔；最小单 0.1 HAMR；挂单 id 超过 1000 时前端只读前 1000 个。主网前需审计。

## 8. hamr2-redpacket（v0.2.5，2026-12-11，测试网，未审计）
- 托管：create 由发送者签名把 HAMR 转入合约；claim 须领取人直接调用（contract-caller = tx-sender，挡合约代领），每人每包一次；refund 过期后任何人可触发，但只付给 sender。
- owner 只有 set-paused（只挡新红包；领取 / 退回永不暂停）。没有任何函数能把托管 HAMR 付给 sender / 领取人以外的地址；不收费、不增发、不销毁。
- 过期用 stacks-block-time（区块时间戳）+ 86400 秒。
- 风险：拼手气随机数 = sha256(上一块 id-header-hash + 包 id + 领取人 + 序号 + 区块时间)。出块者可预测 / 影响；领取人可用 Deny 模式 post-condition「至少收到 X」让小额领取回滚再重试（付网络费换「重抽」）。测试网可接受；主网需改为 commit-reveal 或用未来块的种子两步结算。
- 群卡片伪造防护：Worker 收到 rp 消息时到 Hiro 核对交易（success、hamr2-redpacket.create、sender = 签名人、返回 id 一致），每个红包 id 只能发一张卡。

## 节点质押与 1% 手续费（2026-12-11，hamr2-node / hamr3-market / hamr3-orderbook）
- hamr2-node：质押 HAMR（≥10,000，最多 21 席，满员时质押更多者顶替最小者，被顶替者质押进入其本人退出队列，已赚奖励保留）；退出等待 10,080 Stacks 块，只能本人取回；奖励按 reward-per-share 累加器多币种分配，只来自市场手续费，不增发。管理员只能暂停新质押、登记奖励币；没有能移动/冻结/没收质押、退出或奖励的函数；暂停不挡退出、取回、领取。
- hamr3-market / hamr3-orderbook：总费率 1%，一半写死进 hamr2-node，一半进开发者钱包；无节点时那一半暂存在 hamr2-node（undistributed），有节点后分配，不进任何其他地址。
- 旧 hamr2-market / hamr2-orderbook 保持部署：LP 移除流动性、挂单撤单任何时候都可用（含暂停）。
- 测试：contracts/tests/node.test.ts（18 项）；接口与错误码 docs/NODE-FEE-SPEC.md。未审计。

## 9. v0.3.0 HAMR 使用场景（2026-12-12，hamr3-chat / hamr3-pass，测试网，未审计）

部署者 = 测试网开发者钱包 `ST1HJKE4K00FQ78WKA14SBMSV1XYKP88G39HSPJ2A`；交易 ID 见 `docs/deploy-v030.json`，脚本 `scripts/deploy_v030.mjs`，单测 `contracts/tests/v030.test.ts`（10 项；全套 215 项通过，`docs/test-results-v030.txt`）。核心合约 hamr2-core / hamr2-hammer / hamr2-token 未重部署、未改参数。

| 合约 | 部署交易 | 作用 |
|---|---|---|
| hamr3-chat | 0x13da4c97430c159826920d1f1109479d6976004887100f6b7b1851f13cc5f60e（块 1265427） | 聊天喇叭（kind 1）/ 置顶 1 小时（kind 2）：买家本人 `hamr2-token.burn`，100% 销毁 |
| hamr3-pass | 0x06fd2b6ca71ce50231fdacd5f699ba6958fd7c4fb5aa0e84b94c73d1c24d403d（块 1265428） | 月度赛季通行证：买家本人 50% burn + 50% 直接转开发者钱包（= hamr3-burner 的 dev-wallet）；奖励只有外观（称号 / 头像框 / 赛季皮肤） |

资产安全要点（单测覆盖 public 函数白名单）：
- 两个合约都**不托管任何资产、不增发**；唯一的资产移动发生在买家本人签名的那一笔 `buy` / `buy-pass` 里（burn 与转开发者都由 tx-sender 发出，Deny 模式 post-condition：买家发出 HAMR = 价格）。
- owner 只能：改价格（喇叭/置顶各 ≤ 100 HAMR，通行证 ≤ 1,000 HAMR，买家传 max-price 防抢跑改价）、为**未来**赛季设任务目标（当前和过去赛季不能改）、暂停。暂停只停新购买；`claim-tier`、`equip` 永远可用。没有任何函数能动用户的 HAMR、外观或通行证。
- `claim-tier` / `equip` 不移动任何资产（单测断言无 ft/stx/nft 事件）。通行证不给代币、不加算力：hamr2-core 不读 hamr3-pass。
- 通行证进度读 hamr2-core 的 `get-player-info.stats`（出块数、签到数），以购买时为基线；赛季 = `stacks-block-time` 按 UTC+8 换算的 YYYYMM（单测覆盖月末、跨年、闰年及 4 年逐周比对）。
- 喇叭 / 置顶的「显示」在 Worker：只有当 Hiro 上这笔交易 success、合约 = `<D>.hamr3-chat`、函数 = `buy`、发送者 = 签名的聊天用户、`kind` 一致、`msg-hash = sha256(消息原文)`、24 小时内，且收据 id 没用过（SQLite 唯一索引）时才发出。伪造 / 他人交易 / 改内容 / 重复使用均拒绝（`backend/test/v030_local.test.mjs` 11/11，线上冒烟 `docs/worker-v030-live-test.json`）。
- 已知限制：内容违规被管理员删除时，已销毁的 HAMR 不退（文案已写明）；前端发送前先做同一套文字过滤。付款上链后若服务器暂时读不到，前端把待发记录存在本机，下次打开聊天自动重试（24 小时内有效）。
- 改名卡（hamr3-items，已于 12-11 部署）本版接入：第一次设置昵称免费，之后每次改名要求链上 `rename-used` 大于服务器已记录次数，成功后服务器 +1。

未做（不能在不重部署核心合约的前提下实现，详见 PROGRESS-v030.md）：超频卡（24 小时算力 +10%）、矿车快领（跳过 30 块锁定）。

## 10. v0.3.1 创世锤活动合约 hamr3-genesis3（2026-12-12）
- 用途：前 1,000 名出块矿工（按各自第 1 块的高度先后，从 HAMR 第 1 块算起）免费领取称号「创世矿工 / Genesis Hammerer」和「创世锤」皮肤。纯外观，hamr2-core 不读取它。
- 资产：合约不调用任何代币 / STX / NFT 函数（单测断言源码无 stx-transfer / ft- / nft- / hamr2-token 调用，claim/equip 事件里除 print 外为空）。前端以 Deny 模式、零 post-condition 发送 claim / sync / equip，因此任何资产变动都会让交易失败。
- 无管理员函数：公开函数只有 sync / claim / equip。名额上限 CAP=1000 是常量；没有出售、转让、撤销、指定名额的函数；部署者与其他玩家权限相同。
- 排名无需信任：sync（任何人可调用，claim 也会先调用）每次按高度顺序读取 hamr2-core 的 get-block 最多 50 块，没见过的矿工依次获得下一个排名，满 1,000 停止。
- 已知限制：只读接口里不做预扫描（Hiro 只读调用 read_length 上限 200 KB，每次跨合约读 hamr2-core 约 21 KB），前端用 get-block 自行估算未同步区块里的新矿工；游标落后超过 50 块时，前端先替玩家发几笔 sync 再 claim（每笔一笔网络费）。
- 废弃部署：hamr3-genesis（tx 0xea258fa6…）、hamr3-genesis2（tx 0xbcdc522f…）因只读预览超出 Hiro 只读成本上限而弃用，没有任何调用、不持有任何资产。
