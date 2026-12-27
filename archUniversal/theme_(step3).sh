#!/usr/bin/env bash
# Step 3: Install & Apply Layan Global Theme (Plasma 6, Kvantum, Cursors, GTK) & Tela Dark Icons
set -euo pipefail

info() { echo -e "\n\033[1;34m==>\033[0m \033[1m$*\033[0m"; }
[[ $EUID -ne 0 ]] || { echo "Run as your normal user (uses sudo where needed)." >&2; exit 1; }
command -v yay &>/dev/null || { echo "yay is not installed. Run post-install_(step2).sh first." >&2; exit 1; }

set_ini_key() {
  local file="$1" section="$2" key="$3" val="$4"
  mkdir -p "$(dirname "$file")"
  if [[ ! -f "$file" ]]; then
    printf '[%s]\n%s=%s\n' "$section" "$key" "$val" >"$file"
    return
  fi
  awk -v sec="[$section]" -v k="$key" -v v="$val" '
    BEGIN { in_sec = 0; seen_sec = 0; done = 0 }
    /^\[.*\]$/ {
      if (in_sec && !done) { print k "=" v; done = 1 }
      in_sec = ($0 == sec)
      if (in_sec) seen_sec = 1
      print
      next
    }
    in_sec && $0 ~ "^[[:space:]]*" k "[[:space:]]*=" {
      if (!done) { print k "=" v; done = 1 }
      next
    }
    { print }
    END {
      if (in_sec && !done) { print k "=" v }
      else if (!seen_sec) { print ""; print sec; print k "=" v }
    }
  ' "$file" >"${file}.tmp" && mv "${file}.tmp" "$file"
}

