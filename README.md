# BT

英語のページを、端末の中で動く翻訳モデルで日本語に訳す iOS 用のブラウザです。開発中で、今あるのは翻訳エンジンのパッケージ（`Engine/`）だけです。

## 必要なもの

- macOS 26 以降の Mac
- Xcode 26 以降
- CMake（`brew install cmake`）

## ビルドとテスト

最初に [llama.cpp](https://github.com/ggml-org/llama.cpp) の XCFramework を作ります。

```sh
scripts/build-llama.sh
```

llama.cpp のソース（タグ `b13729`）を `.llama.cpp/` に取得し、公式のスクリプトでビルドして `Engine/llama.xcframework` に置きます。約 3 分かかります。どちらも Git の管理外です。

テストは Mac で動きます。モデルは要りません。

```sh
cd Engine && swift test
```

## 本物のモデルでの確認

[pfnet/plamo-3-translate-0.8b-GGUF](https://huggingface.co/pfnet/plamo-3-translate-0.8b-GGUF) の `plamo-3-translate-0.8b-Q4_K_M.gguf` を取得して、Mac で訳せることを確かめます。

```sh
cd Engine && swift run bt-smoke <model.gguf>
```
