# Feature Map

対象: Hugging Face からの本物の取得、初回の紹介とモデルの取得の画面（偽の取得。中止と再開、失敗と再試行、空き容量と通信の確認を含む）、偽のエンジンでのページ翻訳と、訳す順番、ページの変化への追従、訳している途中の文字の表示、計算の失敗とタグの不一致、熱と省電力の指定、背面と前面の往復（iOS 26 と 27 の Simulator）、本物のエンジンでの短いページの翻訳とメモリ警告での解放（同じ Simulator）、Release のビルドの中身、Mac での `bt-smoke`、クローン直後からの README の手順、公開するファイルの中身。

対象外: 2B の本物の取得、本物の通信の失敗と、本物の通信量のかかる接続、本物のエンジンでの長いページの翻訳と計算の失敗、訳の質、速度、メモリ、電池、本物の熱状態と省電力モードの変化、実機での動き。

変数と準備、片付けは [SKILL.md](../SKILL.md) にある。1〜4、7〜11、14 は端末ごとに行い、5、6、12、13 は端末によらず 1 回行う（12 の UI テストだけは OS ごと）。通しで実行するときの順番も SKILL.md にある。証拠のファイル名には OS を付ける。`drive.sh` の出力（ボタンの状態、アドレス）は `$RUN/drive-$OS.txt` にも残す。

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

## 4. 初回の紹介とモデルの取得

引数なし。モデルも「紹介を見た」の記録も無い状態で行う（10 より先）。自分が入れたアプリで先に 4、10、UI テストのどれかを行っていたら、`$APP` をアンインストールして入れ直すと、この状態に戻る。`-resetModels YES` は、`-fakeDownload` を付けないと、置いてある本物のモデルを消すので、ここでは使わない。

```sh
xcrun simctl launch --terminate-running-process "$UDID" $APP
$DRIVE "$UDID" "$BUILD/drive" "sleep 2" "screen $PWD/$RUN/intro-1-$OS.txt" "screenshot $PWD/$RUN/intro-1-$OS.png" \
    "press 次へ" "sleep 1" "screen $PWD/$RUN/intro-2-$OS.txt" "press 次へ" "sleep 1" "screen $PWD/$RUN/intro-3-$OS.txt" \
    "press 次へ" "sleep 1" "screen $PWD/$RUN/download-$OS.txt" "screenshot $PWD/$RUN/download-$OS.png"
xcrun simctl launch --terminate-running-process "$UDID" $APP
$DRIVE "$UDID" "$BUILD/drive" "sleep 2" "screen $PWD/$RUN/download-again-$OS.txt"
for page in 1 2 3; do echo "== $page"; cat "$RUN/intro-$page-$OS.txt"; echo; done
grep -E '^(button|link)' "$RUN/download-$OS.txt"
grep . App/License/plamo-community-license-ja.txt | sed 's/^/text /' | grep -vxFf "$RUN/download-$OS.txt" || echo 全文がある
cmp "$RUN/download-$OS.txt" "$RUN/download-again-$OS.txt" && echo 紹介は出ない
grep -l '翻訳 ' "$RUN"/intro-[123]-$OS.txt "$RUN"/download-$OS.txt || echo ブラウザは出ない
```

期待:

- 紹介は「英語のページを、日本語で読む」「翻訳は端末の中で」「原文も確かめられる」の順で、どれにも `次へ` と `スキップ` がある。3 枚目の次が取得の画面。
- 取得の画面の `button` は、`0.8B, 0.57GB, …` が `selected enabled`、`2B, 1.8GB, …` が `enabled`（`selected` が無い）、`ライセンスに同意して取得` も `enabled`（押すと本物の取得が始まるので、ここでは押さない。取得は 14）。`公式のページで読む` もある（iOS 26 では `button`、27 では `link` と出る）。
- `全文がある`、`紹介は出ない`（起動し直すと、すぐ取得の画面）、`ブラウザは出ない` が出る。
- スクリーンショットで、文字やボタンが重ならず、切れていない。

iPad の Simulator でも、入れて 1 回だけ起動し（`-fakeDownload success -resetModels YES`）、「スキップ」の前と後のスクリーンショットで、中身が画面の中央に収まることを見る（OS はどちらか 1 つでよい）。準備と片付けは同じ。

偽の取得。スキップして 0.8B を取得し、確認用の記事を訳し、起動し直す。そのあと消して、2B でも行う:

```sh
fake() { xcrun simctl launch --terminate-running-process "$UDID" $APP -checkArticle YES -engine fake -fakeDownload success -fakeDownloadTime 8000 "$@"; }
MODELS="$(xcrun simctl get_app_container "$UDID" $APP data)/Library/Application Support/FakeModels"
for model in 0.8B 2B; do
    fake -resetModels YES
    $DRIVE "$UDID" "$BUILD/drive" "press スキップ" "press $model" "sleep 1" "screen $PWD/$RUN/fake-chosen-$model-$OS.txt" \
        "press ライセンスに同意して取得" "sleep 1" "screen $PWD/$RUN/fake-progress-$model-$OS.txt" "screenshot $PWD/$RUN/fake-progress-$model-$OS.png" \
        "sleep 2" "screen $PWD/$RUN/fake-later-$model-$OS.txt" \
        "wait オフ 20" "sleep 3" state translate "wait 完了 60" "page $PWD/$RUN/fake-translated-$model-$OS.txt" "screenshot $PWD/$RUN/fake-translated-$model-$OS.png" | tee -a "$RUN/drive-$OS.txt"
    fake
    $DRIVE "$UDID" "$BUILD/drive" "sleep 3" state "screen $PWD/$RUN/fake-relaunched-$model-$OS.txt" | tee -a "$RUN/drive-$OS.txt"
    echo "== $model"; ls "$MODELS"
    grep '^button' "$RUN/fake-chosen-$model-$OS.txt"
    for at in progress later relaunched; do echo "-- $at"; cat "$RUN/fake-$at-$model-$OS.txt"; echo; done
    grep -c 'Gitの設計目標' "$RUN/fake-translated-$model-$OS.txt"
done
```

期待（2 回とも）:

- 選んだモデルだけが `selected` で、`ライセンスに同意して取得` は `enabled`。
- `progress` と `later`: 選んだモデルの名前、取得済みの量と全体（0.8B は `573MB`、2B は `1807MB`）、`アプリを離れても取得は続きます。` がある。`later` のほうが量と `%` が大きい。`翻訳` のボタンと `ライセンスに同意して取得` は無い。
- 終わるとブラウザに切り替わり、`state` は `オフ enabled`。訳したあとの `grep -c` は 1。
- `ls` は、選んだモデルの `.gguf` 1 つだけ（大きさは本物と同じだが、中身が 0 だけで、ディスクはほとんど使わない）。
- 起動し直したあとの `state` は `オフ enabled`。`relaunched` に紹介と取得の画面の文字が無い。

中止と再開。2B の取得を中止、再開、もう一度中止し、起動し直して再開し、最後まで取る。次に、0.8B の取得を中止して選び直し、2B を途中まで取って中止し、`-resetModels` で消す:

```sh
slow() { xcrun simctl launch --terminate-running-process "$UDID" $APP -checkArticle YES -engine fake -fakeDownload success -fakeDownloadTime 20000 "$@"; }
MODELS="$(xcrun simctl get_app_container "$UDID" $APP data)/Library/Application Support/FakeModels"
{
    slow -resetModels YES
    $DRIVE "$UDID" "$BUILD/drive" "press スキップ" "press 2B" "press ライセンスに同意して取得" "sleep 2" \
        "press 中止" "sleep 1" "screen $PWD/$RUN/stop-1-stopped-$OS.txt" "screenshot $PWD/$RUN/stop-1-stopped-$OS.png" \
        "sleep 3" "screen $PWD/$RUN/stop-2-still-$OS.txt" "press 再開" "sleep 3" "screen $PWD/$RUN/stop-3-resumed-$OS.txt" \
        "screenshot $PWD/$RUN/stop-3-resumed-$OS.png" "press 中止" "sleep 1" "screen $PWD/$RUN/stop-4-again-$OS.txt"
    echo "== 止まっている"; ls "$MODELS"
    slow
    $DRIVE "$UDID" "$BUILD/drive" "sleep 2" "screen $PWD/$RUN/stop-5-relaunched-$OS.txt" \
        "press 再開" "sleep 3" "screen $PWD/$RUN/stop-6-resumed-$OS.txt" "wait オフ 40" "sleep 3" state
    echo "== 終わった"; ls "$MODELS"
    slow -resetModels YES
    $DRIVE "$UDID" "$BUILD/drive" "press スキップ" "press ライセンスに同意して取得" "sleep 6" "press 中止" "sleep 1" \
        "screen $PWD/$RUN/stop-7-small-$OS.txt" "press 取得をやめて" "sleep 1" "screen $PWD/$RUN/stop-8-choice-$OS.txt"
    echo "== 選び直した"; ls "$MODELS"
    $DRIVE "$UDID" "$BUILD/drive" "press 2B" "press ライセンスに同意して取得" "screen $PWD/$RUN/stop-9-large-$OS.txt" "press 中止" "sleep 1"
    echo "== もう一度止めた"; ls "$MODELS"
    slow -resetModels YES
    $DRIVE "$UDID" "$BUILD/drive" "sleep 2" "screen $PWD/$RUN/stop-reset-$OS.txt"
    echo "== 消した"; ls "$MODELS"
} | tee "$RUN/stop-$OS.txt"
for file in "$RUN"/stop-[1-79]-*-"$OS".txt; do echo "== $(basename "$file")"; cat "$file"; echo; done
grep '^button' "$RUN/stop-8-choice-$OS.txt" "$RUN/stop-reset-$OS.txt"
```

