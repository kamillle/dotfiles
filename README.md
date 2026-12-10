# How to setup

```sh
cd ~
git clone git@github.com:kamillle/dotfiles.git
cd dotfiles
./bin/setup.sh
```

- `Brewfile` を使ってパッケージを一括管理し、`./bin/setup.sh` で Homebrew / `mas` / CLI / [Mozkey](https://github.com/koyasi777/mozkey) / macOS 設定 / dotfiles シンボリックリンクを並列セットアップします。
- 主なオプション:
  - `./bin/setup.sh --yes` : 最初の確認プロンプトをスキップ
  - `./bin/setup.sh --dry-run` : 実環境を変更せず実行内容のみ確認
- macOS の各種操作設定（Keyboard / Trackpad / Dock / Finder）のみを単体で再適用する場合:
  - `./bin/macos.sh`（`--dry-run` / `--no-restart` 対応）
