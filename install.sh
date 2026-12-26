#!/usr/bin/env bash
# Bootstrap and sync Omarchy dotfiles, apps, and defaults.
# Idempotent and safe to re-run on an already-configured machine.
set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_DIR="$HOME/.dotfiles-backups/$(date +%Y%m%d-%H%M%S)"

DO_PACKAGES=true
DO_LINKS=true
DO_DEFAULTS=true
SKIP_TAILSCALE_AUTH=false
DRY_RUN=false

usage() {
  cat <<'EOF'
Usage: ./install.sh [options]

Options:
  --links-only           Only symlink dotfiles and reload configs (skip package installs and defaults)
  --packages-only        Only install packages/apps (skip symlinking and defaults)
  --skip-tailscale-auth  Install Tailscale and enable tailscaled, but skip interactive `tailscale up`
  --dry-run              Print planned actions without making changes
  -h, --help             Show this help message
EOF
}

while (( $# > 0 )); do
  case "$1" in
    --links-only)
      DO_PACKAGES=false
      DO_DEFAULTS=false
      shift
      ;;
    --packages-only)
      DO_LINKS=false
      DO_DEFAULTS=false
      shift
      ;;
    --skip-tailscale-auth)
      SKIP_TAILSCALE_AUTH=true
      shift
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '  \033[1;32m[ok]\033[0m %s\n' "$*"; }
info() { printf '  \033[1;33m[..]\033[0m %s\n' "$*"; }
warn() { printf '  \033[1;31m[!]\033[0m %s\n' "$*" >&2; }

run() {
  if [[ $DRY_RUN == true ]]; then
    printf '  [dry-run] %s\n' "$*"
  else
    "$@"
  fi
}

has_cmd() { command -v "$1" >/dev/null 2>&1; }
has_pkg() { pacman -Qq "$1" >/dev/null 2>&1; }

is_apple_proled_mac() {
  [[ -r /proc/device-tree/model ]] && grep -q "PROLED" /proc/device-tree/model 2>/dev/null
}

backup_path() {
  local target="$1"
  local rel="${target#"$HOME"/}"
  local dest="$BACKUP_DIR/$rel"
  if [[ $DRY_RUN == true ]]; then
    info "Would back up $target -> $dest"
    return
  fi
  mkdir -p "$(dirname "$dest")"
  mv "$target" "$dest"
  info "Backed up $target -> $dest"
}

# Safely symlink a file or directory from $DOTFILES_DIR into $HOME.
link_item() {
  local rel_src="$1"
  local dst="$2"
  local src="$DOTFILES_DIR/$rel_src"

  if [[ ! -e $src ]]; then
    warn "Missing source in repo: $src"
    return 1
  fi

  # Already linked to the right target
  if [[ -L $dst && "$(readlink "$dst")" == "$src" ]]; then
    ok "$dst (already linked)"
    return 0
  fi

  # Handle existing destination safely
  if [[ -L $dst ]]; then
    backup_path "$dst"
  elif [[ -f $dst && -f $src ]] && cmp -s "$src" "$dst"; then
    # Identical regular file: replace cleanly without cluttering backups
    run rm -f "$dst"
  elif [[ -e $dst ]]; then
    backup_path "$dst"
  fi

  run mkdir -p "$(dirname "$dst")"
  run ln -s "$src" "$dst"
  ok "Linked $dst -> $src"
}

# Copy a seed template only when the target does not exist yet (for files with runtime state).
seed_file() {
  local rel_src="$1"
  local dst="$2"
  local src="$DOTFILES_DIR/$rel_src"

  if [[ -e $dst ]]; then
    ok "$dst (exists, keeping local state)"
    return 0
  fi

  run mkdir -p "$(dirname "$dst")"
  run cp "$src" "$dst"
  ok "Seeded $dst from $rel_src"
}

