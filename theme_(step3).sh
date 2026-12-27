#!/usr/bin/env bash
# Step 3: Install & Apply SDDM, KDE Plasma 6, Icon, Cursor & GTK Themes from Arch/AUR
set -euo pipefail

info() { echo -e "\n\033[1;34m==>\033[0m \033[1m$*\033[0m"; }
[[ $EUID -ne 0 ]] || { echo "Run as your normal user (uses sudo where needed)." >&2; exit 1; }

# 1. SDDM Theme (install sddm-astronaut-theme + required Qt6 QML deps)
SDDM_THEME="breeze"
read -rp "Install and apply sddm-astronaut-theme from AUR for SDDM? [Y/n]: " use_astro
if [[ "${use_astro,,}" != "n" ]]; then
  info "Installing Qt6 QML dependencies for SDDM themes..."
  sudo pacman -S --noconfirm --needed qt6-svg qt6-virtualkeyboard qt6-multimedia
  if [[ ! -f /usr/share/sddm/themes/sddm-astronaut-theme/metadata.desktop ]]; then
    command -v yay &>/dev/null || { echo "yay is not installed. Run post-install_(step2).sh first." >&2; exit 1; }
    info "Installing sddm-astronaut-theme from AUR..."
    yay -S --noconfirm --needed sddm-astronaut-theme || true
  fi
  if [[ -f /usr/share/sddm/themes/sddm-astronaut-theme/metadata.desktop && -f /usr/share/sddm/themes/sddm-astronaut-theme/Main.qml ]]; then
    SDDM_THEME="sddm-astronaut-theme"
  else
    echo "WARNING: sddm-astronaut-theme is missing metadata.desktop or Main.qml — falling back to 'breeze' so SDDM does not break." >&2
    SDDM_THEME="breeze"
  fi
fi

info "Setting SDDM theme to '${SDDM_THEME}'..."
if [[ -f /etc/sddm.conf ]]; then
  echo "WARNING: Legacy /etc/sddm.conf exists and can override /etc/sddm.conf.d/kde_settings.conf!" >&2
fi
sudo mkdir -p /etc/sddm.conf.d
sudo tee /etc/sddm.conf.d/kde_settings.conf >/dev/null <<EOF
[Autologin]
Relogin=false
Session=
User=

[General]
HaltCommand=/usr/bin/systemctl poweroff
RebootCommand=/usr/bin/systemctl reboot

[Theme]
Current=${SDDM_THEME}

[Users]
MaximumUid=60513
MinimumUid=1000
EOF

# 2. Optional extra icon/cursor/theme packages from Arch/AUR
read -rp "Install any extra icon/cursor/theme packages via yay (space-separated, or Enter to skip): " -a extra_themes
if [[ ${#extra_themes[@]} -gt 0 ]]; then
  command -v yay &>/dev/null || { echo "yay is not installed." >&2; exit 1; }
  yay -S --needed "${extra_themes[@]}"
fi

# 3. Apply KDE Plasma 6 Dark/Light Look & Feel, Icons, Cursors & GTK
read -rp "Apply KDE Breeze Dark global theme, icons & cursors? [Y/n]: " apply_dark
if [[ "${apply_dark,,}" != "n" ]]; then
  info "Applying KDE Breeze Dark theme..."
  command -v lookandfeeltool &>/dev/null && lookandfeeltool -a org.kde.breezedark.desktop 2>/dev/null || true
  command -v plasma-apply-colorscheme &>/dev/null && plasma-apply-colorscheme BreezeDark 2>/dev/null || true
  if command -v kwriteconfig6 &>/dev/null; then
    kwriteconfig6 --file kdeglobals --group Icons --key Theme breeze-dark
    kwriteconfig6 --file kcminputrc --group Mouse --key cursorTheme breeze_cursors
  fi
  if command -v gsettings &>/dev/null; then
    gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' 2>/dev/null || true
    gsettings set org.gnome.desktop.interface gtk-theme 'Breeze-Dark' 2>/dev/null || true
    gsettings set org.gnome.desktop.interface icon-theme 'breeze-dark' 2>/dev/null || true
  fi
fi

info "Theme setup complete! You can also install any additional Plasma/Icon themes via System Settings -> Get New."
