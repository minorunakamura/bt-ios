# BT

英語のページを、端末の中で動く翻訳モデルで日本語に訳す iOS 用のブラウザです。開発中です。今できるのは、ページを開くことと、ページ全体を日本語に置き換えることです。翻訳モデルが無い状態で開くと、初回だけの紹介（3 枚）に続けて、ライセンスに同意してモデルを取得する画面が出ます。取得は途中で中止でき、アプリを起動し直しても続きから再開できます。アプリを離れても、OS が取得を続けます（アプリスイッチャーで終了すると止まり、続きから再開できます）。空き容量が足りないときは取得を始めずに知らせ、通信量のかかる接続（モバイル通信やテザリングなど）では始める前に 1 回確認します。Wi-Fi で始めた取得は、通信量のかかる接続の間は待ちます。取得に失敗すると、原因（通信、配信元のエラー、空き容量の不足、ファイルの破損）と「再試行」を表示します。モデルがあるときは、最初からブラウザが出ます。見えている段落から先に訳し、訳している間は途中の文字を薄い色と末尾の「…」で段落に表示します。翻訳中や翻訳後にページが足したり書き換えたりした段落も訳します。ただし、訳に反応してページが書き換え続ける段落は、3 回で訳し直しをやめます。エンジンが計算に失敗した段落は、エンジンを読み込み直して 1 回だけ訳し直します。それでも訳せなかった段落は、原文のまま残して「翻訳できませんでした」の印を付けます。端末が熱い間と省電力モードの間は、見えている段落と先の 2 画面分だけを訳し、ボタンの表示が変わります。さらに熱くなると翻訳を止め、ページの上に理由を表示します。アプリが背面にある間も訳しません。どれも、元に戻ると続きから訳します。

## 必要なもの

- macOS 26 以降の Mac
- Xcode 26 以降（iOS 27 の Simulator で動かすには Xcode 27。確認は 27.3 で行った）
- CMake（`brew install cmake`）
- XcodeGen（`brew install xcodegen`）

## ビルドとテスト

この README のコマンドは、どれもリポジトリのルートで実行します。

