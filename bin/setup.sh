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

job_macos_and_dirs() {
  run_cmd mkdir -p "${HOME}/.config" "${HOME}/.config/mise" "${HOME}/.bundle" "${HOME}/ghq" || return 1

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
    "config/mise/config.toml:${HOME}/.config/mise/config.toml"
    "config/bundler:${HOME}/.bundle/config"
    "config/.vimrc:${HOME}/.vimrc"
    "config/.ideavimrc:${HOME}/.ideavimrc"
    "config/.asdfrc:${HOME}/.asdfrc"
    "config/.default-python-packages:${HOME}/.default-python-packages"
    "config/.default-npm-packages:${HOME}/.default-npm-packages"
  )

  local entry src_rel src dest
  for entry in "${symlinks[@]}"; do
    src_rel="${entry%%:*}"
    dest="${entry#*:}"
    src="${DOTFILES_DIR}/${src_rel}"

    if [[ ! -e "$src" ]]; then
      warn "Symlink source missing: ${src}"
      FINALIZE_FAILED=true
      continue
    fi

    run_cmd mkdir -p "$(dirname "$dest")" || { FINALIZE_FAILED=true; continue; }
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
