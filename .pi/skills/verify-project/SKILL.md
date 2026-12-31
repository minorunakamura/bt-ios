---
name: verify-project
description: BT（iOS 用の翻訳ブラウザ）を実際に動かして確かめる。Simulator で偽のエンジンを使ったページ翻訳（置き換え、復元、中断、実際のページ、訳す順番、ページの変化への追従、訳している途中の文字の表示、計算の失敗とタグの不一致、熱と省電力の指定、背面と前面の往復）と、開発者が置いた本物のモデルでの翻訳（モデルなし、メモリ警告での解放）、Release のビルドの中身、Mac で本物のモデルを使う bt-smoke、クローン直後からの README の手順、公開するファイルの中身が対象。アプリ、ページのスクリプト、エンジン、プロジェクトの設定を変えたあとに使う。
---

# BT の実動作確認

[Feature Map](references/feature-map.md) から、今回の変更に関係する機能だけを選んで実行する。全体を確かめるときは、下の「通しで実行する」に従う。実行しなかった機能や、Map にない機能は「未確認」と報告する。直接の操作（1〜11）は、自動テスト（`swift test`、`xcodebuild test`。12 で実行する）、レビュー、最終の受け入れ判断の代わりにはしない。製品のコードは変更しない。期待結果に合わないときは、期待結果や手順を緩めず、不一致として報告する。

コマンドはすべてリポジトリのルートで実行する。ビルド、テスト、起動引数、ログの読み方の説明は `README.md` にある。

## 前提

- Xcode、`xcodegen`、`Engine/llama.xcframework`（無ければ README の手順で作る。あるなら作り直さない）。
- 使う OS の Simulator の端末。`xcrun simctl list devices available` で選ぶ。対応している OS（いまは iOS 26 と 27）の両方で確かめる。ランタイムや端末が無いときは、勝手に入れず不足を報告する。
- 実際のページの確認には、インターネット接続。
- `bt-smoke` と、Simulator の本物のエンジンには PLaMo 3 Translate 0.8B の GGUF（573MB。端末に写すので、同じだけの空きが要る）。元のファイルは動かさず、消さない。`~/.local/share/models/plamo/plamo-3-translate-0.8b-Q4_K_M.gguf` を探し、無ければ利用者に場所を聞く。
- メモリ警告には、Simulator の端末に `devicectl device process sendMemoryWarning` を送れる Xcode（27.3 で確認）。
- 画面の操作は `scripts/drive.sh`。起動済みのアプリを UI テストの仕組みで操作し、画面の文字を VoiceOver と同じ形で読む。使い方はファイルの先頭にある。1 回の呼び出しに 10 秒ほどかかるので、続けて行う操作は 1 回にまとめる。

## 準備

シェルを分けて実行するときは、変数と `set -o pipefail` を毎回設定し直す。`RUN` と `BUILD` は最初に決めた値を使い続ける。2 つの OS で確かめるときは、`UDID` と `OS` を変えて、端末ごとに準備から片付けまで行う（`$BUILD` を消すのは最後の 1 回だけ）。

```sh
RUN=.pi/verification-evidence/$(date +%Y%m%d-%H%M%S)   # 証拠。Git の管理外
BUILD=/tmp/bt-verify-$(basename "$RUN")                 # ビルドの出力。最後に消す
UDID=<端末の UDID> OS=<26 か 27>
APP=io.github.minorunakamura.bt
DRIVE=.pi/skills/verify-project/scripts/drive.sh
set -o pipefail                                         # tee を通しても drive.sh の失敗が終了コードに残る
mkdir -p "$RUN" "$BUILD"
git rev-parse HEAD > "$RUN/source.txt"; git status --short >> "$RUN/source.txt"
```

端末の状態を記録する。最初から起動していた端末は、最後に止めない。

```sh
xcrun simctl list devices | grep "$UDID"
xcrun simctl boot "$UDID"                               # Shutdown だったときだけ
xcrun simctl bootstatus "$UDID"
xcrun simctl listapps "$UDID" | grep "\"$APP\"" || echo 未インストール
```

入っているかは、起動中の端末でしか調べられない。調べるためだけに起動した端末は、使わないなら止める。

`$APP` が先に入っていたら、それは利用者のもの。入れるとアプリの本体が置き換わる（データは残る）ので、別の端末を選ぶか、利用者に確認する。確認を得て使う場合も、片付けでアンインストールしない。

ビルドして入れる。

```sh
xcodegen generate
xcodebuild build -quiet -project BT.xcodeproj -scheme BT -destination "id=$UDID" -derivedDataPath "$BUILD/app"
xcrun simctl install "$UDID" "$BUILD/app/Build/Products/Debug-iphonesimulator/BT.app"
```

