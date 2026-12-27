#!/usr/bin/env bash
# After-Install Personal Preferences (idempotent — safe to re-run anytime)
#
# Backs up & applies:
#   1. Monitor preferences: Samsung HDMI-A-1 (1920x1080@74.973) primary + laptop
#      eDP-1 off when docked; laptop eDP-1 (1366x768@60.003) on when undocked.
#      - DMS: ~/.config/dms/monitors.json + displayProfileAutoSelect=true
#   2. Pinned DMS weather location (121005, Haryana) with auto-location off.
#   3. Bluetooth off by default at boot (/etc/bluetooth/main.conf: AutoEnable=false)
#      while keeping bluetooth.service enabled & unblocked for manual toggling.
#   4. Maple Mono NF font + VS Code settings & extensions.
#
# Usage: ./after-install.sh
set -euo pipefail

info() { echo -e "\n\033[1;34m==>\033[0m \033[1m$*\033[0m"; }

[[ $EUID -ne 0 ]] || { echo "Run as your normal user (uses sudo where needed)." >&2; exit 1; }

# ------------------------------------------------------------------------------
# 1. Monitor Preferences (Samsung HDMI-A-1 primary, laptop eDP-1 off when docked)
# ------------------------------------------------------------------------------
if command -v dms &>/dev/null || [[ -d "${HOME}/.config/dms" ]]; then
  DMS_CFG_DIR="${HOME}/.config/dms"
  DMS_MONITORS="${DMS_CFG_DIR}/monitors.json"
  DMS_SETTINGS="${DMS_CFG_DIR}/settings.json"
  mkdir -p "$DMS_CFG_DIR"

  if [[ ! -f "$DMS_MONITORS" ]]; then
    info "Writing DMS monitor profiles to ${DMS_MONITORS}..."
    cat > "$DMS_MONITORS" <<'EOF'
{
  "version": 1,
  "configurations": [
    {
      "id": "profile_docked_hdmi",
      "name": "Docked (Samsung HDMI)",
      "outputs": {
        "HDMI-A-1": {
          "mode": "1920x1080@74.973",
          "position": {
            "x": 0,
            "y": 0
          },
          "scale": 1.0,
          "transform": "Normal",
          "vrr": false,
          "disabled": false,
          "niri": {
            "focusAtStartup": true
          }
        },
        "eDP-1": {
          "mode": "1366x768@60.003",
          "position": {
            "x": 0,
            "y": 0
          },
          "scale": 1.0,
          "transform": "Normal",
          "vrr": false,
          "disabled": true,
          "niri": {}
        }
      }
    },
    {
      "id": "profile_laptop_only",
      "name": "Laptop Only",
      "outputs": {
        "eDP-1": {
          "mode": "1366x768@60.003",
          "position": {
            "x": 0,
            "y": 0
          },
          "scale": 1.0,
          "transform": "Normal",
          "vrr": false,
          "disabled": false,
          "niri": {
            "focusAtStartup": true
          }
        }
      }
    }
  ]
}
EOF
  fi

  info "Enabling DMS automatic display profile selection & pinned location..."
  python3 - "$DMS_SETTINGS" "${HOME}/.local/state/dms/session.json" <<'EOF'
import json, sys
from pathlib import Path

settings_path = Path(sys.argv[1])
data = {}
if settings_path.exists():
    try:
        data = json.loads(settings_path.read_text())
    except Exception:
        data = {}
data["displayProfileAutoSelect"] = True
data["useAutoLocation"] = False
data["weatherLocation"] = "121005, Haryana"
data["weatherCoordinates"] = "28.3647687,77.2968117"
settings_path.write_text(json.dumps(data, indent=2) + "\n")

session_path = Path(sys.argv[2])
session_path.parent.mkdir(parents=True, exist_ok=True)
sdata = {}
if session_path.exists():
    try:
        sdata = json.loads(session_path.read_text())
    except Exception:
        sdata = {}
sdata.setdefault("weatherLocation", "121005, Haryana")
sdata.setdefault("weatherCoordinates", "28.3647687,77.2968117")
session_path.write_text(json.dumps(sdata, indent=2) + "\n")
EOF

  if command -v dms &>/dev/null && dms ipc call outputs status &>/dev/null; then
    dms ipc call settings set displayProfileAutoSelect true >/dev/null || true
    dms ipc call outputs refresh >/dev/null || true
  fi
fi

