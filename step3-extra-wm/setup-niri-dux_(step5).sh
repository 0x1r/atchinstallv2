#!/usr/bin/env bash
# Step 3 (Optional): Install Niri + Dux Modular Shell (DMS) alongside KDE Plasma 6
# Safe to run after post-install.sh — does not touch SDDM, /etc/environment, or KDE configs.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
info() { echo -e "\n\033[1;34m==>\033[0m \033[1m$*\033[0m"; }

[[ $EUID -ne 0 ]] || { echo "Run as your normal user (uses sudo where needed)." >&2; exit 1; }

info "1/4 Installing Niri + Dux Modular Shell (DMS) & Wayland portals..."
"${SCRIPT_DIR}/setup-compositors.sh" "$@"

info "2/4 Installing extra dependencies (Luciole, mpv, Neovim)..."
"${SCRIPT_DIR}/dependencies.sh"

read -rp "Restore backed-up Niri, DMS & Powerlevel10k configs from configs/? [Y/n]: " do_restore
if [[ "${do_restore,,}" != "n" ]]; then
  info "3/4 Restoring Niri, DMS & Powerlevel10k configs..."
  "${SCRIPT_DIR}/restore-configs.sh"
else
  info "3/4 Skipping config restore (keeping defaults)."
fi

info "4/4 Applying monitor profiles, Bluetooth policy, font & VS Code preferences..."
"${SCRIPT_DIR}/after-install.sh"

info "Done! Log out of KDE and select 'Niri' in SDDM anytime to switch between KDE Plasma 6 and Niri + DMS."
