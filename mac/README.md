# History Recorder for Mac

コピー・貼り付け・クリック・アプリの切り替えを記録し、「時刻 → アプリ → 操作 → 詳細」のツリーで振り返るアプリです。Windows 版 v0.1 と同じ機能で、保存データも共通です。macOS 15.4 以降で動きます。

## ビルド

Xcode 26 以降で `HistoryRecorder.xcodeproj` を開いて実行します。

自分の証明書で署名すると、作り直しても macOS の許可が残りやすくなります。`Config/Local.xcconfig` を作り、`Config/Base.xcconfig` に書いてある2行を入れてください。

## 記録するもの・しないもの

- 記録はこの Mac の中だけに保存し、外部へは送りません。
- キーボードは ⌘V かどうかだけを見ます。打った文字は記録しません。
- パスワード管理アプリでの操作と、秘密の印が付いたコピーは記録しません。
- History Recorder 自身の操作は、プロセス ID で見分けて除外します。
- ウィンドウを閉じるとアプリが終わり、記録も止まります。

## 保存先

`~/Library/Application Support/HistoryRecorder/`

- `logs/yyyy-MM-dd.jsonl`：1行1件の JSON
- `img/`：クリックした場所の画像

Windows 版の `%AppData%\HistoryRecorder\` にある `logs` と `img` の中身を同じ場所へ入れると、そのまま読めます。同じ日付のファイルが両方にある時は、上書きせず、中身をつなげてください。

## Windows 版との違い

- 画像を残すのは、押した部品の名前が分からない時だけです（Windows 版は毎回残します）。
- 記録が増えても、ツリーの開閉はそのまま保たれます。

## リリース

`mac-v0.1.0` のようなタグを付けると、GitHub Actions がビルドし、Releases に下書きを作ります。