期待:

- `1-stopped`: `2B の取得は止まっています。`、0 より大きい取得済みの量と全体（`1807MB`）、`再開` と `取得をやめてモデルを選び直す`。`2-still` も同じ内容（3 秒待っても進まない）。
- `3-resumed`: `2B を取得しています。` と `中止` があり、量は `2-still` より大きい。`4-again` の量は `3-resumed` 以上。
- `止まっている` の `ls` は `.gguf.partial`（再開データ）1 つだけ。
- `5-relaunched` は `4-again` と同じ内容で、`次へ`、`スキップ`、`翻訳` のボタンが無い。`6-resumed` の量は `5-relaunched` より大きい。そのあと `state` は `オフ enabled`、`終わった` の `ls` は `.gguf` 1 つだけ。
- `7-small` は 0.8B の途中（`573MB`）。`8-choice` は選択に戻り、`ライセンスに同意して取得` が `enabled` で、`再開` は無い。`選び直した` の `ls` は空。`9-large` は `2B を取得しています。` で、割合が `7-small` より小さい（最初から始まっている）。
- `もう一度止めた` の `ls` は `.gguf.partial` 1 つ。`stop-reset` は紹介の 1 枚目（`次へ` と `スキップ`）で、`消した` の `ls` は空。
- スクリーンショットで、文字やボタンが重ならず、切れていない。

失敗と再試行。失敗を 1 回だけ起こして再試行する。0.8B で 4 種類を行う:

```sh
try() { xcrun simctl launch --terminate-running-process "$UDID" $APP -checkArticle YES -engine fake -fakeDownloadTime 8000 "$@"; }
MODELS="$(xcrun simctl get_app_container "$UDID" $APP data)/Library/Application Support/FakeModels"
for failure in connection server storage corrupt; do
    try -fakeDownload $failure -fakeDownloadFailTimes 1 -resetModels YES
    $DRIVE "$UDID" "$BUILD/drive" "press スキップ" "press ライセンスに同意して取得" "sleep 12" \
        "screen $PWD/$RUN/fail-$failure-$OS.txt" "screenshot $PWD/$RUN/fail-$failure-$OS.png"
    echo "== $failure"; ls "$MODELS"
    $DRIVE "$UDID" "$BUILD/drive" "press 再試行" "screen $PWD/$RUN/retry-$failure-$OS.txt" "wait オフ 30" state
    echo "-- 再試行のあと"; ls "$MODELS"
done | tee "$RUN/fail-$OS.txt"
for failure in connection server storage corrupt; do
    for at in fail retry; do echo "== $at $failure"; cat "$RUN/$at-$failure-$OS.txt"; echo; done
done
```

期待:

- `fail` は、どれも `0.8B を取得できませんでした。`、原因、取得済みの量と全体、`再試行`、`取得をやめてモデルを選び直す`。`翻訳` のボタンは無い。原因と量:

  | 指定 | 原因 | 量 | `ls`（失敗したとき） |
  | --- | --- | --- | --- |
  | `connection` | 通信が切れました。 | 半分（`286MB`） | `.gguf.partial` 1 つ |
  | `server` | 配信元（Hugging Face）がエラーを返しました。… | `0MB` | 空（フォルダが無いこともある） |
  | `storage` | 空き容量が足りなくなりました。… | 半分（`286MB`） | `.gguf.partial` 1 つ |
  | `corrupt` | 取得したファイルが壊れていました。… | `0MB` | 空 |

- `retry` は `0.8B を取得しています。` で、`connection` と `storage` の量は `286MB` 以上、`server` と `corrupt` は `286MB` より小さい（最初から始まっている）。
- 再試行のあとの `state` はどれも `オフ enabled`、`ls` は `.gguf` 1 つだけ。
- スクリーンショットで、文字やボタンが重ならず、切れていない。

失敗が続くときと、失敗したまま起動し直したとき。2B で行う:

```sh
try -fakeDownload connection -resetModels YES
$DRIVE "$UDID" "$BUILD/drive" "press スキップ" "press 2B" "press ライセンスに同意して取得" "sleep 6" "screen $PWD/$RUN/failing-1-$OS.txt" \
    "press 再試行" "sleep 2" "screen $PWD/$RUN/failing-2-$OS.txt"
try -fakeDownload success
$DRIVE "$UDID" "$BUILD/drive" "sleep 2" "screen $PWD/$RUN/failing-3-relaunched-$OS.txt" "press 再開" "wait オフ 30" state
cmp "$RUN/failing-1-$OS.txt" "$RUN/failing-2-$OS.txt" && echo また失敗した
cat "$RUN/failing-1-$OS.txt"; echo; cat "$RUN/failing-3-relaunched-$OS.txt"
```

期待: `また失敗した` が出る（同じ原因、同じ量 `903MB / 1807MB`）。`failing-3-relaunched` は、失敗ではなく `2B の取得は止まっています。` と `再開` で、量は同じ。再開すると `state` は `オフ enabled`。

空き容量と通信の確認。空きが足りない指定、通信量のかかる接続の指定、Wi-Fi で始めて途中で通信量のかかる接続になる指定の順に行う:

```sh
NOW="$PWD/$RUN"
{
    try -fakeDownload success -fakeFreeSpace 573 -resetModels YES
    $DRIVE "$UDID" "$BUILD/drive" "press スキップ" "press ライセンスに同意して取得" "sleep 1" "screen $NOW/space-1-alert-$OS.txt" \
        "screenshot $NOW/space-1-alert-$OS.png" "press OK" "sleep 1" "screen $NOW/space-2-closed-$OS.txt"
    try -fakeDownload success -fakeExpensive YES -resetModels YES
    $DRIVE "$UDID" "$BUILD/drive" "press スキップ" "press 2B" "press ライセンスに同意して取得" "sleep 1" "screen $NOW/expensive-1-alert-$OS.txt" \
        "screenshot $NOW/expensive-1-alert-$OS.png" "press キャンセル" "sleep 2" "screen $NOW/expensive-2-canceled-$OS.txt" \
        "press ライセンスに同意して取得" "sleep 1" "press 取得する" "sleep 2" "screen $NOW/expensive-3-going-$OS.txt" "press 中止" "sleep 1"
    try -fakeDownload success -fakeExpensive YES
    $DRIVE "$UDID" "$BUILD/drive" "press 再開" "sleep 1" "screen $NOW/expensive-4-resumed-$OS.txt" "wait オフ 30" state
    try -fakeDownload success -fakeExpensive halfway -resetModels YES
    $DRIVE "$UDID" "$BUILD/drive" "press スキップ" "press 2B" "press ライセンスに同意して取得" "sleep 7" "screen $NOW/wifi-1-waiting-$OS.txt" \
        "screenshot $NOW/wifi-1-waiting-$OS.png" "sleep 2" "screen $NOW/wifi-2-still-$OS.txt" \
        home "sleep 2" return "sleep 1" "screen $NOW/wifi-3-back-$OS.txt" "press 中止" "sleep 1"
    try -fakeDownload success -fakeExpensive YES -fakeFreeSpace 100
    $DRIVE "$UDID" "$BUILD/drive" "press 再開" "sleep 1" "screen $NOW/wifi-4-space-$OS.txt" "press OK"
    try -fakeDownload success -fakeExpensive YES
    $DRIVE "$UDID" "$BUILD/drive" "press 再開" "sleep 1" "screen $NOW/wifi-5-asked-$OS.txt" "press 取得する" "wait オフ 30" state
} | tee "$RUN/before-$OS.txt"
cmp "$RUN/wifi-1-waiting-$OS.txt" "$RUN/wifi-2-still-$OS.txt" && echo 進まない
for file in "$RUN"/space-[12]-*-"$OS".txt "$RUN"/expensive-[1-4]-*-"$OS".txt "$RUN"/wifi-[1-5]-*-"$OS".txt; do
    echo "== $(basename "$file")"; grep -E '^button|空き|通信量|待って|取得します|取得して|止まって|MB' "$file"; echo
done
```