install_packages() {
  log "Installing apps and services"

  if ! has_cmd omarchy; then
    warn "omarchy CLI not found on PATH; skipping Omarchy package installs."
    return 0
  fi

  # GitHub CLI (used by git credential helper)
  if has_pkg github-cli; then
    ok "github-cli (installed)"
  else
    info "Installing github-cli..."
    run omarchy pkg add github-cli
  fi

  # Ghostty terminal
  if has_pkg ghostty; then
    ok "ghostty (installed)"
  else
    info "Installing ghostty..."
    run omarchy install terminal ghostty
  fi

  # Zen Browser
  if has_pkg zen-browser-bin || has_cmd zen-browser; then
    ok "zen-browser (installed)"
  else
    info "Installing Zen Browser..."
    run omarchy install browser zen
  fi

  # Helix editor
  if has_pkg helix; then
    ok "helix (installed)"
  else
    info "Installing Helix editor..."
    run omarchy install editor helix
  fi

  # Tailscale
  if has_pkg tailscale; then
    ok "tailscale (installed)"
    if ! systemctl is-enabled tailscaled.service >/dev/null 2>&1; then
      info "Enabling tailscaled.service..."
      run sudo systemctl enable --now tailscaled.service
    fi
    if ! systemctl --user is-enabled omarchy-tailscale-receive.service >/dev/null 2>&1; then
      info "Enabling omarchy-tailscale-receive.service..."
      run systemctl --user enable --now omarchy-tailscale-receive.service || true
    fi
  else
    if [[ $SKIP_TAILSCALE_AUTH == true ]]; then
      info "Installing Tailscale (without interactive tailscale up)..."
      run omarchy pkg add tailscale
      run sudo systemctl enable --now tailscaled.service
      run sudo tailscale set --operator="$USER"
      run systemctl --user enable --now omarchy-tailscale-receive.service || true
      run omarchy plugin enable omarchy.tailscale || true
    else
      info "Installing Tailscale via Omarchy..."
      run omarchy install service tailscale
    fi
  fi

  # Little Arms (native Linux desktop client for Rex; also bundles Rex installer)
  if has_pkg little-arms; then
    ok "little-arms (installed)"
  else
    info "Installing little-arms..."
    run omarchy pkg add little-arms
  fi

  # Rex server
  if has_pkg rex || has_cmd rex; then
    ok "rex (installed)"
  else
    info "Installing Rex server package..."
    if [[ -x /usr/lib/little-arms/install-rex ]]; then
      run sudo /usr/lib/little-arms/install-rex
    else
      run sudo "$DOTFILES_DIR/scripts/install-rex.sh"
    fi
  fi

  # Ensure personal Rex server is installed/configured to start automatically
  if has_cmd rex; then
    if systemctl --user is-enabled rex.socket >/dev/null 2>&1 || rex server status >/dev/null 2>&1; then
      ok "rex server (configured/running)"
    else
      info "Configuring personal Rex server..."
      run rex server install
    fi
  fi
}

