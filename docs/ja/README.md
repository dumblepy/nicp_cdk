## nicp のビルドコマンド

| コマンド | Nim コンパイル | wasm-opt | shrink |
| --- | --- | --- | --- |
| `nicp dev` | 開発 | -O1 | 有効 |
| `nicp dev --opt` | 開発 | -Oz | 有効 |
| `nicp build` | -d:release | -O3 | 有効 |

通常のローカル開発は `nicp dev`。サイズ制限を超える場合は明示的に `nicp dev --opt` を選ぶ。両者の Nim コンパイル条件は同じで、release/LTO を暗黙に追加せず、Nim cache を再利用できる。プロジェクト固有の config.nims は維持する。自動 fallback は行わない。

全モードで Binaryen の wasm-opt と ic-wasm が必要。wasi2ic は `NICP_SKIP_WASI2IC=1` の場合のみ省略する。最適化・shrink 後に Candid metadata を付与する。中間ファイルは一時ディレクトリに隔離し、正常完了時のみ成果物を公開する。失敗は非0終了。相対 ICP_WASM_OUTPUT_PATH は呼び出し元ディレクトリ基準、未設定時は呼び出し元の main.wasm。工程別時間（ms）と出力サイズ（bytes）を表示する。

**移行:** 旧 `nicp developmentBuild` は `nicp dev`、旧 `nicp productionBuild` は `nicp build` に置換する。旧コマンドの互換 alias は提供しない。他の nicp コマンド・ndfx は変更しない。