期待:

- `space-1-alert`: `空き容量が足りません`、`0.8B の取得には 0.57GB の空きが必要です。`、`OK`。`space-2-closed` は選択のまま（`ライセンスに同意して取得` が `enabled` で、`中止` が無い）。
- `expensive-1-alert`: `通信量のかかる接続です`、`モバイル通信などで 1.8GB を取得します。よろしいですか？`、`キャンセル`、`取得する`。`expensive-2-canceled` は選択のまま。`expensive-3-going` は `2B を取得しています。` で、量が 0 より大きい。
- `expensive-4-resumed`: 起動し直しても確認は出ず、取得が進んでいる。`state` は `オフ enabled`。
- `wifi-1-waiting`: 確認なしで始まり、`2B を取得しています。` に `Wi-Fi につながるのを待っています。` が付き、量は半分（`903MB`）。`進まない` が出る。`wifi-3-back` ではその 1 行が無く、量が増えている。
- `wifi-4-space`: `空き容量が足りません` で、残りの量（1.8GB より小さい）が必要と出る。通信の確認は出ない。`wifi-5-asked`: Wi-Fi で始めた取得なので、`再開` で確認が出る。進めると `state` は `オフ enabled`。
- スクリーンショットで、文字やボタンが重ならず、切れていない。

## 5. Release のビルドの中身

端末は要らない。Debug のビルドを同じ方法で調べ、探し方が正しいことも確かめる。

```sh
xcodebuild build -quiet -project BT.xcodeproj -scheme BT -configuration Release \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$BUILD/app"
for configuration in Release Debug; do
    echo "== $configuration"
    (cd "$BUILD/app/Build/Products/$configuration-iphonesimulator/BT.app" && find . -name 'check-article*' &&
        LC_ALL=C grep -r -l -a -E 'FakeEngine|RecordingEngine|DebugLaunch|checkArticle|resetsModels|discardAll|fakeDelay|fakeFail|fakeMismatch|lowPower|FakeTransfer|fakeDownload|FakeModels|FakeConnection|fakeExpensive|fakeFreeSpace|7bca3f2943e2|a8e85c7382c1|resetModels|［訳］' .)
done | tee "$RUN/release-contents.txt"
{ git ls-files; find "$BUILD"/app/Build/Products/{Release,Debug}-iphonesimulator/BT.app -type f; } > "$BUILD/files.txt"
wc -l < "$BUILD/files.txt"; grep -i '\.gguf$' "$BUILD/files.txt" || echo モデルは入っていない
du -sh "$BUILD"/app/Build/Products/{Release,Debug}-iphonesimulator/BT.app
```

期待: `== Release` の下に何も出ない（`-thermal` は、本物の熱状態を読む API の名前に含まれるので探さない。読み取りは `DebugLaunch` にある）。`== Debug` の下には `check-article` の 3 つのファイルと `BT.debug.dylib` が出る。`モデルは入っていない` が出て、どちらの `BT.app` もモデル（573MB）よりずっと小さい。

## 6. bt-smoke（Mac、本物のモデル）

```sh
(cd Engine && swift run bt-smoke <0.8B の GGUF>) > "$RUN/bt-smoke.txt" 2> "$BUILD/bt-smoke.log"; echo "exit $?" >> "$RUN/bt-smoke.txt"
grep -E '^(ok|FAIL|exit)' "$RUN/bt-smoke.txt"
```

期待: `FAIL` が無く、`exit 0`。日本語の訳文が出る。失敗したときの詳細は `$BUILD/bt-smoke.log`。`Engine/.build` は通常の開発の出力なので、先にあったときは消さない。

## 7. 見えている段落が先、ページの変化への追従

訳した順番は偽のエンジンのログの `start` で見る。`start` の後ろは、送った文の先頭 40 文字（リンクなどのタグも入る）。

見えている段落が先（確認用の記事）。途中までスクロールしてから翻訳し、翻訳中に、訳すのが追いつかない速さで先へスクロールする（全部訳すまで 4 分ほどかかる）:

```sh
START=$(date '+%Y-%m-%d %H:%M:%S')
xcrun simctl launch --terminate-running-process "$UDID" $APP -checkArticle YES -engine fake -fakeDelay 60
$DRIVE "$UDID" "$BUILD/drive" "wait オフ 20" scroll scroll scroll "sleep 2" "view $PWD/$RUN/view-start-$OS.txt" \
    translate "wait 翻訳中 5" scroll scroll scroll scroll scroll scroll "sleep 1" "view $PWD/$RUN/view-scrolled-$OS.txt" "wait 完了 600" | tee -a "$RUN/drive-$OS.txt"
xcrun simctl spawn "$UDID" log show --start "$START" --style compact \
    --predicate 'subsystem == "io.github.minorunakamura.bt" AND category == "FakeEngine"' > "$RUN/order-$OS.log"
grep -E '\] (start|finish|cancel) ' "$RUN/order-$OS.log" | sed -E 's/^[^ ]+ ([^ ]+) .*FakeEngine\] /\1 /' | head -60
for event in start finish cancel; do echo "$event $(grep -c "\] $event " "$RUN/order-$OS.log")"; done
```

期待:

- 最初の 4 つの `start`（同時に始まるので、この中の順は問わない）が、`view-start` にある段落。記事の先頭（`Git`、`<b>Git</b> (` …）ではない。`view-start` の最初と最後の段落は、画面の端に触れているだけで見えていないことがあり、始まるのが遅くてもよい。
- `view-scrolled` で訳している最中の段落は、途中の訳文（末尾に「…」）で出る。ログの原文とは、録った訳（`App/Debug/check-article.jsonl`）で対応を取る。
- `view-scrolled` の時刻（`drive.sh` が `DRIVE view <時刻>` と出す）の前後で、`view-scrolled` に見えている段落が先に始まり、そのすぐ下（先読みの範囲、2 画面分）が続く。飛ばした段落（記事の先頭の `Git`、`Torvalds started developing Git` など）は、そのあとに始まる。スクロールの時点で訳していた 4 つはそのまま `finish` する。スクロールの途中で見えた段落が間に入ることはある。
- 最後は `完了`。`start` と `finish` が同じ数で、`cancel` は 0（スクロールで見えなくなっても取り消さない）。`start` の数は 1 と同じで、段落の数より少し多い（タグが合わない段落は訳し直す）。

ページの変化への追従。試験用のページ（[changes.html](../scripts/changes.html)）を手元で配り、翻訳中に段落を足し、書き換え、消し、訳したあとに外して戻す:

```sh
/usr/bin/python3 -m http.server 8765 --bind 127.0.0.1 --directory .pi/skills/verify-project/scripts > "$BUILD/server.log" 2>&1 & SERVER=$!
START=$(date '+%Y-%m-%d %H:%M:%S')
xcrun simctl launch --terminate-running-process "$UDID" $APP -engine fake -fakeDelay 200
$DRIVE "$UDID" "$BUILD/drive" "open http://127.0.0.1:8765/changes.html" "sleep 3" translate "wait 翻訳中 5" "tap Change" \
    "wait 完了 90" "page $PWD/$RUN/changes-translated-$OS.txt" "tap Hide" "sleep 2" "page $PWD/$RUN/changes-hidden-$OS.txt" \
    "tap Show" "sleep 15" state "page $PWD/$RUN/changes-shown-$OS.txt" \
    translate "wait オフ 10" "sleep 2" "page $PWD/$RUN/changes-off-$OS.txt" | tee -a "$RUN/drive-$OS.txt"
kill "$SERVER"
xcrun simctl spawn "$UDID" log show --start "$START" --style compact \
    --predicate 'subsystem == "io.github.minorunakamura.bt" AND category == "FakeEngine"' > "$RUN/changes-$OS.log"
grep -E '\] (start|finish|cancel) ' "$RUN/changes-$OS.log" | sed -E 's/^[^ ]+ ([^ ]+) .*FakeEngine\] /\1 /'
for page in translated hidden shown off; do echo "== $page"; cat "$RUN/changes-$page-$OS.txt"; echo; done
```