# ------------------------------------------------------------------------------
# 2. Bluetooth Off by Default at Boot (keeps service & DMS toggle working)
# ------------------------------------------------------------------------------
if [[ -f /etc/bluetooth/main.conf ]]; then
  if ! grep -q '^AutoEnable=false' /etc/bluetooth/main.conf; then
    info "Disabling Bluetooth AutoEnable on boot (/etc/bluetooth/main.conf)..."
    if grep -qE '^#?AutoEnable=' /etc/bluetooth/main.conf; then
      sudo sed -i 's/^#\?AutoEnable=.*/AutoEnable=false/' /etc/bluetooth/main.conf
    elif grep -q '^\[Policy\]' /etc/bluetooth/main.conf; then
      sudo sed -i '/^\[Policy\]/a AutoEnable=false' /etc/bluetooth/main.conf
    else
      printf '\n[Policy]\nAutoEnable=false\n' | sudo tee -a /etc/bluetooth/main.conf >/dev/null
    fi
  else
    info "Bluetooth AutoEnable=false already configured."
  fi
fi

# ------------------------------------------------------------------------------
# 3. Maple Mono NF Font + VS Code Settings
# ------------------------------------------------------------------------------
if ! pacman -Qq maplemono-nf &>/dev/null; then
  AUR_HELPER=""
  if command -v paru &>/dev/null; then AUR_HELPER="paru"
  elif command -v yay &>/dev/null; then AUR_HELPER="yay"
  fi
  if [[ -n "$AUR_HELPER" ]]; then
    info "Installing maplemono-nf from AUR via ${AUR_HELPER}..."
    "$AUR_HELPER" -S --noconfirm --needed maplemono-nf
  else
    echo "WARNING: No AUR helper found (paru/yay); install 'maplemono-nf' manually." >&2
  fi
fi

VSCODE_SETTINGS="${HOME}/.config/Code/User/settings.json"
mkdir -p "$(dirname "$VSCODE_SETTINGS")"
info "Configuring VS Code settings (Maple Mono NF, One Dark Pro, Material Icons, Prettier)..."
python3 - "$VSCODE_SETTINGS" <<'EOF'
import json, sys
from pathlib import Path

path = Path(sys.argv[1])
data = {}
if path.exists():
    try:
        data = json.loads(path.read_text())
    except Exception:
        data = {}

font = "'Maple Mono NF', 'JetBrainsMono Nerd Font', monospace"
data.update({
    "workbench.iconTheme": "material-icon-theme",
    "workbench.colorTheme": "One Dark Pro Night Flat",
    "code-runner.runInTerminal": True,
    "code-runner.saveFileBeforeRun": True,
    "editor.defaultFormatter": "esbenp.prettier-vscode",
    "editor.guides.bracketPairs": True,
    "editor.fontFamily": font,
    "editor.fontSize": 16,
    "editor.fontLigatures": True,
    "terminal.integrated.fontFamily": font,
    "emmet.includeLanguages": {
        "javascript": "javascriptreact",
    },
    "workbench.editor.empty.hint": "hidden",
    "editor.tokenColorCustomizations": {
        "textMateRules": [
            {
                "scope": "comment",
                "settings": {
                    "fontStyle": "italic",
                },
            }
        ],
    },
})

path.write_text(json.dumps(data, indent=2) + "\n")
EOF

if command -v code &>/dev/null; then
  info "Installing VS Code extensions..."
  VSCODE_EXTS=(
    formulahendry.code-runner
    xabikos.javascriptsnippets
    ritwickdey.liveserver
    esbenp.prettier-vscode
    ms-vscode.vscode-typescript-next
    bradlc.vscode-tailwindcss
    zhuangtongfa.material-theme
    google.google-antigravity
    pkief.material-icon-theme
    r5n.es-js-snippets
  )
  installed_exts="$(code --list-extensions 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)"
  for ext in "${VSCODE_EXTS[@]}"; do
    if ! grep -qxF "${ext,,}" <<< "$installed_exts"; then
      code --install-extension "$ext" || echo "WARNING: Failed to install VS Code extension: ${ext}" >&2
    fi
  done
fi

# ------------------------------------------------------------------------------
# 4. Default File Manager (Luciole)
# ------------------------------------------------------------------------------
if command -v xdg-mime &>/dev/null && [[ -f /usr/share/applications/dev.noctalia.luciole.desktop ]]; then
  info "Setting Luciole as default file manager..."
  xdg-mime default dev.noctalia.luciole.desktop inode/directory
fi

info "After-install preferences applied!"
