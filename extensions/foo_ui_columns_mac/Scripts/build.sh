#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
sdk=$(cd "${FB2K_SDK_PATH:-../../SDK-2026-10-01}" && pwd)
build="$PWD/build"
mkdir -p "$build"
for project in "$sdk"/pfc/*.xcodeproj "$sdk"/foobar2000/{shared,SDK,foobar2000_component_client}/*.xcodeproj; do
    xcodebuild -quiet -project "$project" -scheme "$(basename "$project" .xcodeproj)" -derivedDataPath "$build/derived" -configuration Release \
        SYMROOT="$build/products" OBJROOT="$build/objects" ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
        MACOSX_DEPLOYMENT_TARGET=12.0 CODE_SIGNING_ALLOWED=NO build
done
name=foo_ui_columns_mac
bundle="$build/package/mac/$name.component"
mkdir -p "$bundle/Contents/MacOS"
mkdir -p "$bundle/Contents/Resources"
cp COPYRIGHT COPYING COPYING.LESSER "$bundle/Contents/Resources/"
cp Info.plist "$bundle/Contents/"
xcrun clang++ -arch arm64 -arch x86_64 -std=c++20 -O2 -DNDEBUG -Wno-braced-scalar-init -fobjc-arc -mmacosx-version-min=12.0 -I"$sdk" \
    -bundle src/ColumnsUI.mm -L"$build/products/Release" -Wl,-u,_foobar2000_get_interface \
    -lfoobar2000_component_client -lfoobar2000_SDK -lshared -lpfc \
    -framework Cocoa -framework Accelerate -framework UniformTypeIdentifiers \
    -o "$bundle/Contents/MacOS/$name"
codesign --force --sign - "$bundle"
(cd "$build/package" && /usr/bin/ditto -c -k --keepParent mac "$build/$name.fb2k-component")