ポート 8765 が使われているときは、別の番号にする（使っているプロセスは止めない）。

期待:

- 最初の `start` は One、Two、Three、Four。Change のあと、Two と Three が `cancel` になり、`Rewritten three` と `Added after four` が Five と Seven より先に始まる（ページの順）。
- Six の `start` は無い。取り消した Two と Three の `finish` も無い。ほかの 6 段落（One、Rewritten three、Four、Added、Five、Seven）は `start` と `finish` が 1 回ずつ。
- `changes-translated`: 上の 6 段落がこの順に並び、どれも `［訳］` が 1 つ付く。Two と Six は無い。
- `changes-hidden`: One だけが消える。`changes-shown`: `changes-translated` と同じで、One の `［訳］` は 1 つのまま。戻したあとも `完了` で、ログに One の 2 回目の `start` が無い。
- `changes-off`: 6 段落が英語に戻る（One も）。Three は書き換えたあとの文、足した段落も残る。

訳に反応して書き換えるページ。試験用のページ（[reactions.html](../scripts/reactions.html)）は、訳が入るたびにリンクへ注記を足す。翻訳して 10 秒待ち、オフにし、同じことをもう一度行う:

```sh
/usr/bin/python3 -m http.server 8765 --bind 127.0.0.1 --directory .pi/skills/verify-project/scripts > "$BUILD/server.log" 2>&1 & SERVER=$!
xcrun simctl launch --terminate-running-process "$UDID" $APP -engine fake -fakeDelay 5
$DRIVE "$UDID" "$BUILD/drive" "open http://127.0.0.1:8765/reactions.html" "sleep 3" "page $PWD/$RUN/reactions-original-$OS.txt"
for round in first again; do
    START=$(date '+%Y-%m-%d %H:%M:%S')
    $DRIVE "$UDID" "$BUILD/drive" translate "wait 完了 30" "sleep 2" "page $PWD/$RUN/reactions-$round-$OS.txt" \
        "sleep 10" state "page $PWD/$RUN/reactions-$round-later-$OS.txt" \
        translate "wait オフ 10" "sleep 2" "page $PWD/$RUN/reactions-$round-off-$OS.txt" | tee -a "$RUN/drive-$OS.txt"
    xcrun simctl spawn "$UDID" log show --start "$START" --style compact \
        --predicate 'subsystem == "io.github.minorunakamura.bt" AND category == "FakeEngine"' > "$RUN/reactions-$round-$OS.log"
    echo "== $round"
    for name in Plain Marked Inside After; do echo "$name $(grep '\] start ' "$RUN/reactions-$round-$OS.log" | grep -c "$name has")"; done
    for event in start finish cancel; do echo "$event $(grep -c "\] $event " "$RUN/reactions-$round-$OS.log")"; done
    cmp "$RUN/reactions-$round-$OS.txt" "$RUN/reactions-$round-later-$OS.txt" && echo 増えていない
done
kill "$SERVER"
for page in original first first-off again again-off; do echo "== $page"; cat "$RUN/reactions-$page-$OS.txt"; echo; done
```

期待:

- `first` も `again` も、`start` は Plain と Marked が 1 回、Inside と After が 3 回。合計は `start` と `finish` が 8 で、`cancel` は 0（ログはオフにするまでの全部なので、完了のあとの 10 秒も含む）。
- 10 秒後も `完了 enabled` で、`増えていない` が出る。
- `reactions-first` と `reactions-again`: 4 段落とも `［訳］` で始まる。Inside と After は注記が増えている。
- `reactions-first-off` と `reactions-again-off`: Plain と Marked が `reactions-original` と同じ文に戻る。Inside と After には、ページが足した注記が残る。Inside は、ページが訳文の中を書き換えたので `［訳］` も残る。

## 8. 途中の文字の表示

訳している間、段落に途中の文字が薄い色と末尾の「…」で出て、訳し終わると正式な訳に替わる。

確認用の記事を遅くした偽のエンジンで訳し、途中と完了後の画面を撮る（全部訳すまで 3 分ほどかかる）:

```sh
xcrun simctl launch --terminate-running-process "$UDID" $APP -checkArticle YES -engine fake -fakeDelay 40
$DRIVE "$UDID" "$BUILD/drive" "wait オフ 20" "screenshot $PWD/$RUN/preview-before-$OS.png" translate "wait 翻訳中 5" \
    "sleep 3" "view $PWD/$RUN/preview-early-$OS.txt" "screenshot $PWD/$RUN/preview-early-$OS.png" \
    "sleep 3" "view $PWD/$RUN/preview-later-$OS.txt" "screenshot $PWD/$RUN/preview-later-$OS.png" \
    "wait 完了 600" "view $PWD/$RUN/preview-done-$OS.txt" "screenshot $PWD/$RUN/preview-done-$OS.png" | tee -a "$RUN/drive-$OS.txt"
for at in early later; do echo "== $at"; grep '…$' "$RUN/preview-$at-$OS.txt"; done
grep -c '…$' "$RUN/preview-done-$OS.txt"
grep -c '^link \[' "$RUN/preview-done-$OS.txt"
```

期待:

- `early` と `later` に「…」で終わる日本語の段落があり、同じ段落は `later` のほうが長く、`early` の文字（末尾の「…」を除く）で始まる。タグ（`<a id=…>` など）は出ない。
- 途中のスクリーンショットで、その段落の文字が薄く、下線の付いたリンクが無い。文字が短い間は下に空きがあり、`preview-before` と比べて次の段落の位置が変わっていない（上の段落が訳し終わったあとは、訳の長さの分だけ動いてよい）。
- 完了後は「…」で終わる行が 0 件（最後から 2 つ目の `grep -c`。終了コードは 1 になる）。脚注のリンクがあり、スクリーンショットでは文字が元の濃さで、リンクに下線がある。

下の文が動かないことと、途中でオフにすると戻ること。試験用のページ（[preview.html](../scripts/preview.html)）は、ふつうの段落、余白と枠のある段落、表のセルの下に、訳さない文（`Below`）を置いている:

```sh
/usr/bin/python3 -m http.server 8765 --bind 127.0.0.1 --directory .pi/skills/verify-project/scripts > "$BUILD/server.log" 2>&1 & SERVER=$!
xcrun simctl launch --terminate-running-process "$UDID" $APP -engine fake -fakeDelay 200
$DRIVE "$UDID" "$BUILD/drive" "open http://127.0.0.1:8765/preview.html" "sleep 3" "page $PWD/$RUN/below-original-$OS.txt" \
    "top Below one" "top Below two" "top Below three" translate "wait 翻訳中 5" \
    "sleep 3" "page $PWD/$RUN/below-preview-$OS.txt" "screenshot $PWD/$RUN/below-preview-$OS.png" \
    "top Below one" "top Below two" "top Below three" state translate "wait オフ 10" "sleep 2" \
    "page $PWD/$RUN/below-off-$OS.txt" "screenshot $PWD/$RUN/below-off-$OS.png" \
    "top Below one" "top Below two" "top Below three" \
    translate "wait 完了 90" "page $PWD/$RUN/below-done-$OS.txt" | tee "$RUN/below-$OS.txt"
kill "$SERVER"
cmp "$RUN/below-original-$OS.txt" "$RUN/below-off-$OS.txt" && echo 復元した
for page in preview done; do echo "== $page"; cat "$RUN/below-$page-$OS.txt"; echo; done
```

期待:

- `top` は 3 つの `Below` を、訳す前、途中、オフのあとの順に出す。3 回とも同じ値。途中の `state` は `翻訳中 enabled`。
- `below-preview`: One、Two、Three が `［訳］` で始まり「…」で終わる途中の文字で、リンクが無い。
- `復元した` が出る。`below-off` のスクリーンショットで、文字が元の濃さで、リンクに下線がある。
- `below-done`: 3 段落に `［訳］` が付き、リンクが 3 つとも戻り、「…」が無い。

途中の更新が 0.15 秒に 1 回を超えないこと、途中の表示に反応するページで終わること、途中の表示中のページの書き換えは、UI テスト（`testShowsTheTranslationSoFar…`、`…ReactToTheirPreview`、`testPutsAPreviewedParagraphBack`）が確かめる。

## 9. 計算の失敗とタグの不一致

起動引数で、確認用の記事の決まった段落に失敗を起こす。失敗させるのは 2 つ目の段落（`Design goals of Git include speed…`。リンク 3 つ、脚注 3 つ）、タグを落とすのは冒頭の別の段落（`As with most other distributed…`。リンク 7 つ、脚注 1 つ）。読み込みと失敗の回数は偽のエンジンのログで数える。

