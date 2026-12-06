# MusicDeck Lite OSS

![MusicDeck Lite OSS](MusicDeck.jpeg)

iPhone を Mac の音楽リモコンとして使うアプリです。Apple Music と Spotify の再生・停止、選曲、シーク、音量調整、曲情報とアートワークの表示に対応します。Mac のアプリ起動枠を8つ設定でき、前面ウィンドウを全画面・最小化・左右半分に切り替えられます。

公式サイト: https://884shuta.com/musicdeck/

## ビルドと接続

Xcode 27.2 で確認しています。アプリターゲットの設定は macOS 15.6 以降、iOS 26.0 以降です。Xcode 以外にインストールするパッケージはありません。

1. Mac で `MusicDeckHost/MusicDeckHost.xcodeproj` を開き、`MusicDeckHost` スキームを `My Mac` で実行します。メニューバーの MusicDeck Lite OSS から「接続設定を開く」を選びます。
2. `MusicDeckLite for iPhone/MusicDeckLite for iPhone.xcodeproj` を開き、`MusicDeckLite for iPhone` スキームを iPhone で実行します。実機では Xcode の **Signing & Capabilities** で自分の Team を選びます。必要なら iPhone アプリの Bundle Identifier を変更してください。
3. iPhone で Mac の QR を読み取ります。iPhone に表示された6桁のコードを Mac の接続設定に入力し、接続を許可します。
4. ウィンドウを操作する場合は Mac でアクセシビリティを許可します。再生操作には対象プレーヤーのオートメーションを許可します。接続方法に応じてローカルネットワークや Bluetooth の許可も必要です。

Mac と iPhone を同じネットワークにつなぐと、既定の TCP ポート `17651` を使えます。Bluetooth LE と Multipeer Connectivity による近距離接続にも対応します。接続 QR には通信鍵が含まれるため、ペアリングする端末で直接読み取ってください。同じ Mac で以前の配布版を使っていた場合は、OSS 版同士でペアリングしてください。

### コマンドライン

フォルダ直下で実行します。シミュレータ名は手元の端末に合わせてください。

```sh
xcodebuild -project MusicDeckHost/MusicDeckHost.xcodeproj \
  -scheme MusicDeckHost -destination 'platform=macOS' \
  -only-testing:MusicDeckHostTests test

xcodebuild -project 'MusicDeckLite for iPhone/MusicDeckLite for iPhone.xcodeproj' \
  -scheme 'MusicDeckLite for iPhone' \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  '-only-testing:MusicDeckLite for iPhoneTests' test
```

## Lite 版の範囲

Mac ホストは接続とペアリング、再生・ウィンドウ操作、8枠の編集と同期を担当します。MusicDeck Remote の自由配置・共有用レイアウト、カレンダーやリマインダーのダッシュボード、アクティビティ通知、画面輝度変更、任意のショートカット実行、Windows 補助ツールを外しました。アプリ起動操作は Mac 側で登録した枠に限定しています。

両アプリから既存配布版の自動更新・必須更新と配布サイトへのリンクを外しました。ソースを更新した場合は Xcode で再ビルドしてください。

## プライバシー

ペアリング情報と設定は各端末に保存します。Mac では最後にペアリングした端末を保持し、iPhone 側では設定から保存済み接続先を消去できます。再生情報や操作はペアリングした端末間でやり取りし、Spotify のアートワーク取得時は Mac が Spotify の提供する画像 URL にアクセスします。

## 公開前の確認

- ライセンスは MIT を仮採用し、著作権者は既存プロジェクトの公開名に合わせて `884shuta` と記載しています。公開時に権利者表記と、引き継いだアイコン等の再配布条件を確定してください。
- Bundle Identifier は暫定で `org.musicdecklite.oss.host` と `org.musicdecklite.oss.ios` です。配布時の署名・公証・アプリ配布先は、配布方法を決める際に設定します。
- 互換性の確認対象はこのフォルダの Mac 版と iPhone 版です。既存の App Store 版との組み合わせ、iPhone 側に残っている Windows 接続経路、配布済みアプリからの設定移行は検証対象外です。
