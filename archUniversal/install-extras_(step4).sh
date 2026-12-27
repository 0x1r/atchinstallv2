#!/usr/bin/env bash
# Optional: Install your extra official (pacman) and AUR (yay) packages
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ $EUID -ne 0 ]] || { echo "Run as your normal user (uses sudo)." >&2; exit 1; }

read_pkglist() {
  [[ -f "$1" ]] || return 0
  grep -vE '^\s*(#|$)' "$1" | awk '{print $1}'
}

filter_missing_pkgs() {
  [[ $# -gt 0 ]] || return 0
  pacman -T "$@" || true
}

read -rp "Install extra official (pacman) packages from extras-pacman.txt? [Y/n]: " inst_pac
if [[ "${inst_pac,,}" != "n" ]]; then
  mapfile -t pac_pkgs < <(read_pkglist "${SCRIPT_DIR}/extras-pacman.txt")
  mapfile -t missing_pac < <(filter_missing_pkgs "${pac_pkgs[@]}")
  if [[ ${#missing_pac[@]} -gt 0 ]]; then
    echo "Skipping $(( ${#pac_pkgs[@]} - ${#missing_pac[@]} )) already-installed package(s); installing ${#missing_pac[@]} missing..."
    sudo pacman -S --needed "${missing_pac[@]}"
  else
    echo "All official extra packages are already installed — nothing to do."
  fi
fi

read -rp "Install extra AUR (yay) packages from extras-aur.txt? [Y/n]: " inst_aur
if [[ "${inst_aur,,}" != "n" ]]; then
  command -v yay &>/dev/null || { echo "yay is not installed. Run 'post-install_(step2).sh' first." >&2; exit 1; }
  mapfile -t aur_pkgs < <(read_pkglist "${SCRIPT_DIR}/extras-aur.txt")
  mapfile -t missing_aur < <(filter_missing_pkgs "${aur_pkgs[@]}")
  if [[ ${#missing_aur[@]} -gt 0 ]]; then
    echo "Skipping $(( ${#aur_pkgs[@]} - ${#missing_aur[@]} )) already-installed AUR package(s); installing ${#missing_aur[@]} missing..."
    yay -S --needed "${missing_aur[@]}"
  else
    echo "All extra AUR packages are already installed — nothing to do."
  fi
fi