失敗を 1 回だけ起こす:

```sh
START=$(date '+%Y-%m-%d %H:%M:%S')
xcrun simctl launch --terminate-running-process "$UDID" $APP -checkArticle YES -engine fake -fakeFail "Design goals" -fakeFailTimes 1
$DRIVE "$UDID" "$BUILD/drive" "wait オフ 20" "page $PWD/$RUN/fail-original-$OS.txt" \
    translate "wait 完了 60" "page $PWD/$RUN/fail-once-$OS.txt" | tee -a "$RUN/drive-$OS.txt"
xcrun simctl spawn "$UDID" log show --start "$START" --style compact \
    --predicate 'subsystem == "io.github.minorunakamura.bt" AND category == "FakeEngine"' > "$RUN/fail-once-$OS.log"
for event in load fail; do echo "$event $(grep -cE "\] $event( |\$)" "$RUN/fail-once-$OS.log")"; done
grep -E 'Gitの設計目標|Design goals|翻訳できませんでした' "$RUN/fail-once-$OS.txt"
```

期待: `load 2`（最初の読み込みと、読み込み直し 1 回）、`fail 1`。最後の `grep` は `Gitの設計目標` の行だけを出し、`Design goals` と `翻訳できませんでした` は出ない。

失敗を続け、別の段落のタグを落とす。そのあと翻訳をオフにする:

```sh
START=$(date '+%Y-%m-%d %H:%M:%S')
xcrun simctl launch --terminate-running-process "$UDID" $APP -checkArticle YES -engine fake \
    -fakeFail "Design goals" -fakeMismatch "As with most other distributed"
$DRIVE "$UDID" "$BUILD/drive" "wait オフ 20" translate "wait 完了 60" state "page $PWD/$RUN/fail-always-$OS.txt" \
    "screenshot $PWD/$RUN/fail-always-$OS.png" translate "wait オフ 10" "sleep 2" "page $PWD/$RUN/fail-off-$OS.txt" \
    "screenshot $PWD/$RUN/fail-off-$OS.png" | tee -a "$RUN/drive-$OS.txt"
xcrun simctl spawn "$UDID" log show --start "$START" --style compact \
    --predicate 'subsystem == "io.github.minorunakamura.bt" AND category == "FakeEngine"' > "$RUN/fail-always-$OS.log"
for event in load fail; do echo "$event $(grep -cE "\] $event( |\$)" "$RUN/fail-always-$OS.log")"; done
diff "$RUN/fail-once-$OS.txt" "$RUN/fail-always-$OS.txt"
cmp "$RUN/fail-original-$OS.txt" "$RUN/fail-off-$OS.txt" && echo 復元した
```

期待:

- `load 2`、`fail 2`（訳し直しも失敗する）。最後まで進み、`state` は `完了 enabled`。
- `diff` に出る違いは 2 つの段落だけ。`Design goals of Git…` は英語の原文で、リンクと脚注が残り、最後に `⚠︎ 翻訳できませんでした` が付く。`As with most other…` は、`［訳］` で始まる 1 つの文字だけの訳になり（文字だけで送る文は録っていないので、偽のエンジンは英文に `［訳］` を付けて返す）、リンク 7 つと脚注のリンク `[14]` が無い（文字としては残る）。
- `fail-always` のスクリーンショットで、`Design goals…` の段落の最後に、赤い地に白い文字の印が見える。
- `復元した` が出る。`fail-off` のスクリーンショットに印が無い。

ページのスタイルや Content-Security-Policy があっても印が出ること、印の付いた段落をページが書き換えると訳し直すこと、要素の属性まで元に戻ることは、UI テスト `testMarksAParagraphThatKeepsFailing` が確かめる。

## 10. 本物のエンジンとメモリ警告

モデルをアプリのデータ領域に写し、短いページ（[short.html](../scripts/short.html)。見出しと 6 段落）を本物のエンジンで訳す。モデルを持っているかは Mac 側の `vmmap`（モデルのファイルの割り当て）と `footprint`、読み込みの回数は llama.cpp が標準エラーに出すログで見る。`simctl launch` の `--stderr` のパスは、端末のデータ領域の中になる。

```sh
MODEL=~/.local/share/models/plamo/plamo-3-translate-0.8b-Q4_K_M.gguf
MODELS="$(xcrun simctl get_app_container "$UDID" $APP data)/Library/Application Support/Models"
LLAMA=~/Library/Developer/CoreSimulator/Devices/$UDID/data/tmp/bt-llama.log
COPIED="$BUILD/copied-model-$UDID"                      # 自分が写した印。片付けは、これがあるときだけモデルを消す
mkdir -p "$MODELS"
# 先に .gguf（リンクも）があれば利用者のもの。写さずにそれを使い、消さない
if FOUND=$(find "$MODELS/" -maxdepth 1 -iname '*.gguf') && [ -z "$FOUND" ]; then
    touch "$COPIED" && cp "$MODEL" "$MODELS/"
else
    echo "写さない: $FOUND"
fi
loads() { grep -c 'loaded meta data' "$LLAMA"; }
memory() { echo "$1: モデルの割り当て $(vmmap "$PID" | grep -c '\.gguf$')、$(footprint "$PID" | grep -o 'Footprint: [0-9]* [KMG]B')、読み込み $(loads)"; }
warn() { xcrun devicectl device process sendMemoryWarning --device "$UDID" --pid "$PID"; }
/usr/bin/python3 -m http.server 8765 --bind 127.0.0.1 --directory .pi/skills/verify-project/scripts > "$BUILD/server.log" 2>&1 & SERVER=$!
rm -f "$LLAMA"
PID=$(xcrun simctl launch --terminate-running-process --stderr=/tmp/bt-llama.log "$UDID" $APP | sed 's/.*: //')
$DRIVE "$UDID" "$BUILD/drive" state "open http://127.0.0.1:8765/short.html" "sleep 3" state "page $PWD/$RUN/real-original-$OS.txt" \
    translate "wait 完了 180" "page $PWD/$RUN/real-first-$OS.txt" "screenshot $PWD/$RUN/real-first-$OS.png" | tee -a "$RUN/drive-$OS.txt"
{ memory 訳したあと; warn; sleep 2; memory 警告のあと; } | tee "$RUN/real-memory-$OS.txt"
$DRIVE "$UDID" "$BUILD/drive" state translate "wait オフ 10" "sleep 2" "page $PWD/$RUN/real-off-$OS.txt" \
    translate "wait 完了 180" "page $PWD/$RUN/real-again-$OS.txt" translate "wait オフ 10" | tee -a "$RUN/drive-$OS.txt"
memory もう一度訳したあと | tee -a "$RUN/real-memory-$OS.txt"
cmp "$RUN/real-original-$OS.txt" "$RUN/real-off-$OS.txt" && echo 復元した
cat "$RUN/real-first-$OS.txt"; echo; echo ==; cat "$RUN/real-again-$OS.txt"
```

期待:

- 最初の `state` は `オフ disabled`（ブラウザが最初から出ていて、ページが無い）、ページを開くと `オフ enabled`。
- `real-first` も `real-again` も、見出しと 6 段落がすべて日本語で、`link 池` のようなリンクが 1 つ残り、`翻訳できませんでした` が無い。言い回しは変わってよい。
- 訳したあとは割り当て 1、読み込み 1。警告のあとは割り当て 0 で、`Footprint` が数百 MB 減る。警告のあとも訳文と `完了` は残る。もう一度訳したあとは割り当て 1、読み込み 2。

`devicectl` の成功の表示だけでは、アプリに届いた証拠にならない。割り当てが消えたことで判断する。Darwin 通知 `UISimulatedMemoryWarningNotification` を `notifyutil -p` で送る方法は、iOS 26.5 では送信に成功してもアプリに届かなかった。

続けて、読み込んだ直後（最初の 4 つを訳している間）に警告を起こす。画面の操作は 1 回にまとめて裏で動かし、2 回目の警告もすぐに送る:

