# LIFECORE iPhone 1.0

SwiftUIとWidgetKitを使ったiPhone向けの初版です。対象はiOS 17以降です。

| 項目 | 設定 |
| --- | --- |
| App Store Connect | [LIFECOREのアプリ情報](https://appstoreconnect.apple.com/apps/6835455670/distribution/info) |
| アプリ | `com.yutakaueno.lifecore` |
| ウィジェット | `com.yutakaueno.lifecore.widget` |
| App Group | `group.com.yutakaueno.lifecore` |

## iPhoneでできること

- **今日の予定**。iPhoneを既存のTailscaleに接続し、アプリの「LIFECOREに接続」で既存のLIFECORE APIトークンを入力します。既存のカレンダーAPIから日本時間の今日と翌日の予定を取得します。トークンは端末のKeychainに保存します。
- **ホーム画面ウィジェット**。アプリを起動して予定を取得した後、iPhoneのホーム画面でLIFECOREの「今日の予定」を追加します。タップするとアプリの予定画面を開きます。ウィジェットは端末に取得済みの予定を使うため、翌日分以降の最新情報はアプリの起動または更新が必要です。
- **重要タスク**。「タスク」の追加・編集から重要タグ、作業開始時刻、期限、完了条件を設定できます。タスクはiPhone内に保存し、既存Web版のタスクには同期しません。
- **タスク通知**。通知を許可すると、重要タスクの未来の作業開始時刻と期限にiPhoneのローカル通知を予約します。通知を押すと該当タスクの詳細を開きます。詳細から「今すぐ始める」「完了にする」を選べます。テスト通知は約10秒後に届くので、初回の動作確認に使えます。

## Apple Watch

iPhoneで「予定ウィジェット」の予定を取得し、ペアリングしたApple WatchでLIFECOREを開くと、今日の予定と重要な端末タスクを確認できます。Watchに保存済みの内容は通信できない間も表示できます。文字盤の長方形枠またはスマートスタックには「LIFECOREの次の予定」を追加できます。更新はiPhoneからの同期とwatchOSの更新タイミングに従います。

Watch版の配布には、Apple DeveloperとCodemagicに Watchアプリ `com.yutakaueno.lifecore.watchkitapp` とWatchウィジェット `com.yutakaueno.lifecore.watchkitapp.widget` の配布用プロファイルを追加します。両方に既存の `group.com.yutakaueno.lifecore` を設定してください。iPhoneのTestFlightで更新し、LIFECOREの詳細からWatchにもインストールします。iPhoneとWatchの実機をペアリングして、iPhoneで予定を更新したとき、端末タスクを完了したとき、日付が変わったときの表示を確認します。

## macOSでビルドする

Xcode 26以降とXcodeGenを用意し、プロジェクトのルートで以下を実行します。

```sh
xcodegen generate
xcodebuild -project LIFECORE.xcodeproj -scheme LIFECORE -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

`LIFECORE` スキームのXCTestで、ディープリンク、重要タスクの通知対象の判定、日本時間の日付境界を確認します。

## WindowsからTestFlightに進む

1. Gitの非公開リポジトリにこのプロジェクトを置き、Codemagicから接続します。
2. `ios-simulator` を手動実行して、署名なしのコンパイルとXCTestを確認します。
3. Apple Developerの「証明書、識別子、プロファイル」でウィジェット用の明示的なApp IDとApp Groupを登録します。アプリ・ウィジェットの両方でApp Groupsを有効にして、同じApp Groupを関連付けます。Apple Distributionの証明書と、各バンドルID向けのApp Store配布用プロファイルをCodemagicに設定します。
4. CodemagicのDeveloper Portal連携を `lifecore-testflight` という名前で設定します。Appleの署名に使うファイルやキーはCodemagicの権限管理画面に登録します。
5. `ios-testflight-internal` を手動実行します。内部テスト専用で署名したビルドがApp Store Connectに送られます。処理完了後にTestFlightで内部グループのビルド・テスターを設定し、iPhoneのTestFlightでインストールします。

[Appleのビルドアップロード手順](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)・[内部テスター追加手順](https://developer.apple.com/jp/help/app-store-connect/test-a-beta-version/add-internal-testers/)・[CodemagicのiOSビルド手順](https://docs.codemagic.io/yaml-quick-start/building-a-native-ios-app/)

## 実機で確認する項目

1. タスクを2件追加し、一方に「重要」と1分後の作業開始時刻を設定する。
2. 通知を許可し、画面を閉じて通知を待つ。通知をタップして、該当する1件の詳細と完了条件を確認する。
3. 「今すぐ始める」「完了にする」の状態を確認し、完了済みタスクに以後の通知が届かないことを確かめる。
4. Tailscaleを有効にして認証し、「今日の予定」の時刻・終日予定をWeb版と照合する。ホーム画面に小・中のウィジェットを追加し、予定表示、タップ、翌日への切り替わりを確かめる。

今回追加したWatch版は、Windowsでソースと設定を検査しました。Apple SDKでのビルド、Apple署名、TestFlight配信とペアリングした実機での確認が必要です。