最初に [llama.cpp](https://github.com/ggml-org/llama.cpp) の XCFramework を作ります。

```sh
scripts/build-llama.sh
```

llama.cpp のソース（タグ `b13729`）を `.llama.cpp/` に取得し、公式のスクリプトでビルドして `Engine/llama.xcframework` に置きます。3〜4 分かかります。どちらも Git の管理外です。

Xcode のプロジェクトを生成します。`BT.xcodeproj` は Git の管理外なので、`project.yml` を変えたら生成し直します。

```sh
xcodegen generate
open BT.xcodeproj
```

Xcode で `BT` のスキームと Simulator を選んで実行すると、アプリが Simulator に入って起動します。

エンジンのテストは Mac で動きます。モデルは要りません。

```sh
(cd Engine && swift test)
```

UI テストは Simulator で動きます。偽のエンジンを使うので、これもモデルは要りません。対応している iOS 26 と 27 の両方で、`OS=` に版を指定して実行します。

```sh
xcodebuild test -project BT.xcodeproj -scheme BT -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5'
xcodebuild test -project BT.xcodeproj -scheme BT -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.3'
```

`name=` と `OS=` は、`xcrun simctl list devices available` に出る端末の名前と版（`26.5` のように小数点の後ろまで）に合わせます。`OS=` を付けないと、入っている中で最も新しい版だけで動きます。iOS 26 か 27 の Simulator が無いときは、Xcode の設定の Components で追加します。

## 開発用の起動引数

開発用（Debug）のビルドだけで使えます。Xcode ではスキームの Arguments に、コマンドでは、アプリを Simulator に入れてから、起動するときに付けます。起動中のアプリには効かないので、下のように終了させて起動し直します。

| 引数 | 意味 |
| --- | --- |
| `-checkArticle YES` | 確認用の記事（[出典とライセンス](App/Debug/check-article.md)）を開く |
| `-engine fake` | 偽のエンジンを使う（`-engine` を付けないと、置いてある本物のモデルを使う）。確認用の記事には録っておいた訳を、それ以外の文には先頭に「［訳］」を付けた原文を返す。モデルが無くても、最初からブラウザを出す（`-fakeDownload` を付けたときを除く） |
| `-fakeDelay <ミリ秒>` | 偽のエンジンが 1 文字ごとに待つ時間。付けないと待たない |
| `-fakeFail <文字>` | 偽のエンジンが、送った文にこの文字を含む段落で計算の失敗を起こす |
| `-fakeFailTimes <回数>` | `-fakeFail` の失敗を起こす回数（該当する段落を合わせて数える）。付けないと毎回失敗する |
| `-fakeMismatch <文字>` | 偽のエンジンが、送った文にこの文字を含む段落の訳からタグを落とす（リンクなどのある段落だけ。文字だけの訳になる） |
| `-thermal <状態>` | 端末の熱状態を `nominal`（平常）、`fair`（やや高い）、`serious`（高い）、`critical`（非常に高い）のどれかにする。付けないと本物の値 |
| `-lowPower YES` | 省電力モードをオンにする（`NO` はオフ）。付けないと本物の値 |
| `-fakeDownload <結果>` | 偽の取得を使う（付けないと Hugging Face から本物を取得する）。通信をせずに、下の結果になる（中止すると、続きから再開できる）。成功すると、本物のモデルと同じ大きさで中身が 0 だけの偽のファイル（ディスクはほとんど使わない）を、本物のモデルとは別の `Library/Application Support/FakeModels/` に置く。モデルの有無もそこで決める。訳せるモデルではないので、`-engine fake` と一緒に使う。結果は `success`（成功）、`connection`（半分で通信が切れる）、`server`（始めてすぐ配信元がエラーを返す）、`storage`（半分で空き容量が足りなくなる）、`corrupt`（終わりまで取れるが、ファイルが壊れている）のどれか。ほかの値では、取得の画面を出す前にアプリが終了する |
| `-fakeDownloadFailTimes <回数>` | `-fakeDownload` の失敗を起こす回数。そのあとは成功する。付けないと毎回失敗する。起動し直すと数え直す |
| `-fakeDownloadTime <ミリ秒>` | 偽の取得にかける時間。付けないとすぐ終わる |
| `-fakeFreeSpace <MB>` | 端末の空き容量（1MB は 1,000,000 バイト）。付けないと本物の値 |
| `-fakeExpensive <値>` | 通信量のかかる接続かどうか。`YES`、`NO`、`halfway`（偽の取得が半分まで進むと通信量のかかる接続になり、ホーム画面へ出て戻ると Wi-Fi に戻る）のどれか。付けないと本物の値。本物の取得では、確認と「Wi-Fi につながるのを待っています。」の表示だけが変わる |
| `-resetModels YES` | 起動時に、モデル、動いている取得、止まっている取得、「紹介を見た」の記録を消し、初回の状態にする。消すのは、その起動で使う置き場所と取得のもの。`-fakeDownload` を付けないと、**置いてある本物のモデルと、本物の取得を消す**。付けると、本物には触らない |
| `-engine record` | 本物のエンジンを使い、送った文と返ってきた訳を書き出す（下の「訳を録る」） |

```sh
xcrun simctl launch --terminate-running-process booted io.github.minorunakamura.bt -checkArticle YES -engine fake -fakeDelay 20
```

初回の紹介から、偽の取得を経て、確認用の記事を訳すまでを試すとき:

```sh
xcrun simctl launch --terminate-running-process booted io.github.minorunakamura.bt -checkArticle YES -engine fake -fakeDownload success -fakeDownloadTime 5000 -resetModels YES
```

取得の失敗と再試行を試すとき:

```sh
xcrun simctl launch --terminate-running-process booted io.github.minorunakamura.bt -checkArticle YES -engine fake -fakeDownload connection -fakeDownloadFailTimes 1 -fakeDownloadTime 5000 -resetModels YES
```

偽のエンジンは、生成の開始（`start`）、終了（`finish`）、中断（`cancel`）、計算の失敗（`fail`。`start` は出ない）と、エンジンの読み込み（`load`。最初に訳すときに 1 回、失敗やメモリ警告のあとの読み込み直しごとに 1 回）をログに出します。

```sh
xcrun simctl spawn booted log stream --predicate 'subsystem == "io.github.minorunakamura.bt" AND category == "FakeEngine"'
```

## 本物のモデルを使う

引数を付けずに起動し、取得の画面で「ライセンスに同意して取得」を押すと、Hugging Face から取得します（0.8B は 0.57GB、2B は 1.8GB）。サイズと SHA-256 を確かめてから、アプリのデータ領域の `Library/Application Support/Models/` に置きます。この場所は端末のバックアップから除いています。

開発では、取得せずに、手元のファイルを使うこともできます。

[pfnet/plamo-3-translate-0.8b-GGUF](https://huggingface.co/pfnet/plamo-3-translate-0.8b-GGUF) の `plamo-3-translate-0.8b-Q4_K_M.gguf` を取得して、Mac で訳せることを確かめます。

```sh
(cd Engine && swift run bt-smoke <model.gguf の絶対パス>)
```

アプリは、`Library/Application Support/Models/` にある `.gguf` を使います。Simulator には、アプリを入れてから次のように置きます。

```sh
data="$(xcrun simctl get_app_container booted io.github.minorunakamura.bt data)"
mkdir -p "$data/Library/Application Support/Models"
cp <model.gguf> "$data/Library/Application Support/Models/"
```

モデルの有無は起動したときに調べるので、置いたあとはアプリを起動し直します（紹介と取得の画面は出ず、最初からブラウザが出ます）。モデルは最初に訳すときに読み込みます。メモリ警告を受けると解放し、次に訳すときに読み込み直します。Simulator では CPU で計算するので、1 段落に数秒かかります。

## 訳を録る

確認用の記事の訳（`App/Debug/check-article.jsonl`）は、本物のモデルで録ったものです。エンジンに送る文の形を変えたら録り直します。

1. アプリを Simulator に入れ、モデルをアプリのデータ領域に置きます（上の「本物のモデルを使う」）。

2. `-checkArticle YES -engine record` で起動し、翻訳ボタンを押して完了まで待ちます（CPU で計算するので 15〜20 分かかります）。

   ```sh
   xcrun simctl launch --terminate-running-process booted io.github.minorunakamura.bt -checkArticle YES -engine record
   ```

3. アプリのデータ領域に書き出された `Library/Application Support/recorded.jsonl` で `App/Debug/check-article.jsonl` を置き換えます。