```sh
rm -f "$LLAMA"
PID=$(xcrun simctl launch --terminate-running-process --stderr=/tmp/bt-llama.log "$UDID" $APP | sed 's/.*: //')
$DRIVE "$UDID" "$BUILD/drive" "open http://127.0.0.1:8765/short.html" "sleep 3" \
    translate "wait 完了 180" "page $PWD/$RUN/real-during-$OS.txt" state > "$BUILD/during.txt" & DRIVING=$!
until grep -q 'compute buffer size' "$LLAMA" 2>/dev/null; do
    kill -0 "$DRIVING" 2>/dev/null || { echo 読み込む前に操作が終わった; break; }
    sleep 0.1
done
{ warn; warn; memory 警告のすぐあと; } | tee "$RUN/real-during-memory-$OS.txt"
wait "$DRIVING"; echo "exit $?"; tee -a "$RUN/drive-$OS.txt" < "$BUILD/during.txt"
{ memory 訳したあと; vmmap --summary "$PID" | grep 'footprint (peak)'
    grep -oE 'loaded meta data|~llama_context' "$LLAMA" | uniq; } | tee -a "$RUN/real-during-memory-$OS.txt"
kill "$SERVER"
cat "$RUN/real-during-$OS.txt"
```

期待: 警告のすぐあとも割り当て 1（訳している段落が使っている）、読み込み 1。最後は `完了 enabled`、見出しと 6 段落がすべて日本語で `翻訳できませんでした` が無い。割り当て 1、読み込み 2。llama.cpp のログの順は `loaded meta data`、`~llama_context`（解放）、`loaded meta data` で、解放の前に 2 回目を読み込んでいない。`peak` は、1 回だけ読み込んだときの `Footprint` と同じくらいで、2 倍にならない。「すぐあと」までに訳し終わって割り当てが 0 か読み込みが 2 になっていたら、警告が翻訳中だったと言えないので、やり直す。

片付け。ログと、自分が写したモデルを消す（このあと SKILL.md の片付けも行う。変数はこの節の最初と同じもの）:

```sh
xcrun simctl terminate "$UDID" "$APP"
rm -f "$LLAMA"
if [ -e "$COPIED" ]; then rm -f "$MODELS/$(basename "$MODEL")" "$COPIED"; fi
```

## 11. 熱、省電力、背面で訳す範囲が変わる

熱「高い」と省電力。確認用の記事で、見えている段落と先の 2 画面分だけが訳され、スクロールすると先が訳される。1 回目は熱だけ、2 回目は省電力だけを指定する:

```sh
for name in thermal lowPower; do
    case $name in
        thermal) set -- -thermal serious ;;
        lowPower) set -- -thermal nominal -lowPower YES ;;
    esac
    START=$(date '+%Y-%m-%d %H:%M:%S')
    xcrun simctl launch --terminate-running-process "$UDID" $APP -checkArticle YES -engine fake "$@"
    $DRIVE "$UDID" "$BUILD/drive" "wait オフ 20" translate "wait 見えている所だけ 10" "sleep 5" state \
        "page $PWD/$RUN/$name-near-$OS.txt" "screenshot $PWD/$RUN/$name-near-$OS.png" "view $PWD/$RUN/$name-top-$OS.txt" \
        scroll "sleep 5" state "page $PWD/$RUN/$name-scrolled-$OS.txt" | tee -a "$RUN/drive-$OS.txt"
    xcrun simctl spawn "$UDID" log show --start "$START" --style compact \
        --predicate 'subsystem == "io.github.minorunakamura.bt" AND category == "FakeEngine"' > "$RUN/$name-$OS.log"
    echo "== $name"
    for event in start finish cancel; do echo "$event $(grep -c "\] $event " "$RUN/$name-$OS.log")"; done
    grep '\] start ' "$RUN/$name-$OS.log" | sed -E 's/^[^ ]+ ([^ ]+) .*FakeEngine\] /\1 /'
    diff "$RUN/$name-near-$OS.txt" "$RUN/$name-scrolled-$OS.txt" | grep -c '^>'
done
```

期待（2 回とも）:

- 2 回の `state` は `見えている所だけ enabled`。スクリーンショットのボタンは目の印で、翻訳中の回る印や完了のチェックと違う。
- `near`: 記事の先頭から、見えている段落（`top`）と先の 2 画面分までが日本語で、その先は最後まで英語のまま。
- ログの `start` は、スクロールの前に始まってから止まり、スクロールのあとに先の段落が始まる（間に 3 秒以上の空きがある）。`start` と `finish` は同じ数で 79 より少なく、`cancel` は 0。
- `scrolled`: `near` より先の段落まで日本語になり（最後の `grep -c` が 1 以上）、記事の終わりのほうは英語のまま。

非常に高い:

```sh
START=$(date '+%Y-%m-%d %H:%M:%S')
xcrun simctl launch --terminate-running-process "$UDID" $APP -checkArticle YES -engine fake -thermal critical
$DRIVE "$UDID" "$BUILD/drive" "wait オフ 20" "page $PWD/$RUN/critical-original-$OS.txt" "screenshot $PWD/$RUN/critical-before-$OS.png" \
    translate "wait 停止中 10" "sleep 5" state "page $PWD/$RUN/critical-$OS.txt" "screenshot $PWD/$RUN/critical-$OS.png" \
    translate "wait オフ 10" "screenshot $PWD/$RUN/critical-off-$OS.png" | tee -a "$RUN/drive-$OS.txt"
xcrun simctl spawn "$UDID" log show --start "$START" --style compact \
    --predicate 'subsystem == "io.github.minorunakamura.bt" AND category == "FakeEngine"' > "$RUN/critical-$OS.log"
grep -cE '\] (load|start)' "$RUN/critical-$OS.log"
cmp "$RUN/critical-original-$OS.txt" "$RUN/critical-$OS.txt" && echo 原文のまま
```

期待: `state` は `停止中 enabled`。`load` も `start` も 0 件（`grep -c` の終了コードは 1 になる）で、`原文のまま` が出る。`critical` のスクリーンショットで、ページの上に「本体が熱くなっているため、翻訳を止めています。」の帯があり、記事の見出しを覆っていない。`critical-before` と `critical-off` には帯が無い。

未確認: 熱が下がったときの再開は、起動引数では作れないので、この手順では確かめない（訳す順番の単体テストの範囲）。

背面と前面の往復。翻訳中にホーム画面へ出て 8 秒待ち、戻る:

```sh
START=$(date '+%Y-%m-%d %H:%M:%S')
xcrun simctl launch --terminate-running-process "$UDID" $APP -checkArticle YES -engine fake -fakeDelay 20
$DRIVE "$UDID" "$BUILD/drive" "wait オフ 20" translate "wait 翻訳中 5" "sleep 5" home "sleep 8" return state \
    "wait 完了 300" "page $PWD/$RUN/background-$OS.txt" | tee "$RUN/background-drive-$OS.txt"
xcrun simctl spawn "$UDID" log show --start "$START" --style compact \
    --predicate 'subsystem == "io.github.minorunakamura.bt" AND category == "FakeEngine"' > "$RUN/background-$OS.log"
grep -E '\] (start|finish|cancel) ' "$RUN/background-$OS.log" | sed -E 's/^[^ ]+ ([^ ]+) .*FakeEngine\] /\1 /' | grep -B 5 -A 5 cancel
for event in load start finish cancel; do echo "$event $(grep -cE "\] $event( |\$)" "$RUN/background-$OS.log")"; done
grep -cE '…$|翻訳できませんでした|［訳］' "$RUN/background-$OS.txt"
```

1 の `article-translated` があるときは、`cmp "$RUN/article-translated-$OS.txt" "$RUN/background-$OS.txt"` で同じ内容かも見る。無いときは `background` を読み、1 の期待と照らす。

期待:

- `home` の時刻（`drive.sh` が出す）から 1 秒ほどで `cancel` が 4 行あり、そのあと `return` の時刻まで `start` も `finish` も無い。
- `return` のあと、取り消した 4 つの段落がもう一度 `start` になる。`state` は `翻訳中 enabled`。
- 最後は `完了`。`load` は 1、`cancel` は 4、`start` は `finish` より 4 多い。
- `background` は 1 の `article-translated` と同じ内容で、最後の `grep -c` は 0（途中の文字も失敗の印も残らない）。

## 12. クローン直後からの README の手順

Git に入るファイル（管理対象と、ignore されていない未追跡。未コミットの変更も含む）だけを新しいフォルダに写し、README の手順だけでビルドとテストをする。作業フォルダの `.llama.cpp`、`Engine/llama.xcframework`、`Engine/.build` は使わない。空きが 6GB ほどと、インターネット接続が要る。UI テストはアプリを端末に入れるので、先に SKILL.md の「準備」で `$APP` が入っていないことを確かめる。

