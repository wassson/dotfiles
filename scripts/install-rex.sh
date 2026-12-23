#!/usr/bin/env bash
# Install the Rex server package from Superlogical's signed Arch repository.
# Safe to re-run; exits cleanly if rex is already installed.
set -euo pipefail

if (( EUID != 0 )); then
  echo "Run with sudo: sudo $0" >&2
  exit 1
fi

if command -v rex >/dev/null 2>&1 || pacman -Qq rex >/dev/null 2>&1; then
  echo "rex is already installed."
  exit 0
fi

# Prefer Little Arms' bundled installer when present.
if [[ -x /usr/lib/little-arms/install-rex ]]; then
  exec /usr/lib/little-arms/install-rex
fi

repo=/etc/pacman.d/rex.conf
channel="${REX_CHANNEL:-stable}"
key_sha256="5997346176b2d32286286e79e3a86923c598b3a7d5a2831a132e49a08ee03e84"
key_fpr="E28636AC71905C6DDE40C1EDFAA6B80F641307A7"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat >"$work/rex.conf" <<REPO
[rex]
SigLevel = Required DatabaseRequired
Server = https://pkgs.superlogical.com/rex/arch/${channel}/\$arch
REPO

echo "Installing Rex from Superlogical's ${channel} channel..."

curl -qfsSL --proto '=https' --tlsv1.2 --connect-timeout 10 --max-time 60 --retry 2 \
  -o "$work/rex.asc" https://pkgs.superlogical.com/rex/keys/rex.asc

if ! echo "${key_sha256}  ${work}/rex.asc" | sha256sum --check --status; then
  echo "Superlogical's Rex signing key checksum mismatch. Refusing to import it." >&2
  exit 1
fi

pacman-key --init
pacman-key --add "$work/rex.asc"
pacman-key --lsign-key "$key_fpr"

# Sync only the [rex] repo so we don't partially upgrade other repos.
pacman-conf | awk '/^\[/ { keep = ($0 == "[options]") } keep' >"$work/pacman.conf"
grep -Fxq '[options]' "$work/pacman.conf"
cat "$work/rex.conf" >>"$work/pacman.conf"
pacman --config "$work/pacman.conf" -Syy
pacman --config "$work/pacman.conf" -S --needed --noconfirm rex/rex

# Persist [rex] in pacman.conf if not already enabled.
repos=$(pacman-conf --repo-list)
if ! grep -Fxq rex <<<"$repos"; then
  if [[ ! -e $repo ]]; then
    install -m644 "$work/rex.conf" "$repo"
  fi
  printf '\nInclude = %s\n' "$repo" >>/etc/pacman.conf
fi
