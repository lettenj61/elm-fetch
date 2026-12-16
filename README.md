# elm-fetch（仮称）

Elm アプリケーションから、ブラウザの WHATWG Fetch API を型付きで使うための再利用可能な副作用コードである。通常の Elm パッケージではなく、アプリケーションのソースへ写し取って使うモジュール群と、小さい JavaScript ランタイムの組として配布する。

設計の要点は、継続を関数ではなくタグというデータで表し、Elm 側に保留中の要求の状態を持たせないことにある。要求には相関 ID と任意のタグを付け、JavaScript 側のランタイムがタグをそのまま応答へ写して返す。完了の振り分けは、タグを意図へ復号して通常の update の場合分けで行う。中断とタイムアウトは AbortController を介して扱う。

## 構成

- `DESIGN.md` は設計書である。前提の制約、通信規約、設計判断とその根拠、制限事項までを含む
- `ROADMAP.md` は機能ロードマップの草案である。候補を需要、成熟度、状態の薄さ、転送の現実性の4軸で評価し、版計画の叩き台を置く
- `elm/Ports.elm` は、アプリケーション側に置く port モジュールである
- `elm/Fetch.elm` は、型定義と封筒の符号化と復号を持つモジュールである
- `js/fetch-runtime.js` は、JavaScript 側のランタイムである
- `js/perf-test.mjs` は base64 変換の性能テストである。`node js/perf-test.mjs` で実行でき、正しさの照合と、チャンク化前との速度比較を出す
- Tests live in `tests/` (Elm unit tests, runtime tests, and contract fixtures) and `js/runtime.test.mjs`; see `tests/README.md` for how to run each layer
- `examples/simple/` は、単一の要求と中断の例である
- `examples/dashboard/` は、複数の要求の待ち合わせと依存の連鎖と再試行と一括中断の例である
- `examples/httpbin/` は、現行APIだけで httpbin を叩く対話デモである。対応できないシナリオとその理由も画面に並べてあり、次の設計ラウンドへの入力になる

## 状態

設計段階の版0.2である。Elm 側のコード例は elm 0.19.1 でコンパイル確認済みであり、JavaScript ランタイムは Node 上で実行確認済みである。

## 使い方の入口

各 example のディレクトリで `elm make src/Main.elm --output=elm.js` とし、`index.html` から読み込む。各 example は `elm.json` の source-directories でリポジトリ直下の `elm/` を直接参照しており、Fetch.elm と Ports.elm の正はそちらに一本化されている。静的サーバは example のディレクトリではなくリポジトリのルートで起動すること。各 `index.html` は共有ランタイムを `../../js/fetch-runtime.js` として読み込むため、サーバのルートが example 側だとその要求が 404 になり、ブラウザが MIME タイプ空のモジュール読み込みエラーで止まる。配線の詳細は `DESIGN.md` の9節を参照のこと。
