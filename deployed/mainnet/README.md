# Mainnet deployment (Stacks mainnet)

Deployer: [`SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM`](https://explorer.hiro.so/address/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM?chain=mainnet)

Every `.clar` file in this folder is the exact source stored on-chain, fetched from the Stacks node through
`https://api.hiro.so/v2/contracts/source/<deployer>/<name>` and saved byte-for-byte (no trailing newline added).
You can check any file yourself:

```sh
curl -s https://api.hiro.so/v2/contracts/source/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM/hamr-token | jq -j .source | sha256sum
```

| Contract | Purpose | Deploy block | Explorer | sha256 of source |
|---|---|---|---|---|
| [`hamr-admin`](hamr-admin.clar) | Owner, guardian, fee wallet and gameplay-module registry, all changes behind a public time lock (1,008 burn blocks, about 7 days). | 9810759 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-admin?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x736f1d7979badaaa0b16bd48d5f6231168e7174e092578a557f94fa7f32c3938?chain=mainnet) | `b1ad20c5ce062a2b…` |
| [`hamr-referral`](hamr-referral.clar) | Invite registry: an account binds an inviter before its first hammer or first block; short invite codes. | 9810760 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-referral?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x0194235ab62033035ae59f301787cfcc99ebddd4daa1715ac1539bfc47089316?chain=mainnet) | `e3afc9bc7e3db1ed…` |
| [`hamr-vault`](hamr-vault.clar) | Email-login vault: password-encrypted key blob and login-proof hash per hashed email id. | 9810760 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-vault?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0xe5417f9cc31690e33bf0b482c96f5fb30bbc2daa94b675ea90ca0a6c1530be52?chain=mainnet) | `a02d22db4a573aaa…` |
| [`hamr-token`](hamr-token.clar) | HAMR, SIP-010, 8 decimals, 21,000,000 max. Mint is callable only by `hamr-claim`; airdrop cap 0, sealed. | 9810761 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-token?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x6623a1af59a5f3df8baf31e5de4fab69f8afc27ec16041b4d18646314898412d?chain=mainnet) | `95652b8809ae7ad3…` |
| [`hamr-node`](hamr-node.clar) | Node staking (min 4,000 HAMR, 210 seats, top 21 super nodes); daily split of the node share of market fees. | 9810761 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-node?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x76eef1ee6ba5606439aedcc510a26d162ceb85d3f181e3839c07396094c2a8b9?chain=mainnet) | `56930d056fdbe606…` |
| [`hamr-orderbook`](hamr-orderbook.clar) | HAMR limit-order book (escrowed, no AMM). Fee 1% of what each side receives, half to nodes, half to the fee wallet. | 9810762 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-orderbook?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x4bbd09172974a3c7711cca99fedca5786f1c0e3feb6110b03c2117b3cd907009?chain=mainnet) | `75449e4e9a793d0d…` |
| [`hamr-burner`](hamr-burner.clar) | Fee-wallet proxy and STX buyback-burn reserve (can only buy HAMR from the order book and burn it; no withdraw). | 9810763 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-burner?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x494edefcd9f9af80fa8ac6cb14e151fdcc2d3571c6cc671d67870a34b12522b8?chain=mainnet) | `db3586bba6b65726…` |
| [`hamr-ore`](hamr-ore.clar) | Six ore tokens (whole units). Minted only through `hamr-claim`; no admin function. | 9810763 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-ore?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x3cc0c41abd67d79dd0a6db21a9462a5a72567d6e614a2bf200f2a2012d285782?chain=mainnet) | `a46b2b49e069f4eb…` |
| [`hamr-hammer`](hamr-hammer.clar) | Hammer NFTs (SIP-009): levels, durability, repair, forging, Lv6 fusion (cap 210), skins, listings and bids (5% resale fee, burned). | 9810764 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-hammer?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x3d55090aa73ec5f2462fa4fffaf9d1d6b8548d481a3133d76ee55e7607421419?chain=mainnet) | `9384c73396c1fec9…` |
| [`hamr-items`](hamr-items.clar) | Burn-only items: rename cards, chat bubble time, red-packet covers (100% of the price burned). | 9810765 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-items?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x820deec92ac0e1767c8301c166f789ce0939360c17e636876c5522fbaa71e3ea?chain=mainnet) | `8bee01d431fb44ef…` |
| [`hamr-pool`](hamr-pool.clar) | Mining pools (teams): 100 HAMR creation burn, entry fee 50% burned / 50% treasury, cosmetic rewards only. | 9810766 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-pool?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0xa6e87d47993669cc7da584e1f279359ed3a2abbb016428848fb18fd7792d6b6f?chain=mainnet) | `1740fc0fb2d1bd00…` |
| [`hamr-claim`](hamr-claim.clar) | Mining settlement: verifies server-signed cumulative vouchers and mints HAMR and ore within the emission curve, checkpoint and daily caps. | 9810766 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-claim?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x4f3b3e3ed844330d48d6ceec0cfb03b45c0e975d3675d89d41a88117d756a55b?chain=mainnet) | `8f38addf43213d71…` |
| [`hamr-genesis`](hamr-genesis.clar) | Genesis Hammer: the first 1,000 distinct claimers can claim a cosmetic title and skin. | 9810767 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-genesis?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0xc2cb63ce8d6a7a5f0b528d4f2db3c398679ae54d527ebd2851748cc09f9d9f04?chain=mainnet) | `c40a7e3028a86479…` |
| [`hamr-withdraw`](hamr-withdraw.clar) | Send your own HAMR to another address: fixed fee 1%, minimum 0.1 HAMR. | 9810768 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-withdraw?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x8ad4a2c79e2758986da4efb795cd21ed4b1c0a1f30a8c6e46b3df62ef3416a52?chain=mainnet) | `d12642c65fdcf398…` |
| [`hamr-withdraw-multi`](hamr-withdraw-multi.clar) | Send your own STX or the other two whitelisted assets: fixed fee 1% with a per-asset minimum. | 9810769 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-withdraw-multi?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x413cc90910957e6f1fb4ad5f7c587e26a571d6740c05de59f2899a85cc94e173?chain=mainnet) | `91787094ac104ba4…` |
| [`hamr-pass`](hamr-pass.clar) | Monthly season pass: paid in HAMR (50% burned, 50% fee wallet); cosmetic rewards by mined blocks. | 9810770 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-pass?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0xb9d9b1f5d7124bf95c56daed226f9580bdf30f89abbe581c878ff3a84b09e7f0?chain=mainnet) | `6ebc56f4f53f25c7…` |
| [`hamr-oremarket`](hamr-oremarket.clar) | Player-to-player ore market priced in HAMR: 1% per side, half to nodes, half to the fee wallet. | 9811397 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-oremarket?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0xf3d1b0a4df38d709e171420f4520abbc17581d45e0b5d39c50fce92d651fc1be?chain=mainnet) | `736233760c7c410a…` |
| [`hamr-redpacket`](hamr-redpacket.clar) | Chat red packets: escrowed, 24 h expiry, unclaimed rest always refunded to the sender; no fee. | 9811397 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-redpacket?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x6cff224fe49d15d3215f5941e82063b8b09a739358bf18297c49168edf455312?chain=mainnet) | `522e80135c58e79b…` |
| [`hamr-chat`](hamr-chat.clar) | Paid chat horn / pin, 100% burned, receipt bound to the message hash. | 9811397 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-chat?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0x681f7ce266508f7fe2b863f31eebaf2299237a200bcd5f725aa817ed35079cdb?chain=mainnet) | `1d8241bd8eade4b0…` |
| [`hamr-forge`](hamr-forge.clar) | Lv7 / Lv8 workshop module for `hamr-hammer`. Deployed; its module registration was proposed through the time lock on 2026-12-29 and it can do nothing until that executes. | 9852233 | [contract](https://explorer.hiro.so/txid/SP17WKRK7XSSS1NDS4JE5F0R5TBF2CA2KB396TJTM.hamr-forge?chain=mainnet) · [deploy tx](https://explorer.hiro.so/txid/0xf52fd8e9fedaf21816a8136a3e5bf794eabd71622a450e7aa4317e6dbd9fff20?chain=mainnet) | `1dfe5a4c1cabc22f…` |

Full sha256 values:

```
b1ad20c5ce062a2b08b93ac917404c76a2d412c02d1e51bb6dfed7fb6cf4a259  hamr-admin.clar
e3afc9bc7e3db1edb72f1f1d84daea352d75043704b39c5be6ba2641fec13288  hamr-referral.clar
a02d22db4a573aaa164ef978637c030af9357fad3b0622a36eb3002e9674b0d1  hamr-vault.clar
95652b8809ae7ad3ac3a5a257ad6a0eb2743b78b6d14adef724c511c5e3d0d66  hamr-token.clar
56930d056fdbe60615e499fc8864fc5f935b92f10583ac040728dd1506693ffd  hamr-node.clar
75449e4e9a793d0de2fa08e2117692214a54dc03306604d53e7ace595c064ad4  hamr-orderbook.clar
db3586bba6b65726f54c17a5a9e6cd44abf62152b37195298ba9569aa89f3140  hamr-burner.clar
a46b2b49e069f4ebc0d77edc15c9d56e65848f146c31d9d467a4b61787439200  hamr-ore.clar
9384c73396c1fec9496d1c804eb72da10cb364fe48be2e2e5fd91478933b00c1  hamr-hammer.clar
8bee01d431fb44efd83b2885ef4d51de6cd8a35ec02de81c4925d3b5894c4531  hamr-items.clar
1740fc0fb2d1bd0072e923d3805f85c6464e91b173f063922d53c63dd2919da7  hamr-pool.clar
8f38addf43213d714a0cc25fa1de1b09cbca16b9dbc362984b79f2ea3a4ed813  hamr-claim.clar
c40a7e3028a864790dd6abd552d5b15737d376b7ae0c0c5227e0ed6e72a19585  hamr-genesis.clar
d12642c65fdcf3982b9e29a6036bb284ca08d5614ad06006cff75a24fb7eee49  hamr-withdraw.clar
91787094ac104ba4aa9a86c13e80c8934644ff21e938570fa4ecc98e955dbf29  hamr-withdraw-multi.clar
6ebc56f4f53f25c7fee6f070fc1b564024d07f316828f87d41583e4044ac88aa  hamr-pass.clar
736233760c7c410a81cfcf658f1eebd81cad9b23a99641f5ccaceda9909ec8aa  hamr-oremarket.clar
522e80135c58e79bfea0aff5f4afa9600ad0f3d9a6b9bab44ea8639363d22b77  hamr-redpacket.clar
1d8241bd8eade4b0c22e5be4c12887162dffbd14200d2adedcf98f77023df9ff  hamr-chat.clar
1dfe5a4c1cabc22fb27c5cad603f34ba372c1038591cd492778dc7b915c9f22a  hamr-forge.clar
```
