#!/bin/sh

printf 'start dev setup? (y/N): '
read -r yn
case "$yn" in
  [yY]*)
    ;;
  *)
    echo "abort." ; exit
    ;;
esac

if ! command -v brew > /dev/null 2>&1; then
  echo "======= Install Homebrew ======="
  
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> ${HOME}/.zprofile
  eval "$(/opt/homebrew/bin/brew shellenv)"

  echo "======= End ======"
fi

# install git
if brew list | grep git > /dev/null; then
  echo "====== Install git ======="

  brew install git

  echo "====== End ======"
fi

echo "====== Setup git ======"

ln -snfv ${HOME}/dotfiles/config/.gitconfig ${HOME}/
ln -snfv ${HOME}/dotfiles/config/.gitignore_global ${HOME}/

echo "======= End ======"


echo "====== Install Applications ======"

brew install mas # App StoreのアプリをCLIでダウンロードできるようにする
# Xcode
mas install 497799835
# Skitch
mas install 425955336
# LINE
mas install 539883307
# BetterSnapTool
mas install 417375580
# Spark mail
mas install 1176895641

brew install MonitorControl

# brew cask でのinstallでは ~/Applications にインストールを行ってしまうため
# /Applications にインストールするようにPATHを変更する
export HOMEBREW_CASK_OPTS="--appdir=/Applications"

brew install --cask google-chrome
brew install --cask google-japanese-ime
brew install --cask visual-studio-code
brew install --cask discord
brew install --cask keyboardcleantool
brew install --cask slack
brew install --cask appcleaner
brew install --cask iterm2
brew install --cask karabiner-elements
brew install --cask skitch
brew install --cask postman
brew install --cask notion
brew install --cask 1password
brew install --cask alt-tab
brew install --cask cursor
brew install --cask antigravity
brew install --cask raycast
brew install --cask chatgpt
brew install --cask aqua-voice
brew install --cask figma
brew install --cask notion-calendar
brew install --cask rex-app
brew install --cask capsomnia

# mysql GUI for mojave
brew install --cask homebrew/cask-versions/sequel-pro-nightly
# dockerは brew, brew cask 両方必要
brew install docker --cask
brew install docker
echo "====== End ======"


echo "====== Setup zsh ======"
brew install zsh || exit 1
brew install zsh-completions
brew install zplug

zsh_prefix=$(brew --prefix zsh) || exit 1
zsh_path="$zsh_prefix/bin/zsh"
if [ ! -x "$zsh_path" ]; then
  printf 'zsh が見つかりません (%s)\n' "$zsh_path" >&2
  exit 1
fi

if ! grep -Fxq "$zsh_path" /etc/shells; then
  printf '%s\n' "$zsh_path" | sudo tee -a /etc/shells > /dev/null || exit 1
fi

login_shell=$(dscl . -read "/Users/$(id -un)" UserShell 2>/dev/null)
if [ "$login_shell" != "UserShell: $zsh_path" ]; then
  if ! chsh -s "$zsh_path"; then
    printf '%s\n' 'ログインシェルを変更できませんでした。macOS のログインパスワードを確認して、セットアップを再実行してください。' >&2
    exit 1
  fi
fi

ln -snfv "${HOME}/dotfiles/config/.zshrc" "${HOME}/" || exit 1
echo "====== End ======"

echo "====== Setup tmux ======"
brew install tmux
brew install reattach-to-user-namespace

ln -snfv ${HOME}/dotfiles/config/.tmux.conf ${HOME}/

tmux source ${HOME}/.tmux.conf
echo "====== End ======"

echo "====== Setup karabiner ======"
mkdir ${HOME}/.config
ln -snfv ${HOME}/dotfiles/karabiner ${HOME}/.config/
echo "====== End ======"

echo "====== Setup dev tools ======"
brew install --cask google-cloud-sdk
brew install awscli
brew install htop
brew install trash
brew install gnu-sed
brew install github/gh/gh
brew install fzf
brew install --cask tailscale-app

mkdir -p ${HOME}/.bundle
ln -snfv ${HOME}/dotfiles/config/bundler ${HOME}/.bundle/config


brew install ghq
# ghq default root path
mkdir ${HOME}/ghq

ln -snfv ${HOME}/dotfiles/config/.vimrc ${HOME}/
ln -snfv ${HOME}/dotfiles/config/.ideavimrc ${HOME}/


brew install asdf
asdf plugin add python
asdf plugin add nodejs https://github.com/asdf-vm/asdf-nodejs.git
asdf plugin add terraform
ln -snfv ${HOME}/dotfiles/config/.asdfrc ${HOME}/
ln -snfv ${HOME}/dotfiles/config/.default-python-packages ${HOME}/
ln -snfv ${HOME}/dotfiles/config/.default-npm-packages ${HOME}/


brew install uv
brew install codex
curl -fsSL https://claude.ai/install.sh | bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
curl -fsSL https://bun.sh/install | bash
curl -fsSL https://get.pnpm.io/install.sh | sh -
echo "====== End ======"

# macのキー長押し＝アクセント候補（文字バリエーション）表示を使わない
defaults write -g ApplePressAndHoldEnabled -bool false
