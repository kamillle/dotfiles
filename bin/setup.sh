#!/usr/bin/env bash
set -uo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOG_DIR="$(mktemp -d)"
SUDO_KEEPALIVE_PID=""
AUTO_YES=false
DRY_RUN=false
FINALIZE_FAILED=false

JOB_PIDS=()
JOB_NAMES=()
JOB_LOGS=()
JOB_CODES=()

usage() {
  cat <<'EOF'
Usage: setup.sh [OPTIONS]

Options:
  -y, --yes      Skip initial confirmation prompt
  -n, --dry-run  Print commands without executing system changes
  -h, --help     Show this help message
EOF
}

log() {
  printf '[setup] %s\n' "$*"
}

warn() {
  printf '[setup] WARN: %s\n' "$*" >&2
}

err() {
  printf '[setup] ERROR: %s\n' "$*" >&2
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

cleanup() {
  if [[ -n "$SUDO_KEEPALIVE_PID" ]] && kill -0 "$SUDO_KEEPALIVE_PID" 2>/dev/null; then
    kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
    wait "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
  fi
  if [[ -n "$LOG_DIR" && -d "$LOG_DIR" ]]; then
    rm -rf "$LOG_DIR"
  fi
}
trap cleanup EXIT INT TERM

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -y|--yes)
        AUTO_YES=true
        ;;
      -n|--dry-run)
        DRY_RUN=true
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

detect_brew_bin() {
  if [[ -x /opt/homebrew/bin/brew ]]; then
    printf '%s\n' "/opt/homebrew/bin/brew"
  elif [[ -x /usr/local/bin/brew ]]; then
    printf '%s\n' "/usr/local/bin/brew"
  elif command -v brew >/dev/null 2>&1; then
    command -v brew
  fi
}

ensure_zprofile_brew() {
  local brew_bin="$1"
  local zprofile="${HOME}/.zprofile"
  local shellenv_line="eval \"\$(${brew_bin} shellenv)\""

  if [[ "$DRY_RUN" == true ]]; then
    log "[dry-run] Ensure '${shellenv_line}' is present in ${zprofile}"
    return 0
  fi

  touch "$zprofile"
  if ! grep -Fq "${brew_bin} shellenv" "$zprofile"; then
    printf '%s\n' "$shellenv_line" >> "$zprofile"
  fi
}

# ==============================================================================
# Phase 1: Bootstrap & Auth (Serial / Interactive)
# ==============================================================================
phase1_bootstrap() {
  log "=== Phase 1: Bootstrap & Auth ==="

  if [[ "$AUTO_YES" != true ]]; then
    printf 'start dev setup? (y/N): '
    read -r yn
    case "$yn" in
      [yY]*) ;;
      *)
        echo "abort."
        exit 0
        ;;
    esac
  fi

  if [[ "$DRY_RUN" == true ]]; then
    log "[dry-run] sudo -v (and start background sudo keep-alive)"
  else
    if ! sudo -v; then
      err "Failed to obtain sudo credentials."
      exit 1
    fi
    (
      while true; do
        sudo -n true
        sleep 60
        kill -0 "$$" 2>/dev/null || exit 0
      done
    ) >/dev/null 2>&1 &
    SUDO_KEEPALIVE_PID=$!
  fi

  local brew_bin
  brew_bin="$(detect_brew_bin)"

  if [[ -z "$brew_bin" ]]; then
    log "Homebrew not found. Installing Homebrew..."
    if [[ "$DRY_RUN" == true ]]; then
      log '[dry-run] /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'
      ensure_zprofile_brew "/opt/homebrew/bin/brew"
    else
      if ! /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"; then
        err "Homebrew installation failed."
        exit 1
      fi
      brew_bin="$(detect_brew_bin)"
      if [[ -z "$brew_bin" ]]; then
        err "Homebrew binary not found after installation."
        exit 1
      fi
      eval "$("$brew_bin" shellenv)"
      ensure_zprofile_brew "$brew_bin"
    fi
  else
    log "Homebrew found: ${brew_bin}"
    if [[ "$DRY_RUN" != true ]]; then
      eval "$("$brew_bin" shellenv)"
    fi
    ensure_zprofile_brew "$brew_bin"
  fi

  if ! command -v mas >/dev/null 2>&1; then
    log "Installing mas before parallel phase..."
    if ! run_cmd brew install mas; then
      err "Failed to install mas."
      exit 1
    fi
  fi
}

# ==============================================================================
# Phase 2: Parallel Install
# ==============================================================================
start_job() {
  local label="$1"
  shift
  local log_file="${LOG_DIR}/${label}.log"

  log "Starting job: ${label}"
  ( "$@" ) >"$log_file" 2>&1 &
  local pid=$!

  JOB_PIDS+=("$pid")
  JOB_NAMES+=("$label")
  JOB_LOGS+=("$log_file")
}

