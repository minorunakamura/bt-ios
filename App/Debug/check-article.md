# 確認用の記事

- `check-article.html`: Wikipedia「Git」（https://en.wikipedia.org/wiki/Git ）の本文から作った確認用のページ。著者は、そのページの変更履歴（https://en.wikipedia.org/w/index.php?title=Git&action=history ）にある。元のページから見出しと段落だけを取り出し、簡単な見た目を付けた（変更あり）。
- `check-article.jsonl`: `check-article.html` の本文を PLaMo 3 Translate 0.8B で日本語にした機械翻訳。1 行が、モデルに送った文（`source`）と返ってきた訳（`translation`）。人の手による修正はしていない。

どちらも [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/deed.ja) で提供する。開発用のビルドとテストにだけ入り、Release のビルドには入らない。
