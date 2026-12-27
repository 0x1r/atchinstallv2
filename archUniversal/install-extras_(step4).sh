#!/usr/bin/env bash
# Optional: Install your extra official (pacman) and AUR (yay) packages
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ $EUID -ne 0 ]] || { echo "Run as your normal user (uses sudo)." >&2; exit 1; }

read_pkglist() {
  grep -vE '^\s*(#|$)' "$1" | awk '{print $1}'
}

read -rp "Install extra official (pacman) packages from extras-pacman.txt? [Y/n]: " inst_pac
if [[ "${inst_pac,,}" != "n" ]]; then
  mapfile -t pac_pkgs < <(read_pkglist "${SCRIPT_DIR}/extras-pacman.txt")
  sudo pacman -S --needed "${pac_pkgs[@]}"
fi

read -rp "Install extra AUR (yay) packages from extras-aur.txt? [Y/n]: " inst_aur
if [[ "${inst_aur,,}" != "n" ]]; then
  command -v yay &>/dev/null || { echo "yay is not installed. Run 'post-install_(step2).sh' first." >&2; exit 1; }
  mapfile -t aur_pkgs < <(read_pkglist "${SCRIPT_DIR}/extras-aur.txt")
  yay -S --needed "${aur_pkgs[@]}"
fi