```sh
CLEAN="${BUILD:?}/clean"
mkdir "$CLEAN"
git ls-files -z --cached --others --exclude-standard | tar -cf - --null -T - | tar -xf - -C "$CLEAN"
git -C "$CLEAN" init -q && git -C "$CLEAN" add -A
ls -A "$CLEAN" "$CLEAN/Engine"
```

`RUN` は相対パスなので、移る前にルートで `RUN="$PWD/$RUN"` として絶対パスにする（ほかの節は `$PWD/$RUN` と書くので、12 が終わったら元の値に戻す）。`$CLEAN` に移り、README の「ビルドとテスト」のコマンドを、書いてある順に、書いてあるまま実行する。画面を開くだけの `open` は省く。`OS=` と `name=` は、README の説明のとおり、使う端末に合わせる。出力を `$RUN` の `readme-build-llama.txt`、`readme-swift-test.txt`、`readme-ui-$OS.txt` に残し、それぞれの終了コードを記録する。

終わったら、リポジトリのルートに戻って調べる（この Mac だけの ignore の設定は使わない）:

```sh
CLEAN="${BUILD:?}/clean"
git -C "$CLEAN" -c core.excludesFile=/dev/null status --short | grep -v '^A  ' || echo 生成物は出ない
git -C "$CLEAN" -c core.excludesFile=/dev/null status --short --ignored | grep '^!!'
grep -E 'Test run with|Executed .* tests|TEST (SUCCEEDED|FAILED)' "$RUN"/readme-*.txt
```

期待:

- 写した直後の `ls` に、`.llama.cpp`、`BT.xcodeproj`、`llama.xcframework`、`.build` が無い。
- README のコマンドがすべて終了コード 0。`swift test` と、iOS 26 と 27 の UI テストに失敗が無い。README に無い操作が要ったら不一致。
- `生成物は出ない` が出る。`!!` の行に `BT.xcodeproj/`、`Engine/llama.xcframework/`、`.llama.cpp/` がある（作られていて、管理外になっている）。

片付け。UI テストが入れたものは、使った端末ごとに消す（`$APP` が先に入っていなかったときだけ）:

```sh
xcrun simctl uninstall "$UDID" "$APP"
xcrun simctl uninstall "$UDID" "$APP.uitests.xctrunner"
```

ビルドは Xcode の DerivedData にも出力を作る。そこには利用者のものもあるので、`$CLEAN` の中のプロジェクトの分だけを一覧にし、どの行も `$CLEAN` の下であることを読んで確かめる:

```sh
CLEAN="${BUILD:?}/clean"
for info in ~/Library/Developer/Xcode/DerivedData/*/info.plist; do
    workspace=$(plutil -extract WorkspacePath raw "$info") || continue
    case "$workspace" in
        "$CLEAN"/* | "/private$CLEAN"/*) printf '%s\t%s\n' "$(dirname "$info")" "$workspace" ;;
    esac
done | tee "$BUILD/derived-data.txt"
```

一覧のものと `$CLEAN` を消す:

```sh
CLEAN="${BUILD:?}/clean"
cut -f 1 "$BUILD/derived-data.txt" | while IFS= read -r folder; do rm -rf "$folder"; done
rm -rf "$CLEAN"
```

## 13. 公開するファイルの中身

今のファイル（未コミットの変更も含む）と、これまでのコミットの両方を調べる。

```sh
PRIVATE='[0-9A-Fa-f]{8}-([0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}|[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}|/Users/[A-Za-z]|(^|[^A-Za-z0-9_])[A-Z0-9]{10}([^A-Za-z0-9_]|$)'
printf '%s\n' "$UDID" "/Users/$USER" "$(printf 'A%.0s' 1 2 3 4 5 6 7 8 9 10)" | grep -cE "$PRIVATE"
git ls-files --cached --others --exclude-standard | tee "$RUN/public-files.txt"
{ echo == 今のファイル; git ls-files -z --cached --others --exclude-standard | xargs -0 grep -nIoE "$PRIVATE" /dev/null
    echo == これまでのコミット; git log --all -p --format='%H%n%B' | grep -vE '^[0-9a-f]{40}$' | grep -oE "$PRIVATE" | sort | uniq -c; } | tee "$RUN/public-private.txt"
git log --all --name-only --format= | sort -u | grep -vxFf "$RUN/public-files.txt" || echo 消したファイルは無い
```

期待:

- 最初の数は 3（端末の UDID、個人のパス、チーム ID の形をどれも見つけられる）。
- `今のファイル` にも `これまでのコミット` にも、UDID、個人のパス、チーム ID が無い。チーム ID と同じ形（大文字と数字の 10 文字）の普通の語は出てよい（いまは `BEGINSWITH` と `PARAGRAPHS`）。ほかの語が出たら、前後を読んで判断し、記録に書く。
- `public-files.txt` と、過去にあって消したファイルのうち、文書は `README.md`、確認用の記事と出典（`App/Debug/check-article.*`）、同梱するライセンスの本文と取得元（`App/License/plamo-community-license-ja.*`）、この検証 Skill だけ。どれも開いて読み、設計の議論、実装計画、ライセンスの読み、審査の見込みが無い。

## 14. 本物の取得

Hugging Face から 0.8B を取得し、中止と再開、ホーム画面への往復、アプリの終了と起動し直しをはさんで最後まで取り、短いページを訳す。端末ごとに 0.57GB を通信し、同じだけ空きを使う。途中で `-fakeExpensive YES` を付けるのは、通信量のかかる接続の確認を出すため（本物の接続は変わらないので、取得は進む）。Mac 自体が通信量のかかる接続（テザリングなど）のときは行わない。

最初に `-resetModels YES` で初回の状態にする。置いてある本物のモデルを消すので、自分が入れたアプリだけで行う。取得が動いている間にアプリをアンインストールしたり、端末を止めたりしない（やめるときは「中止」を押してから）。

続けて行う（間を空けると、途中を確かめる前に取得が終わる）。この節のほかの手順も、ここで決める変数と関数を使う:

```sh
real() { xcrun simctl launch --terminate-running-process "$UDID" $APP "$@"; }
DATA="$(xcrun simctl get_app_container "$UDID" $APP data)"; MODELS="$DATA/Library/Application Support/Models"
NOW="$PWD/$RUN/real"
MODEL=~/.local/share/models/plamo/plamo-3-translate-0.8b-Q4_K_M.gguf
left() { ls "$MODELS" "$DATA/tmp" | grep -E 'gguf|unchecked|CFNetworkDownload' || echo 何も残っていない; }
{
    real -resetModels YES
    $DRIVE "$UDID" "$BUILD/drive" "press スキップ" "sleep 1" "screen $NOW-0-choice-$OS.txt"
    real
    $DRIVE "$UDID" "$BUILD/drive" "press ライセンスに同意して取得" "sleep 8" "screen $NOW-1-going-$OS.txt" "screenshot $NOW-1-going-$OS.png" \
        "press 中止" "sleep 2" "screen $NOW-2-stopped-$OS.txt" "sleep 3" "screen $NOW-3-still-$OS.txt" \
        "press 再開" "sleep 4" "screen $NOW-4-resumed-$OS.txt" home "sleep 6" return "sleep 1" "screen $NOW-5-back-$OS.txt"
    xcrun simctl terminate "$UDID" $APP; sleep 3
    real -fakeExpensive YES
    $DRIVE "$UDID" "$BUILD/drive" "sleep 2" "screen $NOW-6-relaunched-$OS.txt" quit
    sleep 3
    real -fakeExpensive YES
    $DRIVE "$UDID" "$BUILD/drive" "sleep 2" "screen $NOW-7-quit-$OS.txt" "press 再開" "sleep 1" "screen $NOW-8-asked-$OS.txt" \
        "press 取得する" "sleep 4" "screen $NOW-9-allowed-$OS.txt"
    echo "== 取得中"; ls "$MODELS"
    real -fakeExpensive YES
    $DRIVE "$UDID" "$BUILD/drive" "sleep 2" "screen $NOW-10-relaunched-$OS.txt" "sleep 5" "screen $NOW-11-later-$OS.txt" \
        "wait オフ 1200" "sleep 2" state "screenshot $NOW-12-browser-$OS.png"
    echo "== 終わった"; ls "$MODELS"; ls "$DATA/tmp" | grep CFNetworkDownload || echo 途中のファイルは残っていない
} | tee "$RUN/real-download-$OS.txt"
for file in "$NOW"-[0-9]-*-"$OS".txt "$NOW"-1[01]-*-"$OS".txt; do
    echo "== $(basename "$file")"; grep -E '^button|待って|通信量|取得します|取得して|止まって|できません|MB' "$file"; echo
done
```

ファイルと、最初の翻訳:

