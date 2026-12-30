#!/bin/bash
# Builds Engine/llama.xcframework from the official llama.cpp source with its own build script, unpatched.
set -euo pipefail

tag=b13729
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source="$root/.llama.cpp/$tag"
output="$root/Engine/llama.xcframework"

if ! command -v cmake >/dev/null; then
    echo "error: cmake is not installed. Run: brew install cmake" >&2
    exit 1
fi

if [ ! -d "$source" ]; then
    # Moved into place only when complete, so an interrupted download is fetched again.
    rm -rf "$source.partial"
    git clone --depth 1 --branch "$tag" https://github.com/ggml-org/llama.cpp "$source.partial"
    mv "$source.partial" "$source"
fi

cd "$source"
./build-xcframework.sh macos ios-device ios-sim

# cp -R into an existing directory would nest the new copy inside it.
rm -rf "$output"
cp -R build-apple/llama.xcframework "$output"
echo "Built $output"
