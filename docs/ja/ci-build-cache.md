# CI 開発用イメージキャッシュ（Issue #138）

app のツールチェーンを GHCR に永続化し、同一入力なら digest pull のみで再利用します。Anvil は独立した GHA cache を使います。現在の checkout に対する runTest.sh は常に実行し、ローカルの docker compose up --build は維持します。

## GitHub Free 初期設定

1. Settings → Actions → General の既定 Workflow permissions は read-only。fork に write token / secrets を送らない。
2. GHCR の nicp_cdk-app / nicp_cdk-app-pr の Settings → Manage Actions access で nicp_cdk に Write（Admin ではない）を付与し、実効権限・visibility を確認する。
3. 明示 miss なら初回 publish で作成可能。認可エラーで package が未作成の場合は、owner が App Toolchain Image を bootstrap_candidate=true で dispatch し、Actions access を再確認する。main package は main 上で bootstrap_main=true を指定する。両入力は同時指定しない。workflow が default branch に登録済みである必要がある。bootstrap tag はテストに使わない。

PAT、追加アカウント、独自 secret、保護 Environment、有料機能は必須ではない。GHCR image storage/bandwidth の無料方針と Actions の利用制限・将来の料金変更は別扱い。

**信頼モデル:** shared GITHUB_TOKEN は両 package を書き込める。package/branch scope、管理者判定は強制 ACL ではない。直接 write 権限を持つ全員を信頼し、外部協力者は fork PR を使う。main は通常経路で candidate を import しない。厳密な分離が必要なら、保護された別 publisher/credential と write 権限の見直しが必要。fork/bot/未確認 actor は read-only pull または local build に限定する。

## 運用

- key: docker/app のパス・mode・内容、schema、Dockerfile、build args、target、platform、refresh epoch。通常 source 変更では不変。branch scope は repository + head branch の hash。
- APP_PR_PUBLISH_ENABLED=false で candidate publish を無効化（ACL ではない）。APP_IMAGE_REFRESH_EPOCH を変更して main dispatch すると image と layer cache の namespace が更新される。単なる dispatch は同一 key の再確認。
- 明示 miss と認可・通信障害は区別する。read-only 認可失敗だけ registry cache なしの local fallback を許容。publish/pull の障害は成功扱いしない。cache export は best-effort。
- disk cleanup は必要時のみ。40GB 目標、cold build 30GB 下限は実測前の暫定値。既存 Dockerfile の nimlangserver arm64 と amd64 の不整合は既知の要確認事項。
- bash scripts/ci/selftest.sh、actionlint、docker compose -f compose.ci.yaml config で確認する。GHCR 障害で切り戻す場合は従来 bake + 独立 GHA scope を使用する。
- 実 package ACL、初回公開、cold/warm、source-only、Dockerfile変更、refresh、fork、並行実行、失敗後再利用、main merge、全 CI は実 runner で確認し、run URL・時間を記録する。未計測を PASS としない。stage 分離、追加成果物 cache、保持/削除は計測後に評価する。

詳細は [英語版](../en/ci-build-cache.md)、[Issue #138](https://github.com/dumblepy/nicp_cdk/issues/138) を参照。
