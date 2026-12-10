#!/usr/bin/env bash
set -uo pipefail

DRY_RUN=false
NO_RESTART=false

usage() {
  cat <<'EOF'
Usage: macos.sh [OPTIONS]

Apply macOS defaults (Keyboard, Trackpad/Mouse, Dock, Finder) idempotently.

Options:
  -n, --dry-run     Print commands without executing system changes
      --no-restart  Skip activateSettings and Dock/Finder/SystemUIServer restart
  -h, --help        Show this help message
EOF
}

log() {
  printf '[macos] %s\n' "$*"
}

err() {
  printf '[macos] ERROR: %s\n' "$*" >&2
}

run_cmd() {
  if [[ "$DRY_RUN" == true ]]; then
    printf '[dry-run]'
    printf ' %q' "$@"
    printf '\n'
    return 0
  fi
  "$@"
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -n|--dry-run)
        DRY_RUN=true
        ;;
      --no-restart)
        NO_RESTART=true
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        err "Unknown option: $1"
        usage >&2
        exit 1
        ;;
    esac
    shift
  done
}

quit_system_settings() {
  if [[ "$DRY_RUN" == true ]]; then
    log "[dry-run] osascript -e 'tell application \"System Settings\" to quit'"
    return 0
  fi
  osascript -e 'tell application "System Settings" to quit' 2>/dev/null || true
}

configure_keyboard() {
  log "Configuring Keyboard defaults..."

  # キー長押し時のアクセント候補表示を無効化し、キーリピートを有効化する
  run_cmd defaults write -g ApplePressAndHoldEnabled -bool false

  # キーリピート速度・リピート開始までの認識時間（最速クラス・実測値）
  run_cmd defaults write -g KeyRepeat -int 2
  run_cmd defaults write -g InitialKeyRepeat -int 15

  # フルキーボードアクセス（Tab キーで全 UI コントロール間をフォーカス移動）
  run_cmd defaults write -g AppleKeyboardUIMode -int 2

  # コーディング時に意図しない変換を防ぐため各種自動補正を無効化
  run_cmd defaults write -g NSAutomaticCapitalizationEnabled -bool false
  run_cmd defaults write -g NSAutomaticPeriodSubstitutionEnabled -bool false
  run_cmd defaults write -g NSAutomaticQuoteSubstitutionEnabled -bool false
  run_cmd defaults write -g NSAutomaticDashSubstitutionEnabled -bool false
  run_cmd defaults write -g NSAutomaticSpellingCorrectionEnabled -bool false

  # F1〜F12 キーを標準のファンクションキーとして使用したい場合は以下を有効化
  # run_cmd defaults write -g com.apple.keyboard.fnState -bool true
}

configure_trackpad_and_mouse() {
  log "Configuring Trackpad & Mouse defaults..."

  # トラックパッド・マウスのカーソル移動速度（実測値 3.0）
  run_cmd defaults write -g com.apple.trackpad.scaling -float 3.0
  run_cmd defaults write -g com.apple.mouse.scaling -float 3.0

  # ナチュラルスクロールを有効化（実測値 true）
  run_cmd defaults write -g com.apple.swipescrolldirection -bool true

  # クリック圧を「弱い」に設定（実測値 0）
  run_cmd defaults write com.apple.AppleMultitouchTrackpad FirstClickThreshold -int 0
  run_cmd defaults write com.apple.AppleMultitouchTrackpad SecondClickThreshold -int 0

  # 2本指での副ボタンクリック（右クリック）を有効化（内蔵 / Bluetooth 両対応）
  run_cmd defaults write com.apple.AppleMultitouchTrackpad TrackpadRightClick -bool true
  run_cmd defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadRightClick -bool true
  run_cmd defaults -currentHost write -g com.apple.trackpad.enableSecondaryClick -bool true

  # タップでクリック（現在値: 無効 / false・0。有効にする場合は true / 1 に変更）
  run_cmd defaults write com.apple.AppleMultitouchTrackpad Clicking -bool false
  run_cmd defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking -bool false
  run_cmd defaults -currentHost write -g com.apple.trackpad.tapBehavior -int 0

  # 3本指ドラッグ（現在値: 無効 / false。有効にする場合は true に変更）
  run_cmd defaults write com.apple.AppleMultitouchTrackpad TrackpadThreeFingerDrag -bool false
  run_cmd defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadThreeFingerDrag -bool false
}

configure_dock() {
  log "Configuring Dock defaults..."

  # Dock を自動的に隠す（実測値 true）
  run_cmd defaults write com.apple.dock autohide -bool true
  # Dock 表示までの遅延を 0 秒にする
  run_cmd defaults write com.apple.dock autohide-delay -float 0
  # Dock の開閉アニメーションを高速化する
  run_cmd defaults write com.apple.dock autohide-time-modifier -float 0.3
  # Dock アイコンサイズ（実測値 41）
  run_cmd defaults write com.apple.dock tilesize -int 41
  # ウィンドウ最小化エフェクト（実測値 scale）
  run_cmd defaults write com.apple.dock mineffect -string "scale"
  # 最近使ったアプリを Dock に表示しない
  run_cmd defaults write com.apple.dock show-recents -bool false
}

configure_finder_and_desktop() {
  log "Configuring Finder & Desktop defaults..."

  # すべてのファイル拡張子を常に表示する
  run_cmd defaults write -g AppleShowAllExtensions -bool true
  # 隠しファイルを常に表示する
  run_cmd defaults write com.apple.finder AppleShowAllFiles -bool true
  # パスバー・ステータスバーを表示する
  run_cmd defaults write com.apple.finder ShowPathbar -bool true
  run_cmd defaults write com.apple.finder ShowStatusBar -bool true
  # デフォルトの表示形式をリスト表示にする（実測値 Nlsv）
  run_cmd defaults write com.apple.finder FXPreferredViewStyle -string "Nlsv"
  # 拡張子変更時の警告を無効化する
  run_cmd defaults write com.apple.finder FXEnableExtensionChangeWarning -bool false
  # 名前順ソート時にフォルダを先頭に表示する
  run_cmd defaults write com.apple.finder _FXSortFoldersFirst -bool true
  # 検索時は現在のフォルダ内をデフォルトの検索範囲にする
  run_cmd defaults write com.apple.finder FXDefaultSearchScope -string "SCcf"

  # ネットワークドライブおよび USB ストレージ上に .DS_Store を作成しない
  run_cmd defaults write com.apple.desktopservices DSDontWriteNetworkStores -bool true
  run_cmd defaults write com.apple.desktopservices DSDontWriteUSBStores -bool true
}

apply_changes() {
  if [[ "$NO_RESTART" == true ]]; then
    log "Skipping settings activation and UI restart (--no-restart)."
    return 0
  fi

  local activate_bin="/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings"
  if [[ -x "$activate_bin" ]]; then
    run_cmd "$activate_bin" -u
  fi

  local app
  for app in "Dock" "Finder" "SystemUIServer"; do
    if [[ "$DRY_RUN" == true ]]; then
      log "[dry-run] killall ${app}"
    else
      killall "$app" >/dev/null 2>&1 || true
    fi
  done
}

main() {
  parse_args "$@"
  quit_system_settings
  configure_keyboard
  configure_trackpad_and_mouse
  configure_dock
  configure_finder_and_desktop
  apply_changes
  log "macOS defaults configuration completed."
}

main "$@"
