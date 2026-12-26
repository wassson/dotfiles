# Omarchy Dotfiles

Personal [Omarchy](https://omarchy.org/) configuration, keybindings, apps, and defaults.

## Quick Start

```bash
git clone https://github.com/wassson/dotfiles.git ~/dotfiles
cd ~/dotfiles
./install.sh
```

`install.sh` is idempotent and safe to re-run. Any existing files that differ from the repo are backed up to `~/.dotfiles-backups/<timestamp>/` before symlinking.

### Flags

| Flag | Description |
|------|-------------|
| `--links-only` | Only symlink dotfiles and reload Hyprland/shell (skip package installs and defaults) |
| `--packages-only` | Only install apps/packages |
| `--skip-tailscale-auth` | Install Tailscale and enable `tailscaled`, skipping interactive `tailscale up` |
| `--dry-run` | Print planned actions without modifying the system |

## What's Included

### Apps & Services
- **Zen Browser** (`omarchy install browser zen`, set as default browser)
- **Ghostty** (`omarchy install terminal ghostty`, set as default terminal)
- **Helix** (`omarchy install editor helix`, set as default editor, `hx` alias in `.bashrc`)
- **Tailscale** (`omarchy install service tailscale`, bar widget, Taildrop receive service)
- **Rex Server** + **Little Arms** (`little-arms` from Omarchy repo + `rex` from Superlogical's signed Arch repo + `rex server install`)
- **GitHub CLI** (`github-cli`, used by git credential helper)

### Appearance & Omarchy Shell
- Theme: **Swindler** (`config/omarchy/themes/swindler/`, including palette, app themes, and wallpapers; active wallpaper `3-HaWyvIPXsAAEClJ.jpg`)
- Defaults: Ghostty terminal, Zen browser, Helix editor, Antigravity CLI (`agy`) coding agent, Superwhisper dictation
- Window transparency: **glassy** with custom macOS HUD-style frosted glass blur in `hyprland.lua`
- Bar layout in `config/omarchy/shell.json` (transparent bar, custom vector `wasson` menu icon adapting to dark/light themes, 12-hour clock, Tailscale widget, custom `aus.workspaces` squircle dice indicator for workspaces 1–9 and `×` for workspace 10, dock off, idle `screensaver: 1800`, `lock: 1800`)

### Shortcuts & Hyprland (`config/hypr/`)
- `bindings.lua`:
  - `SUPER + Q` — quit active application (all windows for its PID)
  - `SUPER + W` — close tab (`Ctrl+W`)
  - `SUPER + T` — new tab (`Ctrl+T`)
  - `SUPER + SHIFT + Fn + A` — launch Omarchy Agent picker
  - Unbinds `SUPER + /`
- `input.lua`: natural touchpad scrolling (`scroll_factor = 0.32`) and Left Alt/Super swap scoped to Logitech MX Keys Mini
- `looknfeel.lua`: tighter gaps (`gaps_in = 2`, `gaps_out = 0/6/6/6`), `8px` macOS-style squircle window corner rounding (`rounding_power = 4.0`), and optional `proled-corners` plugin loader (concentric bottom-outer rounding on PROLED XDR)
- `workspaces.lua`: splits workspaces 1–10 across MacBook (`1, 3, 5, 7, 9, 10`) and Apple Studio Display (`2, 4, 6, 8`) when both are connected (falls back cleanly on single-monitor or other machines)
- `monitors.lua` & `autostart.lua`: Apple Silicon / Aurora display tweaks are automatically guarded behind `/proc/device-tree/model` checks so non-Mac machines are unaffected

### Config Files
- `home/.bashrc` -> `~/.bashrc`
- `config/ghostty/config` -> `~/.config/ghostty/config`
- `config/foot/foot.ini` -> `~/.config/foot/foot.ini`
- `config/helix/config.toml` -> `~/.config/helix/config.toml`
- `config/git/config` -> `~/.config/git/config`
- `config/hypr/*.lua` -> `~/.config/hypr/*.lua`
- `config/hypr/plugins/proled-corners/{Makefile,main.cpp}` -> `~/.config/hypr/plugins/proled-corners/` (compiled `.so` stays local)
- `config/omarchy/shell.json` -> `~/.config/omarchy/shell.json`
- `config/omarchy/plugins/wasson/` -> `~/.config/omarchy/plugins/wasson/`
- `config/omarchy/plugins/aus.workspaces/` -> `~/.config/omarchy/plugins/aus.workspaces/`
- `config/omarchy/themes/swindler/` -> `~/.config/omarchy/themes/swindler/`
- `config/uwsm/env.d/20-blood` -> `~/.config/uwsm/env.d/20-blood`
- `config/uwsm/env.d/30-widevine` -> `~/.config/uwsm/env.d/30-widevine`
- `config/little-arms/settings.ini.seed` -> copied to `~/.config/little-arms/settings.ini` only if missing (so runtime session state isn't tracked in git)
