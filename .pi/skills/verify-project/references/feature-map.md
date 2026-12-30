# Feature Map

対象: 偽のエンジンでのページ翻訳（iOS 26 と 27 の Simulator）、Release のビルドの中身、Mac での `bt-smoke`。

対象外: 本物のエンジンでのページ翻訳、訳の質、速度、メモリ、熱、電池、実機での動き。

変数と準備、片付けは [SKILL.md](../SKILL.md) にある。1〜4 は端末ごとに行う。証拠のファイル名には OS を付ける。`drive.sh` の出力（ボタンの状態、アドレス）は `$RUN/drive-$OS.txt` にも残す。

## 1. 確認用の記事の翻訳と復元

確認用の記事を開き、翻訳ボタンで日本語に置き換え、もう一度押して原文に戻す。

```sh
xcrun simctl launch --terminate-running-process "$UDID" $APP -checkArticle YES -engine fake
$DRIVE "$UDID" "$BUILD/drive" "wait オフ 20" "page $PWD/$RUN/article-original-$OS.txt" \
    translate "wait 完了 60" "page $PWD/$RUN/article-translated-$OS.txt"
xcrun simctl io "$UDID" screenshot "$RUN/article-translated-$OS.png"
$DRIVE "$UDID" "$BUILD/drive" translate "wait オフ 10" "page $PWD/$RUN/article-restored-$OS.txt"
cmp "$RUN/article-original-$OS.txt" "$RUN/article-restored-$OS.txt" && echo 復元した
grep -c '［訳］' "$RUN/article-translated-$OS.txt"
grep -c '^link' "$RUN/article-original-$OS.txt" "$RUN/article-translated-$OS.txt"
diff <(grep '^link \[' "$RUN/article-original-$OS.txt" | sort) <(grep '^link \[' "$RUN/article-translated-$OS.txt" | sort)
```

期待:

- `article-translated` を読むと、見出しと段落がすべて日本語になっている。末尾の「Text from Wikipedia…」は段落ではないので、英語のまま。「Git」のような名前だけの見出しは同じ文字のままでよい。`［訳］` は 0 件（あれば、録った訳が無い段落がある）。79 段落すべてが録った訳と一致することは、UI テスト `testTranslatesTheArticleAndPutsTheOriginalBack` が確かめる。
- リンクと脚注が残る。例外は Windows への移植の段落 1 つで、録ったときにモデルが 2 回ともタグを落とし、文字だけの訳になった。このためリンクは 213 → 205、脚注は `[80]` と `[81]` だけが減る。この差が出るので、最後の `diff` の終了コードは 1 になる。ほかの差は不一致。
- スクリーンショットで、訳文、リンクの下線、完了のボタン（チェックの印）が見える。
- 復元した内容が最初と同じ。

## 2. 翻訳中にページを離れるか翻訳をオフにすると生成が止まる

止まったことは、ボタンではなく偽のエンジンのログで判断する。

ページを離れる:

```sh
START=$(date '+%Y-%m-%d %H:%M:%S')
xcrun simctl launch --terminate-running-process "$UDID" $APP -checkArticle YES -engine fake -fakeDelay 50
$DRIVE "$UDID" "$BUILD/drive" "wait オフ 20" translate "wait 翻訳中 5" "sleep 5" "open https://example.com/" "sleep 10" state address | tee -a "$RUN/drive-$OS.txt"
xcrun simctl spawn "$UDID" log show --start "$START" --style compact \
    --predicate 'subsystem == "io.github.minorunakamura.bt" AND category == "FakeEngine"' > "$RUN/leave-$OS.log"
tail -6 "$RUN/leave-$OS.log"
grep -c '\] start ' "$RUN/leave-$OS.log"
```

期待:

- `start` が 5 行以上、79 行未満（翻訳の途中だった）。
- ログの最後が、同じ時刻の `cancel` 4 行で、そのあとに `start` も `finish` もない（移ってから 10 秒待っている）。
- ボタンは `オフ enabled`、アドレスは `https://example.com/`。

翻訳をオフにする（1 の `article-original` と比べるので、1 のあとに行う）:

```sh
START=$(date '+%Y-%m-%d %H:%M:%S')
xcrun simctl launch --terminate-running-process "$UDID" $APP -checkArticle YES -engine fake -fakeDelay 50
$DRIVE "$UDID" "$BUILD/drive" "wait オフ 20" translate "wait 翻訳中 5" "sleep 5" \
    translate "wait オフ 10" "sleep 5" state "page $PWD/$RUN/article-off-$OS.txt" | tee -a "$RUN/drive-$OS.txt"
xcrun simctl spawn "$UDID" log show --start "$START" --style compact \
    --predicate 'subsystem == "io.github.minorunakamura.bt" AND category == "FakeEngine"' > "$RUN/off-$OS.log"
tail -6 "$RUN/off-$OS.log"
grep -c '\] start ' "$RUN/off-$OS.log"
cmp "$RUN/article-original-$OS.txt" "$RUN/article-off-$OS.txt" && echo 復元した
```

期待:

- `start` の数とログの最後は、ページを離れたときと同じ（最後が `cancel` 4 行で、そのあとに `start` も `finish` もない）。
- ボタンは `オフ enabled`。内容が `article-original` と同じ。

## 3. 実際のページ

アドレス欄に URL を入れて開き、翻訳する。録った訳が無いので、偽のエンジンは段落の先頭に「［訳］」を付ける。

```sh
START=$(date '+%Y-%m-%d %H:%M:%S')
xcrun simctl launch --terminate-running-process "$UDID" $APP -engine fake
$DRIVE "$UDID" "$BUILD/drive" state "open git-scm.com/book/en/v2/Git-Branching-Rebasing" "sleep 8" address \
    translate "wait 完了 120" "page $PWD/$RUN/site-translated-$OS.txt" | tee -a "$RUN/drive-$OS.txt"
xcrun simctl io "$UDID" screenshot "$RUN/site-translated-$OS.png"
xcrun simctl spawn "$UDID" log show --start "$START" --style compact \
    --predicate 'subsystem == "io.github.minorunakamura.bt" AND category == "FakeEngine"' > "$RUN/site-$OS.log"
grep -c '\] start ' "$RUN/site-$OS.log"; grep -c '\] finish ' "$RUN/site-$OS.log"
```

期待:

- 最初の `state` は `オフ disabled`（ページが無い）。`address` は `https://` で始まる、開いたページの URL。
- `site-translated` を、本文の最初の見出し（`3.6 Git Branching - Rebasing`）から読み、見出しと段落のどれも `［訳］` で始まる（箇条書きの項目は「• ［訳］…」になることがある）。1 つの段落は、リンクやコードの所で複数の行に分かれる（分かれ方は OS で違う）。段落でない `div` の文字（図の説明など）には付かない。本文より前のメニューや言語の一覧では、中に別の一覧を持つ項目と、英字のない項目には付かない。
- `start` と `finish` が同じ数。画面に出ていない目次なども数えるので、見えている段落より多い。

## 4. 引数なしの起動

```sh
xcrun simctl launch --terminate-running-process "$UDID" $APP
$DRIVE "$UDID" "$BUILD/drive" "open example.com" "sleep 5" address state | tee -a "$RUN/drive-$OS.txt"
```

期待: ページは開き、翻訳ボタンは `オフ disabled`。

## 5. Release のビルドの中身

端末は要らない。Debug のビルドを同じ方法で調べ、探し方が正しいことも確かめる。

```sh
xcodebuild build -quiet -project BT.xcodeproj -scheme BT -configuration Release \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$BUILD/app"
for configuration in Release Debug; do
    echo "== $configuration"
    (cd "$BUILD/app/Build/Products/$configuration-iphonesimulator/BT.app" && find . -name 'check-article*' &&
        LC_ALL=C grep -r -l -a -E 'FakeEngine|RecordingEngine|DebugLaunch|checkArticle|fakeDelay|［訳］' .)
done | tee "$RUN/release-contents.txt"
```

期待: `== Release` の下に何も出ない。`== Debug` の下には `check-article` の 3 つのファイルと `BT.debug.dylib` が出る。

## 6. bt-smoke（Mac、本物のモデル）

```sh
(cd Engine && swift run bt-smoke <0.8B の GGUF>) > "$RUN/bt-smoke.txt" 2> "$BUILD/bt-smoke.log"; echo "exit $?" >> "$RUN/bt-smoke.txt"
grep -E '^(ok|FAIL|exit)' "$RUN/bt-smoke.txt"
```

期待: `FAIL` が無く、`exit 0`。日本語の訳文が出る。失敗したときの詳細は `$BUILD/bt-smoke.log`。`Engine/.build` は通常の開発の出力なので、先にあったときは消さない。
