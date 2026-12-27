#!/usr/bin/env bash
# Restore backed-up personal dotfiles from ./configs/ into your $HOME.
# Run manually whenever setting up a new machine from a git clone:
#   ./restore-configs.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CFG_DIR="${SCRIPT_DIR}/configs"

info() { echo -e "\n\033[1;34m==>\033[0m \033[1m$*\033[0m"; }

[[ $EUID -ne 0 ]] || { echo "Run as your normal user, not root." >&2; exit 1; }
[[ -d "$CFG_DIR" ]] || { echo "No configs/ directory found at ${CFG_DIR}." >&2; exit 1; }

if [[ -d "${CFG_DIR}/dms" ]]; then
  info "Restoring DMS configs (configs/dms/ -> ~/.config/dms/)..."
  mkdir -p "${HOME}/.config/dms"
  for f in settings.json monitors.json plugins.lock.json icc.json; do
    if [[ -f "${CFG_DIR}/dms/${f}" ]]; then
      cp "${CFG_DIR}/dms/${f}" "${HOME}/.config/dms/${f}"
    fi
  done
  if command -v dms &>/dev/null && dms ipc call outputs status &>/dev/null; then
    dms ipc call outputs refresh >/dev/null || true
  fi
fi

if [[ -f "${CFG_DIR}/niri/config.kdl" ]]; then
  info "Restoring Niri config (configs/niri/config.kdl -> ~/.config/niri/config.kdl)..."
  mkdir -p "${HOME}/.config/niri"
  cp "${CFG_DIR}/niri/config.kdl" "${HOME}/.config/niri/config.kdl"
  if command -v niri &>/dev/null; then
    niri validate || true
  fi
fi

if [[ -f "${CFG_DIR}/p10k.zsh" ]]; then
  if [[ -f "${HOME}/.p10k.zsh" ]]; then
    read -rp "Overwrite existing ~/.p10k.zsh (also used by KDE Konsole)? [y/N]: " overwrite_p10k
    if [[ "${overwrite_p10k,,}" == "y" ]]; then
      info "Restoring Powerlevel10k config (configs/p10k.zsh -> ~/.p10k.zsh)..."
      cp "${CFG_DIR}/p10k.zsh" "${HOME}/.p10k.zsh"
    else
      info "Keeping existing ~/.p10k.zsh."
    fi
  else
    info "Restoring Powerlevel10k config (configs/p10k.zsh -> ~/.p10k.zsh)..."
    cp "${CFG_DIR}/p10k.zsh" "${HOME}/.p10k.zsh"
  fi
fi

info "Dotfiles restored!"
