# zengin-pl-api

`zengin-pl-api` は、[`zengin-pl`](https://github.com/sironekotoro/zengin-pl) を利用して、全銀コード（金融機関コード・支店コード）データを **Web API** として提供するための Perl アプリケーションです。

銀行コード・支店コードによる参照だけでなく、銀行名・支店名による検索にも対応しています。
また、Slack Slash コマンドの入口もこのアプリケーションに同居させています。

## 目的

このリポジトリの主な目的は、`zengin-pl` を中核ライブラリとして利用しつつ、次のような入口を提供することです。

- Web API
- ターミナルからの `curl` 利用
- Slack Slash コマンド連携
- OpenAPI による機械可読な API 契約

`zengin-pl` 自体はデータ取得・検索ロジックを担い、`zengin-pl-api` はその上に載る **薄いアダプタ層** として設計します。

## 設計方針

責務は次のように分離します。

### `zengin-pl`
- 全銀データの取得
- 銀行・支店情報の検索
- 銀行コード・支店コードによる参照

### `zengin-pl-api`
- HTTP リクエスト受付
- 入力パラメータの解釈
- `zengin-pl` の呼び出し
- JSON レスポンスの返却
- 将来的な Slack 向け整形レスポンス

`zengin-pl-api` の既定 backend は、`zengin-pl` 側の正式公開名である `Zengin::Pl` を前提とします。
`Zengin::Client` は後方互換名として扱います。

## スコープ

まずは最小構成として、以下の API を提供することを目指します。

- `GET /api/meta`
- `GET /api/banks/:bank_code`
- `GET /api/banks?name=...`
- `GET /api/banks/:bank_code/branches/:branch_code`
- `GET /api/banks/:bank_code/branches?name=...`
- `POST /slack/zengin`

## 公開URL

一般のAPIクライアント、ブラウザ拡張機能、Slack Appには、次の固定URLを使用します。

```text
https://api.zengin.sironekotoro.com
```

- Web API: `https://api.zengin.sironekotoro.com/api/...`
- Slack Slash Command: `https://api.zengin.sironekotoro.com/slack/zengin`

Cloud Runが発行する `*.run.app` URLは既存利用者との互換性および運用確認のため維持しますが、新しいクライアントへ埋め込みません。`openapi.yaml` ではこの固定URLを既定serverとして定義しています。

## レスポンス方針

### Web API
- JSON を返す

### Slack
- Slack に見やすい整形済みテキストを返す

## OpenAPI

現在のHTTP API契約は、リポジトリ直下の [`openapi.yaml`](./openapi.yaml) にOpenAPI 3.1形式で定義しています。
既存の `/api` 配下のURLとレスポンスを正本として記述しており、OpenAPI対応のために実行時のURLは変更していません。

仕様書は次の用途に利用できます。

- APIリファレンスの生成
- `curl` や各種クライアントからの利用方法確認
- TypeScriptなどのクライアント型・コード生成
- API実装と仕様の契約テスト

OpenAPI文書の構文は専用リンターで検証します。さらにpull requestと本番deployのCIではDockerコンテナを起動し、Schemathesisで実際のHTTPステータス、Content-Type、JSONレスポンスを `openapi.yaml` と照合します。Slackの署名付き入口は契約テストから除外し、Perlテストで検証します。

```bash
prove -lr t
npx --yes @redocly/cli@2.50.0 lint openapi.yaml --extends=spec
```

契約テストにはSchemathesis 4.25.2を固定して使用します。明示的なexampleとschema coverageからリクエストを生成するため、APIまたはOpenAPIだけを変更して両者がずれた場合はCIが失敗します。

`openapi.yaml` の `info.version` はAPI契約文書の版です。Cloud Runへデプロイされたアプリケーションの版は、従来どおり `GET /api/meta` の `api.version` で確認します。

### ブラウザからの利用（CORS）

`/api` 配下は通常のWebページから直接呼び出せます。全ての応答（成功・JSONエラーを含む）に `Access-Control-Allow-Origin: *` を返し、`OPTIONS` の事前確認には `204 No Content` で応答します。

- 許可するmethod: `GET`, `OPTIONS`
- 許可する非単純request header: `Content-Type`
- credentials（CookieやHTTP認証情報）は許可しない
- preflight結果のキャッシュ時間: 24時間

`/slack/zengin` はSlack署名付きリクエスト専用のため、CORS対象外です。

### HTTPキャッシュ

`/api` 配下の公開GETエンドポイント（`/api/meta`、`/api/banks`、`/api/banks/{bankCode}`、
`/api/banks/{bankCode}/branches`、`/api/banks/{bankCode}/branches/{branchCode}`）は
`Cache-Control` と `ETag` を返し、条件付きリクエストに対応します。

- `Cache-Control: public, max-age=60`（`/api/meta` のみ。revision/updated_at確認用途のため短め）
- `Cache-Control: public, max-age=300`（その他のGETエンドポイント）
- `ETag`: レスポンスbody（canonical JSON）のSHA-256から生成した強いvalidator。同じルート・
  同じクエリで内容が変わらない限り安定し、検索クエリが違えばbodyも変わるためETagも変わる
- `If-None-Match` が現在の `ETag` と一致する場合は `304 Not Modified` を返す（body なし）。
  カンマ区切りの複数validator・`W/` 弱いvalidator・`*` も受け付ける
- 304レスポンスでも `ETag` / `Cache-Control` / CORS headerは200と同様に付与する
- エラー応答（400/404/405/500）にはこの公開cache policyを付けない

`/slack/zengin` はこのcache処理の対象外です。

## レスポンス例

### メタ情報確認

`GET /api/meta`

```json
{
  "api": {
    "name": "zengin-pl-api",
    "version": null,
    "git_sha": null,
    "build_time": null
  },
  "backend": {
    "class": "Zengin::Pl",
    "version": "0.01",
    "base_url": "https://raw.githubusercontent.com/sironekotoro/zengin-data-mirror/main/data"
  },
  "data": {
    "source": {
      "kind": "zengin-data-mirror",
      "revision": null,
      "updated_at": null
    }
  }
}
```

### 銀行コード検索

`GET /api/banks/0001`

```json
{
  "bank": {
    "code": "0001",
    "name": "みずほ",
    "hira": "みずほ",
    "kana": "ミズホ",
    "roma": "mizuho"
  }
}
```

### 銀行名検索

`GET /api/banks?name=みずほ`

```json
{
  "banks": [
    {
      "code": "0001",
      "name": "みずほ",
      "hira": "みずほ",
      "kana": "ミズホ",
      "roma": "mizuho"
    }
  ]
}
```

### 支店コード検索

`GET /api/banks/0001/branches/001`

```json
{
  "bank": {
    "code": "0001",
    "name": "みずほ"
  },
  "branch": {
    "code": "001",
    "name": "東京営業部",
    "hira": "とうきよう",
    "kana": "トウキヨウ",
    "roma": "toukiyou"
  }
}
```

### 支店名検索

`GET /api/banks/0001/branches?name=東京`

```json
{
  "bank": {
    "code": "0001",
    "name": "みずほ"
  },
  "branches": [
    {
      "code": "001",
      "name": "東京営業部"
    },
    {
      "code": "078",
      "name": "東京法人営業部"
    }
  ]
}
```

### `name` パラメータの部分一致仕様

`name` パラメータの部分一致比較は、Unicode正規化(NFKC)により半角/全角・
英字の大文字小文字・半角カナ/全角カナの違いを吸収した上で行われます。
例えば `ufj` / `ＵＦＪ` / `ｕｆｊ` はいずれもデータ上全角大文字で
格納されている「三菱ＵＦＪ」にヒットします(`GET /api/banks/0001/branches`
はこのAPI自身が、それ以外の銀行名検索はデフォルトbackendの
[Zengin::Pl](https://github.com/sironekotoro/zengin-pl) がこの正規化を行います)。

一方、銀行名の業態接尾辞(銀行/信用金庫/信用組合/労働金庫/農業協同組合/
漁業協同組合)の有無はデータ上一貫していません。都市銀行・地方銀行・
信託銀行・ネット銀行などの `name` は「銀行」を含まず(例: `0001` は
`みずほ`)、信用金庫・信用組合・労働金庫・農協・漁協は種別を含む名称
です(例: `京都信金`)。そのため「横浜銀行」で検索したい場合は `横浜`
のように接尾辞を外して検索してください。業態を跨いで同じ地名を使う
組織(例: `横浜` = 銀行/信金/農協)が複数存在するため、接尾辞の自動的な
除去・補完は行っていません。

## Slash コマンド仕様

Slack から次のような入力を受け付けます。

```text
/zengin help
/zengin みずほ
/zengin 0001
/zengin 0001 001
/zengin みずほ 001
/zengin 0001 東京
/zengin みずほ 東京
```

解釈ルールは以下を想定しています。

- 1引数かつ `help`: ヘルプとメタ情報表示
- 1引数: 銀行検索
- 2引数かつ第2引数が3桁数字: 支店コード検索
- 2引数かつ第2引数が文字列: 支店名検索

## 実装方針

このリポジトリでは、最初から複雑な仕組みは入れません。

### 最初は入れないもの
- DB
- 永続キャッシュ
- 管理画面
- 複雑な認証認可
- Web UI

### まず入れるもの
- 最小限の Web API
- テスト
- Docker 化
- Cloud Run などへのデプロイ前提の構成

## 想定ディレクトリ構成

```text
zengin-pl-api/
├── README.md
├── cpanfile
├── Dockerfile
├── .dockerignore
├── .gitignore
├── app.psgi
├── lib/
│   └── Zengin/
│       └── PL/
│           └── API.pm
├── t/
│   ├── 01_compile.t
│   ├── 02_api.t
│   └── 03_slack.t
├── config/
│   └── example.env
└── .github/
    └── workflows/
        └── test.yml
```

## 開発の進め方

### フェーズ1
- リポジトリ作成
- README 作成
- `cpanfile` 作成
- `app.psgi` 作成
- 銀行系 API 実装

## ローカル起動の最小手順

`zengin-pl` を別途利用可能な状態にしたうえで、最小構成の API を起動できます。

```bash
cpanm --installdeps .
cpanm ../zengin-pl
plackup -Ilib app.psgi
```

`zengin-pl` を隣接 checkout で参照する場合は、`config/example.env` を参考に `PERL5LIB` を設定してください。

アプリケーションは `PORT` 環境変数で待受ポートを受け取り、コンテナ内では `0.0.0.0` で listen する前提です。

### テストの実行

```bash
prove -lr t
```

日本語を含むtest名・diagnosticを扱うテスト([t/05_http_cache.t](t/05_http_cache.t)など)では、
環境によって `Wide character in print at .../Test2/Formatter/TAP.pm` という警告が出ることがあります。
これは`Test2::Formatter::TAP`がTest2初期化時にSTDOUT/STDERRを複製するため、テストファイル内の
`binmode(...)`がそれより後に実行され効かないことが原因です(テストの結果自体には影響しません)。
CIでは[`Test2::Plugin::UTF8`](https://metacpan.org/pod/Test2::Plugin::UTF8)(`Test::More`と同じ
`Test-Simple`配布物に同梱済みで追加依存不要)を`PERL5OPT`経由で注入して解消しています。
ローカルで同じく警告なしにしたい場合は、同じ環境変数を設定してください。

```bash
PERL5OPT="-MTest2::Plugin::UTF8=encoding_only" prove -lr t
```

Docker で確認する場合は、デフォルトでは `zengin-pl.ref` に記録されたcommitをGit URLから取得するため、sibling checkoutは不要です。同じcommitを通常のDocker buildとCloud Run deployで利用するので、API側の変更だけでbackendが意図せず更新されることはありません。

```bash
docker build -t zengin-pl-api:dev .
docker run --rm -p 8080:8080 -e PORT=8080 zengin-pl-api:dev
```

`Dockerfile` では以下の build arg を使えます。

```bash
docker build \
  --build-arg ZENGIN_PL_GIT_URL=https://github.com/sironekotoro/zengin-pl.git \
  --build-arg ZENGIN_PL_GIT_REF=master \
  -t zengin-pl-api:dev .
```

`ZENGIN_PL_GIT_REF` は開発時の一時的な上書き用です。省略した場合は `zengin-pl.ref` の40文字commit SHAを使います。正式にbackendを更新するときは、`zengin-pl.ref` を新しい検証済みSHAへ変更し、通常のpull requestとしてテストします。この更新PRの作成は下記の[zengin-pl pinの自動追随](#zengin-pl-pinの自動追随)で自動化されています。

Docker build 中の `zengin-pl` は、GitHub clone 後に `cpanm --installdeps` と `cpanm` で標準的に install しています。

ローカルでの開発中に sibling checkout を使いたい場合は、Docker build ではなく通常起動で `PERL5LIB=../zengin-pl/lib` を渡す運用を想定しています。

### Docker での疎通確認例

```bash
curl http://127.0.0.1:8080/api/meta
curl http://127.0.0.1:8080/api/banks/0001
curl "http://127.0.0.1:8080/api/banks?name=みずほ"
curl http://127.0.0.1:8080/api/banks/0001/branches/001
curl "http://127.0.0.1:8080/api/banks/0001/branches?name=東京"
```

### フェーズ2
- 支店系 API 実装
- エラーレスポンス整理
- API テスト追加

### Slack Slash Command のローカル確認

`SLACK_SIGNING_SECRET` を設定すると、`POST /slack/zengin` が有効になります。
複数の Slack App から同じ endpoint を共用する場合は、`SLACK_SIGNING_SECRETS` を使います。

```bash
export SLACK_SIGNING_SECRET='your-slack-signing-secret'
export SLACK_SIGNING_SECRETS='personal-secret,work-secret'
```

`SLACK_SIGNING_SECRETS` が設定されている場合はそちらを優先し、カンマ区切りのいずれか 1 つで署名検証に成功すれば受理します。
`SLACK_SIGNING_SECRETS` が無い場合は、後方互換のため `SLACK_SIGNING_SECRET` を使います。

Slack の署名付き request は手で作りにくいため、まずは Slack App から実際に呼び出して確認するのが簡単です。

## zengin-pl pinの自動追随

[`zengin-pl`](https://github.com/sironekotoro/zengin-pl) の master が新しい検証済みcommitへ進んだら、
[`.github/workflows/sync-zengin-pl.yml`](.github/workflows/sync-zengin-pl.yml) が `zengin-pl.ref` を
追随させる更新PRを自動作成します。

### 手動承認を残す運用

1. 毎日 09:17 JST (00:17 UTC) に upstream の master を確認します。master先端に `.github/state/last_synced_updated_at` だけを変更した単一親commitが連続している場合は、親をたどって直前のcommitを候補にします。Google Sheetsの同期処理が `GITHUB_TOKEN` でpushした記録commitにはPerl CIが起動しません。候補が現在のpinと同じなら更新はありません。GitHub の schedule は遅延する場合があります。
2. upstream の `actions.yml` の最新 run が、その SHA・master に対して成功し、`Perl 5.36` / `5.38` / `5.40` / `5.42` の4 jobがすべて成功した場合だけ更新PRを作ります。
3. PRの最新headで `test` と `docker` が成功するまで待ちます。CIはGitHubの起動条件によって自動開始または承認待ちになります。承認待ちなら確認して開始してください。runが無い場合は `test` を対象branchで手動実行できます。**CIの開始・成功はmerge承認ではありません。**
4. owner `sironekotoro` がPR内容と最新head SHAを確認し、Actions → **Auto-merge zengin-pl pin** → **Run workflow** でbranch **main** を選び、`pr_number` と40桁の `head_sha` を入力します。この操作が、そのPR・SHAのmergeと、その後の検証付きdeployの明示的な承認です。PR番号はGitHubのPR画面、head SHAはPRの最新commitから確認します。upstreamの `zengin-pl.ref` の値とは別です。
5. workflowは実行者と再実行者が両方ownerであること、mainからの手動実行であること、入力PR番号・SHAが現在の対象PRと一致することを確認し、全安全条件を再検査します。merge APIが成功とmerge SHAを返した場合だけ再利用可能な `deploy.yml` を呼び出します。

`workflow_run` とscheduleからのmerge起動はありません。CI成功だけ、ラベルやコメントだけ、PRレビューだけではmergeしません。所有者自身のPRを自分でApproveできないGitHubの制約に依存せず、ownerによるActionsの明示操作を使います。新しいPAT、GitHub App、secret、environment保護設定は追加しません。owner以外の手動実行・再実行は拒否します。GitHubが提供するのは認証済み実行者の情報で、画面を操作した物理的な人間の証明ではありません。ownerの認証情報でAPIからdispatchする自動処理を別途作れば同じ実行者として扱われるため、そのような無人dispatchはこの運用に追加しないでください。

CI途中や失敗、PR head/base更新などで止まった場合は、問題を解消してCI成功を確認した後、最新PR番号・SHAで改めて実行してください。承認を将来の別SHAへ持ち越しません。ownerによる同じdispatchの再実行は同じPR/SHAへの再試行となり、その時点の安全条件を再確認します。一般のPRや人間作成PRは対象外です。

この方式は既存のrepository ownerとActionsの手動実行機能を利用します。実際に承認を送ってmerge/deployまで動かす検証は、別途承認された本番試行で行います。Run workflowが利用できない場合は権限・Actionsの状態を確認して止め、別方式へ勝手に切り替えません。

### 安全条件

- `app/github-actions` 作成の `chore/update-zengin-pl` → `main` の非draft PRだけを対象とします。
- 変更は `zengin-pl.ref` 1ファイルの40桁小文字SHAの1行置換だけに限定します。diffの全行を検査し、固定base/head commitから取得したファイルの実バイトが「40桁小文字SHA + LF」の41バイトであることも検査します。空行、CRLF、改行欠落、mode変更などは拒否します。
- upstream SHAの実在とmaster祖先関係、および上記4種類のPerl jobをmerge直前にも再確認します。
- CIはworkflowファイル名、branch、head SHAで絞り込み、最新runの最新attemptのjobを全ページ取得して検証します。過去の成功runや他workflowの成功では代用しません。
- 変更要求review、未解決thread、merge conflictがある場合は止まります。review threadは全ページ取得し、取得エラーや欠落時も止まります。
- PR headが検証開始時のmain先端を含むことを確認します。PR headとmain先端をmerge直前に再取得し、merge APIにも検証済みhead SHAを渡します。mainが進んだ場合は止め、branch更新・新しいCI成功・最新SHAへの明示的なmerge承認が必要です。GitHubのmerge APIにはbase SHAの条件指定がないため、最終確認直後のmain更新までatomicに防げるわけではありません。branch protectionやmerge queueの設定は今回変更していません。
- 自動mergeの判定コードはmainから取得し、PRのコードは実行しません。
- deployはmainからのみ実行し、確認されたmerge SHAをcheckoutします。開始時と公開直前、Cloud Run更新直前にmainの先端と一致することを検証し、古いcommitのdeployを抑制します。ただしGitHubとCloud Runをまたぐ判定はatomicではなく、確認直後のmain更新を完全には防げません。deploy全体は共通concurrency groupで同時実行を避けます。ただしGitHub ActionsのconcurrencyはFIFOキューではなく、新しいrunが既存のpending runを置き換える場合があります。すべての中間commitのdeployは保証せず、最新mainのdeploy結果を確認します。

### 手動復旧と確認

- 同期を急ぐ場合: `Sync zengin-pl pin` をmainで手動実行します。SHAを省略すると定期実行と同じ候補を使います。SHAを明示した場合はそのcommitに対して検証します。
- PRのCI待ち: 最新headのrunを確認します。承認待ちなら開始を承認し、runが無ければ原因を確認して `test` を対象branchで手動実行します。これはmergeの承認ではありません。
- CI成功後の承認・再判定: ownerが `Auto-merge zengin-pl pin` をmainで、対象PR番号と最新head SHAを指定して手動実行します。
- merge成功後にdeployが失敗・未起動の場合: GitHubのPR状態とmain先端、Actionsのdeploy結果を先に確認し、必要なら `deploy` をmainで手動実行します。既にmerge済みのPRは再mergeしません。auto-merge jobの再実行では、open PRが無いためmerge SHA出力が復元されずdeployも起動しません。「Re-run failed jobs」で元の出力を利用できる場合と、workflow全体の再実行は区別してください。通信切断などでmerge結果が不明な場合も、先にGitHubで実際の結果を確認します。
- deploy後は `/api/meta` の **`api.git_sha`** が期待するmerge SHAに一致するかを自動検証します。`APP_GIT_SHA` は環境変数名で、JSONのfield名ではありません。
- rolloutやキャッシュを考慮し、毎回異なるqueryとno-cache/no-store headerで問い合わせ、2回連続の一致を要求します。最大12回、各request最大15秒、間隔5秒で、既定の待ち時間は最大約235秒（処理時間を除く）です。一時的なHTTP失敗・古いSHA・欠落/不正JSONも上限内で再試行します。
- 上限まで一致しなければdeploy jobを失敗にします。Cloud Runの変更自体は既に行われている可能性があるため、自動rollbackはせず、traffic・revision・実際の応答を確認します。2回の一致は全クライアントや全trafficの一致を保証するものではありません。merge成功だけではdeploy完了とはみなしません。
- pin異常時は「40桁小文字hex + LFの41バイト」という要件と受信バイト数を診断に出します。自動補正せず、空行・CRLF・欠落改行などを確認して修正し、CIをやり直してください。

`merge_method=merge` を使用します。GitHub Native Auto-mergeやbranch protectionの設定は変更しません。必要なjob名を変更する場合は `bin/lib/zengin-pl-verify.sh` と `bin/auto-merge-zengin-pl-pr.sh` の期待値も同時にレビューして変更してください。

## デプロイ方針

Perl をそのまま活かすため、Docker 化したうえで Cloud Run などのコンテナ実行環境に載せることを想定しています。

## Cloud Run デプロイ手順

初めて Cloud Run を使う場合は、まずローカル Docker で起動確認してから deploy するのが分かりやすいです。

### 事前に必要なもの

- Google アカウント
- Google Cloud プロジェクト
- Billing の有効化
- `gcloud` CLI

あわせて、次の API を有効化しておきます。

- Cloud Run API
- Artifact Registry API
- Cloud Build API

GitHub Actions から自動 deploy する場合は、これに加えて GitHub と Google Cloud の認証設定が必要です。

例:

```bash
gcloud auth login
gcloud config set project your-gcp-project
gcloud services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com
```

### 1. まずはローカル Docker で確認する

```bash
docker build -t zengin-pl-api:dev .
docker run --rm -p 8080:8080 -e PORT=8080 zengin-pl-api:dev
```

疎通確認:

```bash
curl http://localhost:8080/api/meta
curl http://localhost:8080/api/banks/0001
curl "http://localhost:8080/api/banks?name=みずほ"
curl http://localhost:8080/api/banks/0001/branches/001
curl "http://localhost:8080/api/banks/0001/branches?name=東京"
```

### 2. Artifact Registry を用意する

`gcloud` の初期設定後、次のように image の保存先を作成します。

```bash
export PROJECT_ID='your-gcp-project'
export REGION='asia-northeast1'
export REPOSITORY='zengin-pl-api'
export IMAGE="asia-northeast1-docker.pkg.dev/${PROJECT_ID}/${REPOSITORY}/zengin-pl-api:latest"
export SERVICE='zengin-pl-api'
export MAX_INSTANCES='3'

gcloud config set project "${PROJECT_ID}"

gcloud artifacts repositories create "${REPOSITORY}" \
  --repository-format=docker \
  --location="${REGION}"
```

すでに repository を作成済みなら、この手順は不要です。

### 3. Cloud Build で image を build する

```bash
gcloud builds submit --tag "${IMAGE}"
```

### 4. Cloud Run に deploy する

```bash
gcloud run deploy "${SERVICE}" \
  --image "${IMAGE}" \
  --region "${REGION}" \
  --platform managed \
  --max "${MAX_INSTANCES}" \
  --allow-unauthenticated
```

`--allow-unauthenticated` を付けるのは、この API をブラウザや `curl` からそのまま確認しやすくするためです。
将来的に公開範囲を制限したい場合は、この設定は見直してください。

`--max 3` はサービス全体の最大インスタンス数を3に制限し、公開後の急激なアクセスや意図しない大量リクエストによる費用増加を抑えるための安全上限です。上限到達時は応答遅延やリクエスト拒否が起こり得るため、実際の利用状況を確認してから段階的に引き上げます。急激なトラフィック変動などにより、一時的に上限を超える場合がある点にも注意してください。

Cloud Run では `PORT` 環境変数が自動で注入され、このコンテナはその値で `0.0.0.0` に bind する前提です。

## GitHub Actions による自動デプロイ

このリポジトリでは、`main` への push で [deploy workflow](/Users/sironekotoro/SynologyDrive/github/zengin-pl-api/.github/workflows/deploy.yml) が動き、先にテストを通したうえで Cloud Run へ自動 deploy する想定です。
一方で [test workflow](/Users/sironekotoro/SynologyDrive/github/zengin-pl-api/.github/workflows/test.yml) は pull request と手動実行用に残し、push to `main` での二重実行は避けています。

流れ:

1. `prove -lr t` を実行
2. `zengin-pl.ref` から固定済みbackend revisionを読み込む
3. Docker image を build
4. 起動したコンテナをOpenAPI契約と照合
5. Artifact Registry へ push
6. 最大インスタンス数3を指定して Cloud Run へ deploy

### GitHub 側で必要な設定

WIF を使う前提では、GitHub repository の `Variables` に次を設定します。

- `WORKLOAD_IDENTITY_PROVIDER`
- `GCP_SERVICE_ACCOUNT`

この workflow では次の固定値を使います。

- project id: `zengin-pl-api`
- region: `asia-northeast1`
- Artifact Registry repository: `zengin-pl-api`
- Cloud Run service: `zengin-pl-api`
- Cloud Run service-level max instances: `3`

認証は `google-github-actions/auth@v3` と `google-github-actions/deploy-cloudrun@v3` を使います。

### Google Cloud 側で必要な設定

- Workload Identity Federation の provider 作成
- GitHub Actions から利用する service account 作成
- その service account に Cloud Run / Artifact Registry への deploy 権限を付与

最低でも次の権限を持つ service account を用意してください。

- Cloud Run Admin
- Artifact Registry Writer
- Service Account User

WIF の値は Google Cloud 側で作成した provider と service account の値を、そのまま GitHub Variables へ設定します。

### 暫定で Service Account Key JSON を使う場合

まずは WIF を推奨しますが、暫定で試すだけなら Service Account Key JSON を GitHub Secrets に保存して `google-github-actions/auth` の `credentials_json` を使う運用も可能です。
ただし、長期運用では WIF に寄せる方が安全です。

### /api/meta に反映される build 情報

deploy workflow では Cloud Run に次の環境変数を渡します。

- `APP_NAME=zengin-pl-api`
- `APP_VERSION=${{ github.ref_name }}`
- `APP_GIT_SHA=${{ github.sha }}`
- `APP_BUILD_TIME=<workflow 実行時刻 UTC>`

そのため、`/api/meta` で deploy 済み revision の Git SHA や build 時刻を確認できます。

### 5. デプロイ後に URL で確認する

deploy 後に表示される URL を控え、`curl` で API を確認します。

```bash
export SERVICE_URL="$(gcloud run services describe "${SERVICE}" --region "${REGION}" --format='value(status.url)')"

curl https://<cloud-run-url>/api/meta
curl "${SERVICE_URL}/api/meta"
curl "https://<cloud-run-url>/api/banks/0001"
curl "${SERVICE_URL}/api/banks/0001"
curl "${SERVICE_URL}/api/banks/0001/branches/001"
curl --get --data-urlencode "name=みずほ" \
  "${SERVICE_URL}/api/banks"
curl --get --data-urlencode "name=東京" \
  "${SERVICE_URL}/api/banks/0001/branches"
```

日本語を含む query parameter は、公開 URL に対してそのまま埋め込むのではなく URL エンコードして渡すのが安全です。
銀行名検索や支店名検索では、`curl --get --data-urlencode` を使う方法を推奨します。

```bash
curl --get --data-urlencode "name=みずほ" \
  "https://<cloud-run-url>/api/banks"

curl --get --data-urlencode "name=東京" \
  "https://<cloud-run-url>/api/banks/0001/branches"
```

直接 URL を書く場合は、`%E3...` のような URL エンコード済み文字列を使います。

```bash
curl "https://<cloud-run-url>/api/banks?name=%E3%81%BF%E3%81%9A%E3%81%BB"
curl "https://<cloud-run-url>/api/banks/0001/branches?name=%E6%9D%B1%E4%BA%AC"
```

## Slack Slash Command の設定

Cloud Run 上の公開 URL を使って、Slack App に `/zengin` を設定できます。

### Slack App 側で必要な手順

1. Slack App を作成する
2. `Slash Commands` で `/zengin` を追加する
3. Request URL に `https://api.zengin.sironekotoro.com/slack/zengin` を設定する
4. `Basic Information` の `Signing Secret` を控える
5. App を workspace に install する

### Cloud Run 側で必要な環境変数

- `SLACK_SIGNING_SECRET`
- `SLACK_SIGNING_SECRETS`

優先順位は次のとおりです。

1. `SLACK_SIGNING_SECRETS`
2. `SLACK_SIGNING_SECRET`

verification token ではなく、`X-Slack-Signature` / `X-Slack-Request-Timestamp` と Signing Secret を使って検証します。
個人検証用 Slack App と会社用 Slack App のように複数 App を同じ `/slack/zengin` で共用できます。
まだ `team_id` / `user_id` による制御は入れていません。

### 利用例

```text
/zengin help
/zengin 0001
/zengin みずほ
/zengin 0001 001
/zengin みずほ 001
/zengin 0001 東京
/zengin みずほ 東京
```

`/zengin help` では使い方に加えて、`/api/meta` 相当のメタ情報の一部を Slack 向けに整形して返します。

この固定URLは、将来Slack endpointを追加したときのRequest URL候補にもなります。

`/api/meta` では、`api.*` は `zengin-pl-api` 自身の情報を返し、`backend.*` と `data.source` は backend の `meta()` を取り込んで返します。
`data.source` は、今後 `revision` や `updated_at` などを拡張しやすいようにオブジェクトで返しています。

### 課金を抑えるための最小メモ

- Cloud Run は未使用時にスケールゼロできる
- `min instances` は 0 のままにする
- service-level の `max instances` は workflow と手動 deploy の両方で 3 に固定する
- 上限到達による遅延や拒否が継続する場合だけ、利用状況と費用を確認して段階的に引き上げる
- Artifact Registry の image 保存にも課金が発生しうる
- 不要になった Cloud Run service と Artifact Registry の image は削除する
- 検証用の tag を増やしすぎない

## ライセンス

MIT License

## 作者

[@sironekotoro](https://github.com/sironekotoro)