# Usage: pick_layan_dir <validator_func> <pref1> [pref2 ...] -- <dir1> [dir2 ...]
pick_layan_dir() {
  local validator="$1"
  shift
  local -a preferred=() dirs=()
  while [[ $# -gt 0 && "$1" != "--" ]]; do
    preferred+=("$1")
    shift
  done
  [[ "${1:-}" == "--" ]] && shift
  dirs=("$@")

  local dir pref cand name
  for pref in "${preferred[@]}"; do
    for dir in "${dirs[@]}"; do
      if [[ -d "${dir}/${pref}" ]] && "$validator" "${dir}/${pref}"; then
        printf '%s\n' "${dir}/${pref}"
        return 0
      fi
    done
  done

  for dir in "${dirs[@]}"; do
    [[ -d "$dir" ]] || continue
    for cand in "${dir}"/*[Ll]ayan*; do
      [[ -d "$cand" ]] || continue
      name="$(basename "$cand")"
      [[ "${name,,}" == *light* ]] && continue
      if "$validator" "$cand"; then
        printf '%s\n' "$cand"
        return 0
      fi
    done
  done
  return 1
}

is_any_dir() { [[ -d "$1" ]]; }
is_aurorae_dir() { [[ -f "$1/metadata.desktop" || -f "$1/metadata.json" ]]; }
is_gtk_dir() { [[ -d "$1/gtk-3.0" || -f "$1/index.theme" ]]; }

# 1. Install missing packages globally (pacman + AUR)
if ! pacman -T kvantum &>/dev/null; then
  info "Installing Kvantum (Qt6)..."
  sudo pacman -S --noconfirm --needed kvantum
fi

aur_pkgs=(plasma6-themes-layan-git layan-gtk-theme-git)
mapfile -t missing_aur < <(pacman -T "${aur_pkgs[@]}" || true)
if [[ ${#missing_aur[@]} -gt 0 ]]; then
  info "Installing Layan packages from AUR..."
  yay -S --noconfirm --needed "${missing_aur[@]}"
fi

# Install ONLY Tela, Tela-dark, and Tela-black globally (instead of AUR tela-icon-theme which installs every color)
if [[ ! -d /usr/share/icons/Tela || ! -d /usr/share/icons/Tela-dark || ! -d /usr/share/icons/Tela-black ]]; then
  info "Installing only Tela, Tela-dark, and Tela-black icons into /usr/share/icons..."
  tela_tmp="$(mktemp -d)"
  if git clone --depth=1 https://github.com/vinceliuice/Tela-icon-theme.git "${tela_tmp}/Tela-icon-theme"; then
    if ! sudo bash "${tela_tmp}/Tela-icon-theme/install.sh" -d /usr/share/icons standard black; then
      rm -rf "$tela_tmp"
      echo "ERROR: Tela icon theme installation failed." >&2
      exit 1
    fi
  else
    rm -rf "$tela_tmp"
    echo "ERROR: Failed to clone Tela-icon-theme." >&2
    exit 1
  fi
  rm -rf "$tela_tmp"
fi

# 2. Detect installed Layan & Tela components (prefers Layan-Dark / LayanDark, falls back to Layan)
LAYAN_LAF=""
if path="$(pick_layan_dir is_any_dir com.github.vinceliuice.Layan-dark com.github.vinceliuice.Layan-Dark com.github.vinceliuice.Layan -- /usr/share/plasma/look-and-feel "${HOME}/.local/share/plasma/look-and-feel")"; then
  LAYAN_LAF="$(basename "$path")"
fi

LAYAN_DESKTOP=""
if path="$(pick_layan_dir is_any_dir Layan-dark Layan-Dark Layan Layan-solid -- /usr/share/plasma/desktoptheme "${HOME}/.local/share/plasma/desktoptheme")"; then
  LAYAN_DESKTOP="$(basename "$path")"
fi

LAYAN_COLORS=""
for pref in LayanDark Layan-Dark Layan-dark Layan LayanSolid; do
  for dir in /usr/share/color-schemes "${HOME}/.local/share/color-schemes"; do
    if [[ -f "${dir}/${pref}.colors" ]]; then
      LAYAN_COLORS="$pref"
      break 2
    fi
  done
done
if [[ -z "$LAYAN_COLORS" ]]; then
  for dir in /usr/share/color-schemes "${HOME}/.local/share/color-schemes"; do
    [[ -d "$dir" ]] || continue
    for cand in "${dir}"/*[Ll]ayan*.colors; do
      [[ -f "$cand" ]] || continue
      name="$(basename "$cand" .colors)"
      [[ "${name,,}" == *light* ]] && continue
      LAYAN_COLORS="$name"
      break 2
    done
  done
fi

LAYAN_AURORAE=""
if path="$(pick_layan_dir is_aurorae_dir Layan-dark Layan-Dark Layan Layan-solid -- /usr/share/aurorae/themes "${HOME}/.local/share/aurorae/themes")"; then
  LAYAN_AURORAE="$(basename "$path")"
fi

LAYAN_KVANTUM=""
LAYAN_KVANTUM_CFG=""
for pref in LayanDark LayanSolidDark Layan-Dark Layan-dark; do
  for dir in /usr/share/Kvantum "${HOME}/.config/Kvantum"; do
    [[ -d "$dir" ]] || continue
    for cand in "${dir}"/*/"${pref}.kvconfig" "${dir}/${pref}.kvconfig"; do
      if [[ -f "$cand" ]]; then
        LAYAN_KVANTUM="$pref"
        LAYAN_KVANTUM_CFG="$cand"
        break 3
      fi
    done
  done
done
if [[ -z "$LAYAN_KVANTUM" ]]; then
  for dir in /usr/share/Kvantum "${HOME}/.config/Kvantum"; do
    [[ -d "$dir" ]] || continue
    for cand in "${dir}"/*/*[Ll]ayan*[Dd]ark*.kvconfig "${dir}"/*[Ll]ayan*.kvconfig; do
      [[ -f "$cand" ]] || continue
      name="$(basename "$cand" .kvconfig)"
      [[ "${name,,}" == *light* ]] && continue
      LAYAN_KVANTUM="$name"
      LAYAN_KVANTUM_CFG="$cand"
      break 2
    done
  done
fi

CURSOR_THEME="breeze_cursors"

GTK_THEME_DIR=""
GTK_THEME_NAME=""
if path="$(pick_layan_dir is_gtk_dir Layan-Dark Layan-dark Layan Layan-Dark-solid -- /usr/share/themes "${HOME}/.local/share/themes")"; then
  GTK_THEME_DIR="$path"
  GTK_THEME_NAME="$(basename "$path")"
fi

TELA_ICON=""
for pref in Tela-dark Tela; do
  for dir in /usr/share/icons "${HOME}/.local/share/icons"; do
    if [[ -d "${dir}/${pref}" ]]; then
      TELA_ICON="$pref"
      break 2
    fi
  done
done

# 3. Apply KDE Plasma 6, Kvantum (Qt6), Cursors, and Icons
info "Applying Layan global theme and Tela Dark icons..."
if [[ -n "$LAYAN_LAF" ]]; then
  plasma-apply-lookandfeel -a "$LAYAN_LAF" 2>/dev/null || true
else
  echo "WARNING: Could not find an installed Layan global (look-and-feel) theme." >&2
fi

if [[ -n "$LAYAN_DESKTOP" ]] && command -v plasma-apply-desktoptheme &>/dev/null; then
  plasma-apply-desktoptheme "$LAYAN_DESKTOP" 2>/dev/null || true
fi

if [[ -n "$LAYAN_COLORS" ]] && command -v plasma-apply-colorscheme &>/dev/null; then
  # Fix upstream Layan-kde typo where /usr/share/color-schemes/Layan.colors sets ColorScheme=VimixDarkDoder
  if [[ "$LAYAN_COLORS" == "Layan" && -f /usr/share/color-schemes/Layan.colors ]] \
    && grep -q '^ColorScheme=VimixDarkDoder' /usr/share/color-schemes/Layan.colors; then
    mkdir -p "${HOME}/.local/share/color-schemes"
    sed 's/^ColorScheme=VimixDarkDoder$/ColorScheme=Layan/' /usr/share/color-schemes/Layan.colors \
      > "${HOME}/.local/share/color-schemes/Layan.colors"
  fi
  plasma-apply-colorscheme "$LAYAN_COLORS" 2>/dev/null || true
  command -v kwriteconfig6 &>/dev/null && kwriteconfig6 --file kdeglobals --group General --key ColorScheme "$LAYAN_COLORS"
else
  echo "WARNING: Could not find an installed Layan color scheme." >&2
fi

if [[ -n "$LAYAN_AURORAE" ]]; then
  # Use Plasma 6's official tool when available (handles KWin 6.8 aurorae.v2 + live reload)
  if [[ -x /usr/lib/plasma-apply-aurorae ]] && /usr/lib/plasma-apply-aurorae "__aurorae__svg__${LAYAN_AURORAE}" 2>/dev/null; then
    :
  elif command -v kwriteconfig6 &>/dev/null; then
    if [[ -f /usr/lib/qt6/plugins/org.kde.kdecoration3/org.kde.kwin.aurorae.v2.so ]]; then
      kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key library org.kde.kwin.aurorae.v2
    else
      kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key library org.kde.kwin.aurorae
    fi
    kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key theme "__aurorae__svg__${LAYAN_AURORAE}"
  fi
fi

if [[ -n "$LAYAN_KVANTUM" ]]; then
  # Ensure ~/.config/Kvantum/<Name>/<Name>.kvconfig exists when packaged inside a parent folder like Layan/LayanDark.kvconfig
  kv_src_dir="$(dirname "$LAYAN_KVANTUM_CFG")"
  if [[ "$(basename "$kv_src_dir")" != "$LAYAN_KVANTUM" ]]; then
    mkdir -p "${HOME}/.config/Kvantum/${LAYAN_KVANTUM}"
    ln -sfn "$LAYAN_KVANTUM_CFG" "${HOME}/.config/Kvantum/${LAYAN_KVANTUM}/${LAYAN_KVANTUM}.kvconfig"
    if [[ -f "${kv_src_dir}/${LAYAN_KVANTUM}.svg" ]]; then
      ln -sfn "${kv_src_dir}/${LAYAN_KVANTUM}.svg" "${HOME}/.config/Kvantum/${LAYAN_KVANTUM}/${LAYAN_KVANTUM}.svg"
    fi
  fi
  set_ini_key "${HOME}/.config/Kvantum/kvantum.kvconfig" "General" "theme" "$LAYAN_KVANTUM"
  if command -v kwriteconfig6 &>/dev/null; then
    kwriteconfig6 --file kdeglobals --group KDE --key widgetStyle kvantum
  fi
else
  echo "WARNING: Could not find an installed Layan Dark Kvantum theme; leaving Qt widget style unchanged." >&2
fi

# Override Layan look-and-feel cursor default with Breeze cursors
command -v plasma-apply-cursortheme &>/dev/null && plasma-apply-cursortheme "$CURSOR_THEME" 2>/dev/null || true
command -v kwriteconfig6 &>/dev/null && kwriteconfig6 --file kcminputrc --group Mouse --key cursorTheme "$CURSOR_THEME"
set_ini_key "${HOME}/.icons/default/index.theme" "Icon Theme" "Inherits" "$CURSOR_THEME"

# Apply icons AFTER look-and-feel so Tela-dark is not overridden by Layan's default icon metadata
if [[ -n "$TELA_ICON" ]]; then
  [[ -x /usr/lib/plasma-changeicons ]] && /usr/lib/plasma-changeicons "$TELA_ICON" 2>/dev/null || true
  command -v kwriteconfig6 &>/dev/null && kwriteconfig6 --file kdeglobals --group Icons --key Theme "$TELA_ICON"
else
  echo "WARNING: Could not find installed 'Tela-dark' icon theme." >&2
fi

# 4. Apply GTK 2 / GTK 3 / GTK 4 / Libadwaita
if command -v gsettings &>/dev/null; then
  gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' 2>/dev/null || true
  [[ -n "$GTK_THEME_NAME" ]] && gsettings set org.gnome.desktop.interface gtk-theme "$GTK_THEME_NAME" 2>/dev/null || true
  [[ -n "$TELA_ICON" ]] && gsettings set org.gnome.desktop.interface icon-theme "$TELA_ICON" 2>/dev/null || true
  gsettings set org.gnome.desktop.interface cursor-theme "$CURSOR_THEME" 2>/dev/null || true
fi

for gtk_ini in "${HOME}/.config/gtk-3.0/settings.ini" "${HOME}/.config/gtk-4.0/settings.ini"; do
  set_ini_key "$gtk_ini" "Settings" "gtk-application-prefer-dark-theme" "1"
  [[ -n "$GTK_THEME_NAME" ]] && set_ini_key "$gtk_ini" "Settings" "gtk-theme-name" "$GTK_THEME_NAME"
  [[ -n "$TELA_ICON" ]] && set_ini_key "$gtk_ini" "Settings" "gtk-icon-theme-name" "$TELA_ICON"
  set_ini_key "$gtk_ini" "Settings" "gtk-cursor-theme-name" "$CURSOR_THEME"
done

if [[ -n "$GTK_THEME_DIR" ]]; then
  if [[ -d "${GTK_THEME_DIR}/gtk-4.0" ]]; then
    mkdir -p "${HOME}/.config/gtk-4.0"
    for item in assets gtk.css gtk-dark.css; do
      if [[ -e "${GTK_THEME_DIR}/gtk-4.0/${item}" ]]; then
        ln -sfn "${GTK_THEME_DIR}/gtk-4.0/${item}" "${HOME}/.config/gtk-4.0/${item}"
      fi
    done
  fi
  if [[ -d "${GTK_THEME_DIR}/gtk-2.0" ]]; then
    cat >"${HOME}/.gtkrc-2.0" <<EOF
gtk-theme-name="${GTK_THEME_NAME}"
gtk-icon-theme-name="${TELA_ICON}"
gtk-cursor-theme-name="${CURSOR_THEME}"
EOF
  fi
else
  echo "WARNING: Could not find an installed Layan GTK theme." >&2
fi

# 5. Rebuild caches & reload KWin if running
command -v kbuildsycoca6 &>/dev/null && kbuildsycoca6 --noincremental 2>/dev/null || true
command -v qdbus6 &>/dev/null && qdbus6 org.kde.KWin /KWin reconfigure 2>/dev/null || true

info "Done! Applied:"
echo "  Global Theme : ${LAYAN_LAF:-not found}"
echo "  Plasma Style : ${LAYAN_DESKTOP:-not found}"
echo "  Color Scheme : ${LAYAN_COLORS:-not found}"
echo "  Window Deco  : ${LAYAN_AURORAE:-not found}"
echo "  Kvantum (Qt) : ${LAYAN_KVANTUM:-not found}"
echo "  Icons        : ${TELA_ICON:-not found}"
echo "  Cursors      : ${CURSOR_THEME}"
echo "  GTK Theme    : ${GTK_THEME_NAME:-not found}"
echo "Log out and back in once so all Plasma, Qt, and GTK apps pick up every change."
