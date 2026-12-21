# CRW #36: macOS 27 capture probe archive

These are verbatim copies of the previously published synthetic diagnostic workflows. They are inert reference files outside `.github/workflows`; this archive does not run them. The probes do not ship with CRW or qualify a product release.

The same-binary comparison in [runner-images #15565](https://github.com/actions/runner-images/issues/15565) used the [archived runtime-parity source](fixtures/wk-runtime-parity/wk-runtime-parity.yml). It corresponds byte for byte to the tested file at commit `c0634a9403bf0ba3a7907bb15cbbc9fc789a188c` (SHA-256 `24c53acc24a6f43524f7d5ea70fddc1ad54fd0cb822f44fc556f78936cef18e4`).

- [Standard xcode-27 run job](https://github.com/danvilig/codex-remote-web/actions/runs/50720655938/job/156511869707)
- [Standard macos-26 run job](https://github.com/danvilig/codex-remote-web/actions/runs/50720655938/job/156512187046)
- [Web view reattachment control](https://github.com/danvilig/codex-remote-web/actions/runs/50721205982/job/156513644010)
- [Stock exact-window capture](https://github.com/danvilig/codex-remote-web/actions/runs/50716419193/job/156498499645)
- [ScreenCaptureKit filter comparison](https://github.com/danvilig/codex-remote-web/actions/runs/50715964739/job/156497085707)
- [Desktop control (not attempted; precondition failed)](https://github.com/danvilig/codex-remote-web/actions/runs/50710770271/job/156480499373)

## Original source and run inventory

| Archived source | Original commit | SHA-256 | Historical run |
| --- | --- | --- | --- |
| [appkit-foreground-roi](fixtures/appkit-foreground-roi/appkit-foreground-roi.yml) | `7a15bd11c5536d2d0f00203c8ca6dd4593334870` | `26ac11141beae2eee58f6a1fb2c4389e8cbccfeddb1c40532a5f690395dbf2d4` | [50715418769](https://github.com/danvilig/codex-remote-web/actions/runs/50715418769) |
| [appkit-launch-ab](fixtures/appkit-launch-ab/appkit-launch-ab.yml) | `89a0ab75b59777bb42432459af8888775c626bab` | `d17faaf553c2029fb9282d13dd21a0293d1ec087ed3523f2a60577b4ad068e93` | [50714875632](https://github.com/danvilig/codex-remote-web/actions/runs/50714875632) |
| [appkit-sck-control](fixtures/appkit-sck-control/appkit-sck-control.yml) | `d6ee52aaa5f368d2d60f302e1bbce43eddbd7240` | `deb27722d67725bb33c6b22539a0e6562e71d72e1266c66c23efe950e80d2b7f` | [50706801333](https://github.com/danvilig/codex-remote-web/actions/runs/50706801333) |
| [appkit-wk-control](fixtures/appkit-wk-control/appkit-wk-pair.yml) | `b18f30eb236bbb8f4d6260b6ec0e3e9dbb6de3f2` | `3a31f98dc52e55d6be4d20addf24c987cc61096529296e118b396fde2bde5dfb` | [50707385693](https://github.com/danvilig/codex-remote-web/actions/runs/50707385693) |
| [wk-display-filter](fixtures/wk-display-filter/wk-display-filter.yml) | `c8b0709ff882f230d624b32df1bf5e2ec6713eb2` | `b0fd28a1e13f1ecd247981a25832a1449f474ccf00ffdec499164595b35b6267` | [50715964739](https://github.com/danvilig/codex-remote-web/actions/runs/50715964739) |
| [wk-display-window](fixtures/wk-display-window/wk-display-window.yml) | `3b2aa238cf3c4a7bbe000e7c12a31ccc6092a6b9` | `ecd69f14ff670e45b0861719533f2cf2ac159141b5bf602f9c99979ecf100a7f` | [50710419169](https://github.com/danvilig/codex-remote-web/actions/runs/50710419169) |
| [wk-display-window-calibrated](fixtures/wk-display-window-calibrated/wk-display-window.yml) | `e08c282d9bae28d71112691126265090fb32a4f8` | `8b4cc14a53a4eae73c9f67def872e077e3f7e7851c9d8dd39aa56aad3bfcb271` | [50710770271](https://github.com/danvilig/codex-remote-web/actions/runs/50710770271) |
| [wk-launchservices](fixtures/wk-launchservices/wk-launchservices.yml) | `94cfd88b610f1c51533fad63c6a7706a81f03406` | `e0c49e0c14ab68e96007ecaed5f76a00f4cfe9f9137ca44e38494b4333c3008f` | [50713125915](https://github.com/danvilig/codex-remote-web/actions/runs/50713125915) |
| [wk-layer-backing](fixtures/wk-layer-backing/wk-layer-backing.yml) | `9bdb9a4a8ca556c184e2de483b516550c99fdcf8` | `3ffa4fb1d2ca7da19cecbcdedaa7f26a048bacff7144e26cb7b2c0a82a7aab1a` | [50721706915](https://github.com/danvilig/codex-remote-web/actions/runs/50721706915) |
| [wk-paint-order](fixtures/wk-paint-order/wk-paint-order.yml) | `49b999505f04a32fa8e1c6cf9ed96a2a5cbf96dc` | `38bd613588376183f01eefcad0324a4d46a83cad39a52839c4a3eb57eb85ddb8` | [50707922459](https://github.com/danvilig/codex-remote-web/actions/runs/50707922459) |
| [wk-reattach-sham](fixtures/wk-reattach-sham/wk-reattach-sham.yml) | `8aa839e3cdaed5297eb9d584782cecd4e5dcd5cf` | `6f1874c860ccf76acb7b28b12ffece920a6ebae05f795094c9daa7152aff2502` | [50721205982](https://github.com/danvilig/codex-remote-web/actions/runs/50721205982) |
| [wk-resize-sham](fixtures/wk-resize-sham/wk-resize-sham.yml) | `9fc798ea38c938b5623fd3d3cdc4cb39a412b3e2` | `bd70d8dd5272c49c6daad2ef4eb01b9565e33541fa22310ed1c67d3810c5292e` | [50717020550](https://github.com/danvilig/codex-remote-web/actions/runs/50717020550) |
| [wk-runtime-parity](fixtures/wk-runtime-parity/wk-runtime-parity.yml) | `c0634a9403bf0ba3a7907bb15cbbc9fc789a188c` | `24c53acc24a6f43524f7d5ea70fddc1ad54fd0cb822f44fc556f78936cef18e4` | [50720655938](https://github.com/danvilig/codex-remote-web/actions/runs/50720655938) |
| [wk-stock-exact](fixtures/wk-stock-exact/wk-stock-exact.yml) | `67c7133669e294327de4de0c15dec8ed5269a42c` | `7d5db238a30c828b98dc9d2acad77adb02be3acfde76207da5cd84f13b4f51ed` | [50716419193](https://github.com/danvilig/codex-remote-web/actions/runs/50716419193) |
