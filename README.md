# BT

英語のページを、端末の中で動く翻訳モデルで日本語に訳す iOS 用のブラウザです。開発中です。今できるのは、ページを開くことと、開発用のビルドで偽の翻訳エンジンを使ってページ全体を日本語に置き換えることだけです。見えている段落から先に訳し、訳している間は途中の文字を薄い色と末尾の「…」で段落に表示します。翻訳中や翻訳後にページが足したり書き換えたりした段落も訳します。ただし、訳に反応してページが書き換え続ける段落は、3 回で訳し直しをやめます。エンジンが計算に失敗した段落は、エンジンを読み込み直して 1 回だけ訳し直します。それでも訳せなかった段落は、原文のまま残して「翻訳できませんでした」の印を付けます。本物の翻訳エンジンはまだアプリから使えず、ふつうに起動すると翻訳ボタンは押せません。

## 必要なもの

- macOS 26 以降の Mac
- Xcode 26 以降
- CMake（`brew install cmake`）
- XcodeGen（`brew install xcodegen`）

## ビルドとテスト

最初に [llama.cpp](https://github.com/ggml-org/llama.cpp) の XCFramework を作ります。

```sh
scripts/build-llama.sh
```

llama.cpp のソース（タグ `b13729`）を `.llama.cpp/` に取得し、公式のスクリプトでビルドして `Engine/llama.xcframework` に置きます。約 3 分かかります。どちらも Git の管理外です。

Xcode のプロジェクトを生成します。`BT.xcodeproj` は Git の管理外なので、`project.yml` を変えたら生成し直します。

```sh
xcodegen generate
open BT.xcodeproj
```

エンジンのテストは Mac で動きます。モデルは要りません。

```sh
cd Engine && swift test
```

UI テストは Simulator で動きます。偽のエンジンを使うので、これもモデルは要りません。

```sh
xcodebuild test -project BT.xcodeproj -scheme BT -destination 'platform=iOS Simulator,name=iPhone 17'
```

## 開発用の起動引数

開発用（Debug）のビルドだけで使えます。Xcode ではスキームの Arguments に、コマンドでは起動するときに付けます。

| 引数 | 意味 |
| --- | --- |
| `-checkArticle YES` | 確認用の記事（[出典とライセンス](App/Debug/check-article.md)）を開く |
| `-engine fake` | 偽のエンジンを使う。確認用の記事には録っておいた訳を、それ以外の文には先頭に「［訳］」を付けた原文を返す |
| `-fakeDelay <ミリ秒>` | 偽のエンジンが 1 文字ごとに待つ時間。付けないと待たない |
| `-fakeFail <文字>` | 偽のエンジンが、送った文にこの文字を含む段落で計算の失敗を起こす |
| `-fakeFailTimes <回数>` | `-fakeFail` の失敗を起こす回数（該当する段落を合わせて数える）。付けないと毎回失敗する |
| `-fakeMismatch <文字>` | 偽のエンジンが、送った文にこの文字を含む段落の訳からタグを落とす（リンクなどのある段落だけ。文字だけの訳になる） |
| `-engine record` | 本物のエンジンを使い、送った文と返ってきた訳を書き出す（下の「訳を録る」） |

```sh
xcrun simctl launch booted io.github.minorunakamura.bt -checkArticle YES -engine fake -fakeDelay 20
```

偽のエンジンは、生成の開始（`start`）、終了（`finish`）、中断（`cancel`）、計算の失敗（`fail`。`start` は出ない）と、エンジンの読み込み（`load`。最初に訳すときに 1 回、失敗のあとの読み込み直しごとに 1 回）をログに出します。

```sh
xcrun simctl spawn booted log stream --predicate 'subsystem == "io.github.minorunakamura.bt" AND category == "FakeEngine"'
```

## 本物のモデルでの確認

[pfnet/plamo-3-translate-0.8b-GGUF](https://huggingface.co/pfnet/plamo-3-translate-0.8b-GGUF) の `plamo-3-translate-0.8b-Q4_K_M.gguf` を取得して、Mac で訳せることを確かめます。

```sh
cd Engine && swift run bt-smoke <model.gguf>
```

## 訳を録る

確認用の記事の訳（`App/Debug/check-article.jsonl`）は、本物のモデルで録ったものです。エンジンに送る文の形を変えたら録り直します。

1. アプリを Simulator に入れ、モデルをアプリのデータ領域に置きます。

   ```sh
   data="$(xcrun simctl get_app_container booted io.github.minorunakamura.bt data)"
   mkdir -p "$data/Library/Application Support/Models"
   cp <model.gguf> "$data/Library/Application Support/Models/"
   ```

2. `-checkArticle YES -engine record` で起動し、翻訳ボタンを押して完了まで待ちます（CPU で計算するので 15〜20 分かかります）。

   ```sh
   xcrun simctl launch booted io.github.minorunakamura.bt -checkArticle YES -engine record
   ```

3. 書き出された `$data/Library/Application Support/recorded.jsonl` で `App/Debug/check-article.jsonl` を置き換えます。