[IC の制限](https://docs.internetcomputer.org/references/resource-limits/)は対象 replica で確認する。WASM 全体サイズや gzip サイズではなく code section も確認すること。比較測定では同一ソース、同一 toolchain、同一 archive で各モードの工程時間、wasm-objdump -h（任意の WABT）、実 install/upgrade、API 動作を記録する。大型 canister の比較実測は未実施で、サイズ制限を満たすことは保証しない。

Rust製ic0  
https://github.com/dfinity/cdk-rs/blob/main/ic0/src/ic0.rs

C言語のキャニスターを作るサンプル  
https://github.com/dfinity/examples/tree/master/c/reverse

C言語をキャニスターにコンパイルするスクリプト  
https://github.com/ICPorts-labs/chico/blob/main/examples/HelloWorld/build.sh

インターネットコンピュータにおけるC++データ構造の直交永続性：研究  
https://forum.dfinity.org/t/orthogonal-persistence-of-c-data-structures-on-the-internet-computer-a-study/21828

icpp-proのコンパイル設定  
https://github.com/icppWorld/icpp-pro/blob/main/src/icpp/config_default.py

icpp-proのデモソースコード  
https://github.com/icppWorld/icpp-demos

wasi2icのツール  
https://github.com/wasm-forge/wasi2ic

Candidのバイト列をデコードするツール  
https://fxa77-fiaaa-aaaae-aaana-cai.raw.icp0.io/explain

Candid型定義  
https://github.com/dfinity/candid/blob/master/spec/Candid.md#types

Candidテストデータ  
https://github.com/dfinity/candid/tree/master/test

---
## NimからICPにデプロイ可能なWASMを作る手順
### ic-wasi-polyfillのビルド

```sh
git submodule add -f https://github.com/wasm-forge/ic-wasi-polyfill wasm-tools/ic-wasi-polyfill

cd /application/wasm-tools/ic-wasi-polyfill
rustup target add wasm32-wasip1
cargo build --release --target wasm32-wasip1
```
`/application/wasm-tools/ic-wasi-polyfill/target/wasm32-wasip1/release` をNimのビルド時にLinkerに渡す

### NimをWASMにコンパイルする
```sh
cd /application/examples/arg_msg_reply
```

config.nims
```sh
--mm: "orc"
--threads: "off"
--cpu: "wasm32"
--os: "linux"
--nomain
--cc: "clang" # コンパイラ：clang を利用
--define: "useMalloc"
--nimcache: "./dist"

# WASI ターゲットだが、icpp-pro のように自己完結型にするために静的リンクを強制
switch("passC", "-target wasm32-wasip1")
switch("passL", "-target wasm32-wasip1")
switch("passL", "-static") # 必要なライブラリ群を静的にリンクする
switch("passL", "-nostartfiles") # 標準のスタートアップコードをリンクしない
switch("passL", "-Wl,--no-entry") # エントリーポイント処理を行わない
switch("passC", "-fno-exceptions")

# ic wasi polyfill のパス指定
switch("passL", "-L/application/wasm-tools/ic-wasi-polyfill/target/wasm32-wasip1/release")
switch("passL", "-lic_wasi_polyfill")

# ic0.h のパス指定
switch("passC", "-I" & "/application/src/nim_ic_cdk/c_headers")
switch("passL", "-L" & "/application/src/nim_ic_cdk/c_headers")

# WASI SDK の sysroot / include 指定
let wasiSysroot = "/root/wasi-sdk-25.0-x86_64-linux/share/wasi-sysroot"
switch("passC", "--sysroot=" & wasiSysroot)
switch("passL", "--sysroot=" & wasiSysroot)
switch("passC", "-I" & wasiSysroot & "/include")

# WASI でのエミュレーション設定
switch("passC", "-D_WASI_EMULATED_SIGNAL")
switch("passL", "-lwasi-emulated-signal")
```

build.sh
```sh
#!/bin/bash
rm -fr ./*.wasm
rm -fr ./*.wat

echo "nim c -d:release -o:wasi.wasm src/arg_msg_reply_backend/main.nim"
nim c -d:release -o:wasi.wasm src/arg_msg_reply_backend/main.nim

echo "wasi2ic wasi.wasm main.wasm"
wasi2ic wasi.wasm main.wasm
rm -f wasi.wasm
```

dfx.json
```json
{
  "canisters": {
    "arg_msg_reply_backend": {
      "candid": "arg_msg_reply.did",
      "package": "arg_msg_reply_backend",
      "build": "build.sh",
      "main": "src/arg_msg_reply_backend/main.nim",
      "wasm": "main.wasm",
      "type": "custom",
      "metadata": [
        {
          "name": "candid:service"
        }
      ]
    },
  },
  "defaults": {
    "build": {
      "args": "",
      "packtool": ""
    }
  },
  "output_env_file": ".env",
  "version": 1
}
```

- [dfx.json](./examples/arg_msg_reply/dfx.json) を作成 
  - 参考 https://internetcomputer.org/docs/building-apps/developer-tools/dfx-json#full-list-of-configuration-options
- dfxを起動 `dfx stop && dfx start --clean --host 0.0.0.0:4943 --background`
- canisterを作成 `dfx canister create arg_msg_reply_backend`
- `dfx deploy arg_msg_reply_backend`
- 実行 `dfx canister call --query arg_msg_reply_backend greet '("world")'`

### Candid encodeされたレスポンスの取得

キャニスターをcallする際に`--output raw`オプションを付けることで、レスポンスをCandid encodeされたバイト列として取得できます：

```bash
# 通常の実行（デコードされた結果）
dfx canister call http_outcall_args_motoko_backend httpRequestArgs

# Candid encodeされたバイト列で取得
dfx canister call http_outcall_args_motoko_backend httpRequestArgs --output raw
```

**出力例**:
```bash
# 通常の実行結果
(
  record {
    url = "https://api.exchange.coinbase.com/products/ICP-USD/candles?start=1682978460&end=1682978460&granularity=60";
    method = variant { get };
    max_response_bytes = null;
    body = null;
    transform = null;
    headers = vec { record { value = "price-feed"; name = "User-Agent" } };
    is_replicated = opt false;
  },
)

# --output raw での実行結果
4449444c0d6c07efd6e40271e1edeb4a07e8d6d8930106a2f5ed880401ecdaccac0408c6a4a198060390f8f6fc09056e026d7b6d046c02f1fee18d0371cbe4fdc704716e7e6e7d6b079681ba027fcfc5d5027fa0d2aca8047fe088f2d2047fab80e3d6067fc88ddcea0b7fdee6f8ff0d7f6e096c0298d6caa2010aefabdecb01026a010b010c01016c02efabdecb010281ddb2900a0c6c03b2ceef2f7da2f5ed880402c6a4a198060301006968747470733a2f2f6170692e65786368616e67652e636f696e626173652e636f6d2f70726f64756374732f4943502d5553442f63616e646c65733f73746172743d3136383239373834363026656e643d31363832393738343630266772616e756c61726974793d363000000000010a70726963652d666565640a557365722d4167656e740100
```

**用途**:
- **デバッグ**: Candid形式の正確性を検証
- **型変換テスト**: Nim実装でのCandidRecord変換の検証
- **IC Management Canister通信**: HTTP Outcall等での正確なメッセージ形式確認
- **開発支援**: 異なる言語間での型システム一貫性確認


---

## 検証のための手順

### Motokoで作ったWASMのWAT形式を確認する
WASMにビルド

```sh
cd /application/src/dfx_hello
dfx stop && dfx start --clean --host 0.0.0.0:4943 --background
dfx canister create dfx_hello_backend
dfx build
```

`/application/src/dfx_hello/.dfx/local/canisters/dfx_hello_backend/dfx_hello_backend.wasm` が出力される  

WASMをWATに変換する
```sh
cd /application/src/dfx_hello
wasm2wat .dfx/local/canisters/dfx_hello_backend/dfx_hello_backend.wasm -o dfx_hello_backend.wat
```

`/application/src/dfx_hello/dfx_hello_backend.wat` が出力される


### RustのICPインターフェースからアーカイブファイルを作る

```sh
cd /application/src/rust_ic0
rustup target add wasm32-wasip1
cargo build --release --target wasm32-wasip1
```

`/application/src/rust_ic0/target/wasm32-unknown-unknown/release/libic0.a` が作られる

### CI ビルドキャッシュ

[CI 開発用イメージキャッシュ](ci-build-cache.md) に GitHub Free の設定、信頼モデル、refresh・切り戻し手順を記載しています。
