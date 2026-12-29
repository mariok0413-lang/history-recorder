#!/bin/bash
# 開いて右のフォルダへドラッグするだけでインストールできる DMG を作る。
# 使い方：dmg/make-dmg.sh "<History Recorder.app の場所>" <書き出し先.dmg>
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
app=$1
out=$2
name="History Recorder"
link="アプリケーション"

tmp=$(mktemp -d)
vol="$tmp/vol"
mounted=
cleanup() {
  if [ -n "$mounted" ]; then hdiutil detach "$vol" -quiet -force || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT

# 書き込みの直後は Spotlight などがつかんでいて外せないことがあるので、何度か試す
detach() {
  for _ in 1 2 3 4 5 6; do
    if hdiutil detach "$vol" -quiet; then mounted=; return; fi
    sleep 2
  done
  echo "ディスクイメージを外せませんでした" >&2
  exit 1
}

megabytes=$(($(du -sm "$app" | cut -f1) + 20))
hdiutil create -quiet -size "${megabytes}m" -fs HFS+ -volname "$name" "$tmp/rw.dmg"
mkdir "$vol"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$vol" "$tmp/rw.dmg"
mounted=1

# Finder などが付けた目印が残っていると署名の確認で止まるので、中身だけを写す
ditto --noextattr --norsrc "$app" "$vol/$name.app"
ln -s /Applications "$vol/$link"
mkdir "$vol/.background"
swift "$here/background.swift" "$vol/.background/background.png"
python3 "$here/dsstore.py" "$vol" "$vol/.background/background.png" 640 400 \
  "$name.app=170,155" "$link=470,155"
rm -rf "$vol/.fseventsd" "$vol/.Trashes"
codesign --verify --deep --strict "$vol/$name.app"

detach
hdiutil convert -quiet "$tmp/rw.dmg" -format UDZO -imagekey zlib-level=9 -ov -o "$out"
hdiutil verify -quiet "$out"
echo "$out"