link_configs() {
  log "Linking configuration files"

  # Shell
  link_item "home/.bashrc" "$HOME/.bashrc"

  # Terminals
  link_item "config/ghostty/config" "$HOME/.config/ghostty/config"
  link_item "config/foot/foot.ini" "$HOME/.config/foot/foot.ini"

  # Editor & Git
  link_item "config/helix/config.toml" "$HOME/.config/helix/config.toml"
  link_item "config/helix/languages.toml" "$HOME/.config/helix/languages.toml"
  link_item "config/helix/runtime/queries/blood" "$HOME/.config/helix/runtime/queries/blood"
  link_item "config/git/config" "$HOME/.config/git/config"

  # Build custom Helix tree-sitter grammars (e.g. blood) when missing
  if has_cmd helix && [[ ! -f "$HOME/.config/helix/runtime/grammars/blood.so" ]]; then
    info "Fetching and building Blood tree-sitter grammar for Helix..."
    run helix --grammar fetch && run helix --grammar build || warn "Failed to build Blood tree-sitter grammar"
  fi

  # Ensure Helix Omarchy theme symlink exists (even when rose_pine is selected)
  run mkdir -p "$HOME/.config/helix/themes"
  if [[ ! -L "$HOME/.config/helix/themes/omarchy.toml" ]]; then
    run ln -sf "$HOME/.local/state/omarchy/current/theme/helix.toml" "$HOME/.config/helix/themes/omarchy.toml"
    ok "Linked ~/.config/helix/themes/omarchy.toml"
  fi

  # Link custom Helix themes
  local theme name
  for theme in "$DOTFILES_DIR"/config/helix/themes/*.toml; do
    [[ -f $theme ]] || continue
    name="$(basename "$theme")"
    link_item "config/helix/themes/$name" "$HOME/.config/helix/themes/$name"
  done

  # Hyprland configs & shortcuts
  link_item "config/hypr/hyprland.lua" "$HOME/.config/hypr/hyprland.lua"
  link_item "config/hypr/bindings.lua" "$HOME/.config/hypr/bindings.lua"
  link_item "config/hypr/input.lua" "$HOME/.config/hypr/input.lua"
  link_item "config/hypr/looknfeel.lua" "$HOME/.config/hypr/looknfeel.lua"
  link_item "config/hypr/monitors.lua" "$HOME/.config/hypr/monitors.lua"
  link_item "config/hypr/workspaces.lua" "$HOME/.config/hypr/workspaces.lua"
  link_item "config/hypr/autostart.lua" "$HOME/.config/hypr/autostart.lua"

  # Link proled-corners sources individually so compiled .so stays local and untracked
  link_item "config/hypr/plugins/proled-corners/Makefile" "$HOME/.config/hypr/plugins/proled-corners/Makefile"
  link_item "config/hypr/plugins/proled-corners/main.cpp" "$HOME/.config/hypr/plugins/proled-corners/main.cpp"

  # Build proled-corners plugin automatically on 16-inch PROLED MacBooks when missing
  if is_apple_proled_mac && [[ ! -f "$HOME/.config/hypr/plugins/proled-corners/libproled-corners.so" ]]; then
    if has_cmd make && has_cmd g++; then
      info "Building proled-corners Hyprland plugin..."
      run make -C "$HOME/.config/hypr/plugins/proled-corners" || warn "Failed to build proled-corners (Hyprland headers may be missing)"
    fi
  fi

  # Omarchy shell, custom bar widgets & custom themes
  link_item "config/omarchy/plugins/wasson" "$HOME/.config/omarchy/plugins/wasson"
  link_item "config/omarchy/plugins/aus.workspaces" "$HOME/.config/omarchy/plugins/aus.workspaces"
  link_item "config/omarchy/themes/swindler" "$HOME/.config/omarchy/themes/swindler"
  link_item "config/omarchy/shell.json" "$HOME/.config/omarchy/shell.json"

  # UWSM environment
  link_item "config/uwsm/env.d/20-blood" "$HOME/.config/uwsm/env.d/20-blood"
  link_item "config/uwsm/env.d/30-widevine" "$HOME/.config/uwsm/env.d/30-widevine"

  # Seed Little Arms settings only if missing (contains runtime session state)
  seed_file "config/little-arms/settings.ini.seed" "$HOME/.config/little-arms/settings.ini"
}

apply_defaults() {
  log "Applying Omarchy defaults and appearance"

  if ! has_cmd omarchy; then
    warn "omarchy CLI not found on PATH; skipping Omarchy defaults."
    return 0
  fi

  # Default terminal
  if [[ "$(omarchy default terminal 2>/dev/null || true)" == "ghostty" ]]; then
    ok "default terminal: ghostty"
  else
    info "Setting default terminal to ghostty..."
    run omarchy default terminal ghostty
  fi

  # Default browser
  if [[ "$(omarchy default browser 2>/dev/null || true)" == "zen" ]]; then
    ok "default browser: zen"
  else
    info "Setting default browser to zen..."
    run omarchy default browser zen
  fi

  # Default editor
  if [[ "$(omarchy default editor 2>/dev/null || true)" == "helix" ]]; then
    ok "default editor: helix"
  else
    info "Setting default editor to helix..."
    run omarchy default editor helix
  fi

  # Default coding agent
  if [[ "$(omarchy default agent 2>/dev/null || true)" == "agy" ]]; then
    ok "default agent: agy"
  elif omarchy default agent --installed agy >/dev/null 2>&1; then
    info "Setting default agent to agy..."
    run omarchy default agent --select agy
  else
    info "agy not installed; skipping default agent"
  fi

  # Default dictation backend
  if [[ "$(omarchy default dictation 2>/dev/null || true)" == "superwhisper" ]]; then
    ok "default dictation: superwhisper"
  elif has_pkg superwhisper-bin || has_cmd superwhisper; then
    info "Setting default dictation to superwhisper..."
    run omarchy default dictation superwhisper
  else
    info "superwhisper not installed; skipping default dictation"
  fi

  # Theme & wallpaper
  if [[ "$(omarchy theme current 2>/dev/null || true)" == "Swindler" ]]; then
    ok "theme: Swindler"
  else
    info "Setting theme to Swindler..."
    run omarchy theme set "Swindler"
  fi

  local preferred_bg="$HOME/.local/state/omarchy/current/theme/backgrounds/3-HaWyvIPXsAAEClJ.jpg"
  if [[ -f $preferred_bg ]]; then
    if [[ "$(readlink -f "$HOME/.local/state/omarchy/current/background" 2>/dev/null || true)" == "$preferred_bg" ]]; then
      ok "wallpaper: 3-HaWyvIPXsAAEClJ.jpg"
    else
      info "Setting Swindler wallpaper..."
      run omarchy theme bg set "$preferred_bg"
    fi
  fi

  # Window transparency
  if [[ "$(omarchy hyprland window transparency 2>/dev/null || true)" == "glassy" ]]; then
    ok "window transparency: glassy"
  else
    info "Setting window transparency to glassy..."
    run omarchy hyprland window transparency glassy
  fi
}

reload_desktop() {
  log "Reloading active desktop components"

  if [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] && has_cmd hyprctl; then
    if [[ $DRY_RUN == true ]]; then
      printf '  [dry-run] hyprctl reload && hyprctl configerrors\n'
    else
      hyprctl reload >/dev/null
      local errors
      errors="$(hyprctl configerrors 2>&1 || true)"
      if [[ -n $errors ]]; then
        warn "Hyprland reported config errors:"
        printf '%s\n' "$errors" >&2
        return 1
      fi
      ok "Hyprland reloaded with no config errors"
    fi
  else
    info "Not inside an active Hyprland session; skipping hyprctl reload"
  fi

  if has_cmd omarchy-shell && pgrep -x quickshell >/dev/null 2>&1; then
    if [[ $DRY_RUN == true ]]; then
      printf '  [dry-run] omarchy-shell shell rescanPlugins\n'
    else
      omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
      ok "Omarchy shell plugins rescanned"
    fi
  fi
}

main() {
  log "Setting up Omarchy dotfiles from $DOTFILES_DIR"

  [[ $DO_PACKAGES == true ]] && install_packages
  [[ $DO_LINKS == true ]] && link_configs
  [[ $DO_DEFAULTS == true ]] && apply_defaults
  [[ $DO_LINKS == true ]] && reload_desktop

  log "Done!"
  if [[ -d $BACKUP_DIR ]]; then
    info "Any replaced files were backed up to: $BACKUP_DIR"
  fi
}

main