wait_jobs() {
  local i pid code
  for ((i = 0; i < ${#JOB_PIDS[@]}; i++)); do
    pid="${JOB_PIDS[$i]}"
    wait "$pid"
    code=$?
    JOB_CODES+=("$code")
  done
}

job_brew_bundle() {
  if [[ "$DRY_RUN" == true ]]; then
    printf '[dry-run] HOMEBREW_CASK_OPTS="--appdir=/Applications" brew bundle --file="%s/Brewfile"\n' "$DOTFILES_DIR"
    return 0
  fi
  HOMEBREW_CASK_OPTS="--appdir=/Applications" brew bundle --file="$DOTFILES_DIR/Brewfile"
}

job_xcode_mas() {
  if [[ "$DRY_RUN" == true ]]; then
    printf '[dry-run] Check mas list for 497799835 (Xcode) and run: mas install 497799835\n'
    return 0
  fi
  if mas list 2>/dev/null | grep -Eq '^497799835([[:space:]]|$)'; then
    printf 'Xcode (497799835) is already installed.\n'
    return 0
  fi
  mas install 497799835
}

job_antigravity_cli() {
  if [[ "$DRY_RUN" == true ]]; then
    printf '[dry-run] curl -fsSL https://antigravity.google/cli/install.sh | bash\n'
    return 0
  fi
  curl -fsSL https://antigravity.google/cli/install.sh | bash
}

job_mozkey() {
  local api_url="https://api.github.com/repos/koyasi777/mozkey/releases/latest"

  if [[ "$DRY_RUN" == true ]]; then
    printf '[dry-run] Fetch latest macOS universal .pkg from %s, verify SHA-256, and run: sudo installer -pkg <Mozkey.pkg> -target /\n' "$api_url"
    return 0
  fi

  local tmp_dir
  tmp_dir="$(mktemp -d)"
  local json_file="${tmp_dir}/release.json"

  if ! curl -fsSL "$api_url" -o "$json_file"; then
    printf 'Failed to fetch Mozkey latest release metadata from %s\n' "$api_url" >&2
    rm -rf "$tmp_dir"
    return 1
  fi

  local parsed
  if ! parsed="$(/usr/bin/osascript -l JavaScript - "$json_file" <<'JXA'
ObjC.import("Foundation");
ObjC.import("stdlib");
function run(argv) {
  var data = $.NSData.dataWithContentsOfFile(argv[0]);
  var str = ObjC.unwrap($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding));
  var rel = JSON.parse(str);
  var tag = (rel.tag_name || "").replace(/^v/, "");
  var pkgAsset = null;
  var sumsAsset = null;
  var assets = rel.assets || [];
  for (var i = 0; i < assets.length; i++) {
    var a = assets[i];
    if (a.name && /_macos_universal\.pkg$/.test(a.name)) pkgAsset = a;
    if (a.name === "SHA256SUMS.txt") sumsAsset = a;
  }
  if (!tag || !pkgAsset || !pkgAsset.browser_download_url) $.exit(1);
  var digest = (pkgAsset.digest || "").replace(/^sha256:/, "");
  var sumsUrl = sumsAsset ? (sumsAsset.browser_download_url || "") : "";
  return [tag, pkgAsset.name, pkgAsset.browser_download_url, digest, sumsUrl].join("\n");
}
JXA
  )"; then
    printf 'Failed to locate macOS universal .pkg asset in Mozkey latest release.\n' >&2
    rm -rf "$tmp_dir"
    return 1
  fi

  local version pkg_name pkg_url expected_sha256 sums_url
  version="$(printf '%s\n' "$parsed" | sed -n '1p')"
  pkg_name="$(printf '%s\n' "$parsed" | sed -n '2p')"
  pkg_url="$(printf '%s\n' "$parsed" | sed -n '3p')"
  expected_sha256="$(printf '%s\n' "$parsed" | sed -n '4p')"
  sums_url="$(printf '%s\n' "$parsed" | sed -n '5p')"

  # Mozkey PKG internal version maps X.Y.Z -> (100 + X).Y.Z (e.g. 1.3.0 -> 101.3.0)
  local major rest internal_ver
  major="${version%%.*}"
  rest="${version#*.}"
  internal_ver="$((100 + major)).${rest}"

  local pkg_id installed_ver
  for pkg_id in $(pkgutil --pkgs 2>/dev/null | grep -iE 'mozkey' || true); do
    installed_ver="$(pkgutil --pkg-info "$pkg_id" 2>/dev/null | awk '/^version:/ {print $2}')"
    if [[ "$installed_ver" == "$version" || "$installed_ver" == "$internal_ver" ]]; then
      printf 'Mozkey v%s (%s: %s) is already installed.\n' "$version" "$pkg_id" "$installed_ver"
      rm -rf "$tmp_dir"
      return 0
    fi
  done

  for plist in "/Library/Input Methods/Mozkey.app/Contents/Info.plist"; do
    if [[ -f "$plist" ]]; then
      installed_ver="$(defaults read "${plist%.plist}" CFBundleShortVersionString 2>/dev/null || true)"
      if [[ "$installed_ver" == "$version" || "$installed_ver" == "$internal_ver" ]]; then
        printf 'Mozkey v%s is already installed at %s.\n' "$version" "$(dirname "$(dirname "$plist")")"
        rm -rf "$tmp_dir"
        return 0
      fi
    fi
  done

  local pkg_file="${tmp_dir}/${pkg_name}"
  printf 'Downloading %s...\n' "$pkg_url"
  if ! curl -fL --retry 3 "$pkg_url" -o "$pkg_file"; then
    printf 'Failed to download %s\n' "$pkg_url" >&2
    rm -rf "$tmp_dir"
    return 1
  fi

  if [[ -z "$expected_sha256" && -n "$sums_url" ]]; then
    local sums_file="${tmp_dir}/SHA256SUMS.txt"
    if curl -fsSL "$sums_url" -o "$sums_file"; then
      expected_sha256="$(awk -v fn="$pkg_name" '$2 == fn || $2 == ("*" fn) {print $1; exit}' "$sums_file")"
    fi
  fi

  if [[ -z "$expected_sha256" ]]; then
    printf 'Refusing to install unsigned Mozkey PKG without a verifiable SHA-256 checksum.\n' >&2
    rm -rf "$tmp_dir"
    return 1
  fi

  local actual_sha256
  actual_sha256="$(shasum -a 256 "$pkg_file" | awk '{print $1}')"
  if [[ "$actual_sha256" != "$expected_sha256" ]]; then
    printf 'SHA-256 mismatch for %s: expected %s, got %s\n' "$pkg_name" "$expected_sha256" "$actual_sha256" >&2
    rm -rf "$tmp_dir"
    return 1
  fi

  printf 'SHA-256 verified (%s). Installing %s...\n' "$actual_sha256" "$pkg_name"
  if ! sudo installer -pkg "$pkg_file" -target /; then
    printf 'Failed to install %s via sudo installer.\n' "$pkg_name" >&2
    rm -rf "$tmp_dir"
    return 1
  fi

  rm -rf "$tmp_dir"
  printf 'Mozkey v%s installed. Log out and back in, then add "ひらがな（Mozkey）" in System Settings > Keyboard > Input Sources.\n' "$version"
}

job_macos_and_dirs() {
  run_cmd mkdir -p "${HOME}/.config" "${HOME}/.config/mise/conf.d" "${HOME}/.bundle" "${HOME}/ghq" || return 1

  if [[ "$DRY_RUN" == true ]]; then
    "$DOTFILES_DIR/bin/macos.sh" --dry-run
  else
    "$DOTFILES_DIR/bin/macos.sh"
  fi
}

phase2_parallel_install() {
  log "=== Phase 2: Parallel Install ==="

  start_job "brew-bundle" job_brew_bundle
  start_job "xcode-mas" job_xcode_mas
  start_job "antigravity-cli" job_antigravity_cli
  start_job "mozkey" job_mozkey
  start_job "macos-and-dirs" job_macos_and_dirs

  wait_jobs
}

# ==============================================================================
# Phase 3: Symlinks & Finalize (Serial / Idempotent)
# ==============================================================================
setup_symlinks() {
  local symlinks=(
    "config/.gitconfig:${HOME}/.gitconfig"
    "config/.gitignore_global:${HOME}/.gitignore_global"
    "config/.zshrc:${HOME}/.zshrc"
    "config/.tmux.conf:${HOME}/.tmux.conf"
    "karabiner:${HOME}/.config/karabiner"
    "config/mise/config.toml:${HOME}/.config/mise/conf.d/dotfiles.toml"
    "config/bundler:${HOME}/.bundle/config"
    "config/.vimrc:${HOME}/.vimrc"
    "config/.ideavimrc:${HOME}/.ideavimrc"
    "config/.asdfrc:${HOME}/.asdfrc"
    "config/.default-python-packages:${HOME}/.default-python-packages"
    "config/.default-npm-packages:${HOME}/.default-npm-packages"
  )

  local entry src_rel src dest backup_path ts
  ts="$(date +%Y%m%d%H%M%S)"
  for entry in "${symlinks[@]}"; do
    src_rel="${entry%%:*}"
    dest="${entry#*:}"
    src="${DOTFILES_DIR}/${src_rel}"

    if [[ ! -e "$src" ]]; then
      warn "Symlink source missing: ${src}"
      FINALIZE_FAILED=true
      continue
    fi

    if [[ -L "$dest" && "$(readlink "$dest")" == "$src" ]]; then
      log "Symlink already up to date: ${dest} -> ${src}"
      continue
    fi

    run_cmd mkdir -p "$(dirname "$dest")" || { FINALIZE_FAILED=true; continue; }

    if [[ -e "$dest" && ! -L "$dest" ]]; then
      backup_path="${dest}.bak.${ts}"
      log "Backing up existing path: ${dest} -> ${backup_path}"
      run_cmd mv "$dest" "$backup_path" || { FINALIZE_FAILED=true; continue; }
    fi

    run_cmd ln -snfv "$src" "$dest" || { FINALIZE_FAILED=true; continue; }
  done
}

setup_login_shell() {
  local zsh_prefix zsh_path login_shell

  if [[ "$DRY_RUN" == true ]]; then
    zsh_prefix="$(brew --prefix zsh 2>/dev/null || echo '/opt/homebrew/opt/zsh')"
    zsh_path="${zsh_prefix}/bin/zsh"
    log "[dry-run] Ensure ${zsh_path} is listed in /etc/shells and set as login shell via chsh -s"
    return 0
  fi

  zsh_prefix="$(brew --prefix zsh 2>/dev/null || true)"
  zsh_path="${zsh_prefix}/bin/zsh"
  if [[ -z "$zsh_prefix" || ! -x "$zsh_path" ]]; then
    err "Homebrew zsh not found at ${zsh_path}"
    FINALIZE_FAILED=true
    return 1
  fi

  if ! grep -Fxq "$zsh_path" /etc/shells; then
    if ! printf '%s\n' "$zsh_path" | sudo tee -a /etc/shells >/dev/null; then
      err "Failed to add ${zsh_path} to /etc/shells"
      FINALIZE_FAILED=true
      return 1
    fi
  fi

  login_shell="$(dscl . -read "/Users/$(id -un)" UserShell 2>/dev/null || true)"
  if [[ "$login_shell" != "UserShell: $zsh_path" ]]; then
    if ! chsh -s "$zsh_path"; then
      err "Failed to change login shell to ${zsh_path}"
      FINALIZE_FAILED=true
      return 1
    fi
  fi
}

reload_tmux() {
  if command -v tmux >/dev/null 2>&1 && tmux list-sessions >/dev/null 2>&1; then
    run_cmd tmux source-file "${HOME}/.tmux.conf" || warn "Failed to reload tmux config"
  else
    log "tmux server is not running; skipping tmux source-file"
  fi
}

print_summary() {
  local i code
  local failed_indices=()

  log "=== Setup Summary ==="
  for ((i = 0; i < ${#JOB_NAMES[@]}; i++)); do
    code="${JOB_CODES[$i]}"
    if [[ "$code" -eq 0 ]]; then
      printf '  ✔ OK     %s\n' "${JOB_NAMES[$i]}"
      if [[ "$DRY_RUN" == true && -s "${JOB_LOGS[$i]}" ]]; then
        sed 's/^/           /' "${JOB_LOGS[$i]}"
      fi
    else
      printf '  ✖ FAILED %s (exit %d)\n' "${JOB_NAMES[$i]}" "$code"
      failed_indices+=("$i")
    fi
  done

  if [[ ${#failed_indices[@]} -gt 0 ]]; then
    printf '\n' >&2
    for i in "${failed_indices[@]}"; do
      printf '--- Failed Job Log: %s ---\n' "${JOB_NAMES[$i]}" >&2
      cat "${JOB_LOGS[$i]}" >&2
      printf '--- End Log: %s ---\n\n' "${JOB_NAMES[$i]}" >&2
    done
    return 1
  fi

  if [[ "$FINALIZE_FAILED" == true ]]; then
    return 1
  fi

  return 0
}

phase3_finalize() {
  log "=== Phase 3: Symlinks & Finalize ==="
  setup_symlinks
  setup_login_shell
  reload_tmux

  if ! print_summary; then
    err "Setup completed with errors."
    exit 1
  fi
  log "Setup completed successfully."
}

main() {
  parse_args "$@"
  phase1_bootstrap
  phase2_parallel_install
  phase3_finalize
}

main "$@"