起動できたかは、プロセスの有無ではなく、`$DRIVE "$UDID" "$BUILD/drive" state` が `DRIVE state オフ enabled` を返すこと（確認用の記事と偽のエンジンを指定した場合）と、スクリーンショットで判断する。思った結果にならないときは、`UDID` が正しいことと、この状態をもう一度確かめてから操作する。`drive.sh` は、終了コードが 0 なら成功。失敗したときの詳細は `$BUILD/drive/last.log` にある。

## 通しで実行する

1. 使う端末をすべて選び、「準備」のとおり、`$APP` が先に入っていないことを確かめる。
2. 端末によらない 12 と 13 を 1 回行う。12 の UI テストだけは、OS ごとに行う。12 は数 GB 使うので、終わったらその節の片付けをしてから先へ進む。
3. 端末ごとに、準備（ビルドして入れる）、1〜4、7〜11、片付け（`$BUILD` は残す）を番号の順に行う。端末によらない 5 と 6 は、最初の端末の 4 のあとに 1 回だけ行う。
4. 最後に `$BUILD` を消す。

5 は準備で作った Debug のビルドも調べるので準備のあと。同じ端末で 2 つの手順や UI テストを同時に動かさない。

全体として満たすべきことと、確かめる場所。番号は Feature Map の節。どれも、両方の OS で確かめてから「満たした」とする（端末によらないものは 1 回）。

| 確かめること | 場所 |
| --- | --- |
| クローン直後から README の手順だけでビルドとテストができ、生成物が `git status` に出ない | 12 |
| `swift test` と、iOS 26 と 27 の UI テストが通る | 12（README の自動テスト） |
| 確認用の記事の 79 段落が日本語になり、リンクと脚注が残る | 1、12（79 段落の一致は UI テスト） |
| 翻訳中は途中の文字が出て、下の文が大きく動かない | 8 |
| 見えている段落を先に訳し、ページの変化に追従する | 7 |
| アドレス欄から実際のページを開いて訳せる | 3 |
| 計算の失敗は 1 回だけ訳し直し、続けば、その段落だけが印付きの原文で残る。タグの不一致は文字だけの訳になる | 9 |
| 熱「高い」と省電力では近くだけを訳し、スクロールで先へ進む。「非常に高い」では止めて理由を出す。ボタンで見分けられる | 11 |
| 翻訳中にホーム画面へ出て戻ると、続きから訳して全段落が揃う | 11 |
| オフにすると原文に戻る。オフとページの移動で生成が止まる | 1、2 |
| モデルが無いときは「モデルなし」になり、押せない | 4 |
| 本物のモデルで、Mac の `bt-smoke` と Simulator の短いページが訳せる。メモリ警告で解放し、また訳せる | 6、10 |
| Release でビルドでき、偽のエンジンと開発用の指定が入っていない | 5 |
| 公開に向かない文書、チーム ID、端末の UDID がリポジトリに無い | 13 |

## 証拠と記録

- 証拠は `$RUN` に置く。必要な最小限にし、秘密の値や個人の情報が写るページは開かない。外に送らず、コミットしない。
- `$RUN/record.md` に、対象の機能、端末と OS、ソースの版（`source.txt`）、実行した操作、期待結果と観測結果、成否、未確認の範囲、証拠のファイル名を書く。変更前の成功を、変更後の成功として使わない。

## 片付け

成功しても失敗しても行う。消すのは自分が作ったものだけ。証拠、モデルの元のファイル、利用者の端末は消さない。端末に写したモデルは、アンインストールするとアプリのデータごと消える。アンインストールしないときは、自分が写したモデルのファイルだけを消す（10 の最後）。

```sh
xcrun simctl terminate "$UDID" "$APP"
xcrun simctl uninstall "$UDID" "$APP"                   # 先に入っていなかったときだけ
xcrun simctl uninstall "$UDID" "$APP.drive.xctrunner"
sleep 5                                                 # すぐ止めるとアンインストールが失われ、次の起動で一覧に戻る
xcrun simctl shutdown "$UDID"                           # 自分が起動したときだけ
rm -rf "$BUILD"
```

最後に、`$RUN/record.md` と、そこに書いた証拠がすべて読めることを確かめる。片付けられなかったものは報告する。

## 使い方

- Pi をこのリポジトリで起動し、プロジェクトを信頼する。この Skill を追加・更新したあとは、新しいセッションにするか `/reload` する。
- `/skill:verify-project <今回の対象>` で呼び出すか、この `SKILL.md` を直接読み込む。
- 機能を変えたら、関係する Map の節と手順だけを直し（「通しで実行する」の表に関係する行があれば、それも直す）、直した手順を実行し直す。