```sh
{
    stat -f '%z' "$MODELS"/*.gguf; shasum -a 256 "$MODELS"/*.gguf | cut -d ' ' -f 1
    xattr -p com.apple.metadata:com_apple_backup_excludeItem "$MODELS" | plutil -p -
} | tee "$RUN/real-file-$OS.txt"
/usr/bin/python3 -m http.server 8765 --bind 127.0.0.1 --directory .pi/skills/verify-project/scripts > "$BUILD/server.log" 2>&1 & SERVER=$!
$DRIVE "$UDID" "$BUILD/drive" "open http://127.0.0.1:8765/short.html" "sleep 3" translate "wait 完了 180" \
    "page $NOW-13-translated-$OS.txt" "screenshot $NOW-13-translated-$OS.png" state | tee -a "$RUN/drive-$OS.txt"
kill "$SERVER"
real
$DRIVE "$UDID" "$BUILD/drive" "sleep 2" state | tee -a "$RUN/drive-$OS.txt"
cat "$NOW-13-translated-$OS.txt"
```

期待:

- `0-choice`: `ライセンスに同意して取得` が `enabled`。
- `1-going`: `0.8B を取得しています。`、0 より大きい量と全体（`573MB`）、`中止`。`2-stopped` と `3-still` は同じ内容で、`0.8B の取得は止まっています。` と `再開`、量は 0 より大きい。
- `4-resumed` の量は `3-still` より大きく（続きから）、`5-back` の量は `4-resumed` より大きい（背面でも進んだ）。`5-back` では、終わってブラウザに切り替わっていてもよい。
- `6-relaunched`: 起動し直すと、押さなくても取得中で、量は `5-back` より大きい。Wi-Fi で始めた取得なので `Wi-Fi につながるのを待っています。` が付く。
- `7-quit`: アプリスイッチャーで終了すると取得は止まる。失敗ではなく `0.8B の取得は止まっています。` で、量は `6-relaunched` 以上。`8-asked` は `通信量のかかる接続です` の確認。
- `9-allowed`: 量は `7-quit` より大きい（許可しても 0 に戻らない）。`10-relaunched`: 取得中で、量は `9-allowed` より大きく、`Wi-Fi につながるのを待っています。` が無い（許可は OS の取得から読むので、OS に伝わっている）。`11-later` の量はさらに大きい（起動し直しても表示が進む）。
- `取得中` の `ls` は `.gguf.partial` 1 つだけ。終わると `state` は `オフ disabled`（ブラウザで、ページが無い）。`終わった` の `ls` は `plamo-3-translate-0.8b-Q4_K_M.gguf` 1 つだけで、`途中のファイルは残っていない` が出る。
- サイズは `573126848`、SHA-256 は `70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6`。`plutil` は `"com.apple.MobileBackup"`（バックアップから除く印。フォルダに付け、中のファイルに効く）。
- `13-translated` は見出しと 6 段落がすべて日本語で、`翻訳できませんでした` が無い。起動し直した `state` も `オフ disabled`（最初からブラウザ）。
- どの画面とスクリーンショットにも、通知の許可を求める表示が無い。

途中で取得が終わって確かめられなかった項目は、最初からやり直すか、未確認と記録する。

取得を途中でやめると何も残らないこと。中止したあとに選び直すときと、取得が動いている間に `-resetModels YES` で起動し直したとき（最後まで取ったあとに行う。モデルも消える）。

```sh
{
    real -resetModels YES
    $DRIVE "$UDID" "$BUILD/drive" "press スキップ" "press ライセンスに同意して取得" "sleep 5" "press 中止" "sleep 2"
    echo "== 中止した"; left
    $DRIVE "$UDID" "$BUILD/drive" "press 取得をやめて" "sleep 2" "screen $NOW-14-discarded-$OS.txt"
    echo "== 選び直した"; left
    $DRIVE "$UDID" "$BUILD/drive" "press ライセンスに同意して取得" "sleep 5" "screen $NOW-15-again-$OS.txt"
    real -resetModels YES
    $DRIVE "$UDID" "$BUILD/drive" "press スキップ" "sleep 5" "screen $NOW-16-reset-$OS.txt"
    echo "== 消した"; left
} | tee "$RUN/real-discard-$OS.txt"
grep -hE '^button|取得して|MB' "$NOW"-1[4-6]-*-"$OS".txt
```

期待: `中止した` は `.gguf.partial` と `CFNetworkDownload_….tmp` が 1 つずつ。`選び直した` と `消した` は `何も残っていない`。`14-discarded` と `16-reset` は選択の画面、`15-again` は取得中。

確認の途中でアプリが終わったときの引き継ぎ。取り終えて確認する前のファイル（`Models/0.8B.unchecked`）を、手元のモデルの写しと、壊れたファイルで代わりに置く。通信はしない（写しは最後に消す）。モデルが無く、紹介は見た状態（上の手順の終わりの状態）から始める:

```sh
{
    xcrun simctl terminate "$UDID" $APP
    mkdir -p "$MODELS"; echo broken > "$MODELS/0.8B.unchecked"
    real
    $DRIVE "$UDID" "$BUILD/drive" "sleep 2" "screen $NOW-17-broken-$OS.txt"
    echo "== 壊れていた"; left
    xcrun simctl terminate "$UDID" $APP
    cp "$MODEL" "$MODELS/0.8B.unchecked"
    real
    $DRIVE "$UDID" "$BUILD/drive" "wait オフ 30" state
    echo "== 確認が通った"; left
    real -resetModels YES
    $DRIVE "$UDID" "$BUILD/drive" "sleep 2" "screen $NOW-18-reset-$OS.txt"
    echo "== 消した"; left
} | tee "$RUN/real-unchecked-$OS.txt"
grep -hE '^button|できません|壊れて|MB' "$NOW"-1[78]-*-"$OS".txt
```

期待: `壊れていた` は `何も残っていない` で、`17-broken` は `取得したファイルが壊れていました。…` と `再試行`。`確認が通った` は `.gguf` 1 つだけで、`state` は `オフ disabled`。`消した` は `何も残っていない` で、`18-reset` は紹介の 1 枚目。

アプリが動いていない間に取得が終わったときの引き継ぎ（さらに 0.57GB を通信する。OS はどちらか 1 つでよい）。取得中にアプリを終了し、起動しないまま、OS がアプリを背面で起動してモデルを置くのを待つ:

```sh
{
    real -resetModels YES
    $DRIVE "$UDID" "$BUILD/drive" "press スキップ" "press ライセンスに同意して取得" "sleep 5" "screen $NOW-19-going-$OS.txt"
    xcrun simctl terminate "$UDID" $APP; date "+終了した %H:%M:%S"
    for second in $(seq 1200); do [ -e "$MODELS/$(basename "$MODEL")" ] && break; sleep 1; done
    date "+置かれた %H:%M:%S"; left; xcrun simctl spawn "$UDID" launchctl list | grep "UIKitApplication:$APP\["
    xcrun simctl launch "$UDID" $APP
    $DRIVE "$UDID" "$BUILD/drive" "sleep 2" state
} | tee "$RUN/real-background-$OS.txt"
```

期待: `置かれた` のあと、`.gguf` 1 つだけがあり、起動していないのにアプリのプロセスがある（1 列目が番号）。開くと `state` は `オフ disabled`（最初からブラウザ）。

アプリが持つ値を Hugging Face の API と照合する（端末によらず 1 回）:

```sh
swift=Engine/Sources/BTEngine/TranslationModel.swift
grep -oE 'https://huggingface.co/[^"]+' $swift | while IFS= read -r url; do
    rest=${url#https://huggingface.co/}; repository=${rest%%/resolve/*}; rest=${rest#*/resolve/}; revision=${rest%%/*} file=${rest#*/}
    curl -fsS "https://huggingface.co/api/models/$repository/tree/$revision" | jq -r --arg file "$file" '.[] | select(.path == $file) | "\(.size) \(.lfs.oid)"' |
        while read -r size sha256; do
            echo "$file $size $sha256"
            grep -A 2 -F "$url" $swift | tr -d _ | grep -cE "size: $size,|sha256: \"$sha256\""
        done
done | tee "$RUN/hugging-face.txt"
```

期待: 0.8B と 2B の 2 組が出て、どちらも次の行の数が `2`（サイズと SHA-256 がアプリの値と同じ）。`curl` は、固定したリビジョンにそのファイルがあることも確かめている。

未確認: 本物の通信の失敗、通信量のかかる接続で待つことと進むこと、端末やアプリを長く離れたあとの再開。
