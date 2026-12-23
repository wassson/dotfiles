# Omarchy Dotfiles

Personal [Omarchy](https://omarchy.org/) configuration, keybindings, apps, and defaults.

## Quick Start

```bash
git clone <your-repo-url> ~/dotfiles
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
- Theme: **Last Horizon**
- Window transparency: **glassy** with custom macOS HUD-style frosted glass blur in `hyprland.lua`
- Bar layout in `config/omarchy/shell.json` (12-hour clock, Tailscale widget, custom `aus.workspaces` widget, dock off, idle `screensaver: 900`, `lock: 300`)

### Shortcuts & Hyprland (`config/hypr/`)
- `bindings.lua`:
  - `SUPER + Q` — quit active application (all windows for its PID)
  - `SUPER + W` — close tab (`Ctrl+W`)
  - `SUPER + T` — new tab (`Ctrl+T`)
  - `SUPER + SHIFT + Fn + A` — launch Omarchy Agent picker
  - Unbinds `SUPER + /`
- `input.lua`: natural touchpad scrolling (`scroll_factor = 0.32`) and Left Alt/Super swap scoped to Logitech MX Keys Mini
- `looknfeel.lua`: tighter gaps (`gaps_in = 2`, `gaps_out = 0/6/6/6`) and optional `proled-corners` plugin loader
- `workspaces.lua`: splits workspaces 1–10 odd/even across MacBook + Apple Studio Display when both are connected (falls back cleanly on single-monitor or other machines)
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
- `config/omarchy/plugins/aus.workspaces/` -> `~/.config/omarchy/plugins/aus.workspaces/`
- `config/uwsm/env.d/20-blood` -> `~/.config/uwsm/env.d/20-blood`
- `config/pipewire/filter-chain.conf.d/nothing-ear-3-airpods-pro-3.conf` -> `~/.config/pipewire/filter-chain.conf.d/`
- `config/little-arms/settings.ini.seed` -> copied to `~/.config/little-arms/settings.ini` only if missing (so runtime session state isn't tracked in git)
