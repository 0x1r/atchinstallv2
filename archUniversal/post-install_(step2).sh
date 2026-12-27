#!/usr/bin/env bash
# Phase 2: KDE Plasma 6, Applications, AUR & Zsh Setup (Run after reboot as normal user)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUDO_DROPIN="/etc/sudoers.d/99-archinstall-nopasswd"

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo -e "\n\033[1;34m==>\033[0m \033[1m$*\033[0m"; }
warn() { echo -e "\n\033[1;33mWARNING:\033[0m $*" >&2; }

ensure_wheel_sudo() {
  # Verify permanent %wheel sudo access exists BEFORE removing NOPASSWD drop-in
  if ! sudo grep -rqsE '^\s*%wheel\s+ALL=\(ALL(:ALL)?\)\s+ALL\b' /etc/sudoers /etc/sudoers.d 2>/dev/null; then
    info "Enabling permanent standard sudo access for wheel group (/etc/sudoers.d/10-wheel)..."
    echo "%wheel ALL=(ALL:ALL) ALL" | sudo tee /etc/sudoers.d/10-wheel >/dev/null
    sudo chmod 440 /etc/sudoers.d/10-wheel
    if ! sudo visudo -cf /etc/sudoers.d/10-wheel >/dev/null; then
      warn "Failed to validate /etc/sudoers.d/10-wheel; keeping ${SUDO_DROPIN} so you are not locked out!"
      sudo rm -f /etc/sudoers.d/10-wheel
      return 1
    fi
  fi
  return 0
}

cleanup_sudoers() {
  if [[ -f "$SUDO_DROPIN" ]]; then
    if ensure_wheel_sudo; then
      info "Restoring standard sudo password prompt..."
      sudo rm -f "$SUDO_DROPIN"
    fi
  fi
}

set_grub_kv_sudo() {
  local key="$1" val="$2" file="/etc/default/grub"
  if sudo grep -qE "^#?\s*${key}=" "$file"; then
    sudo sed -i "s|^#\?\s*${key}=.*|${key}=${val}|" "$file"
  else
    echo "${key}=${val}" | sudo tee -a "$file" >/dev/null
  fi
}

# Ensure temporary NOPASSWD drop-in is removed safely (never locking out wheel sudo)
trap cleanup_sudoers EXIT

[[ $EUID -ne 0 ]] || die "Do not run post-install_(step2).sh as root. Run as your normal user."

read_pkglist() {
  [[ -f "$1" ]] || return 0
  grep -vE '^\s*(#|$)' "$1" | awk '{print $1}'
}

filter_missing_pkgs() {
  [[ $# -gt 0 ]] || return 0
  pacman -T "$@" || true
}

# 1. Sync clock and update system
info "Syncing clock and updating packages..."
sudo timedatectl set-ntp true || warn "timedatectl set-ntp true failed; continuing."
sudo pacman -Syu --noconfirm

# 2. Install official repository packages (KDE Plasma 6 + Apps)
info "Installing KDE Plasma 6 and official repository packages..."
mapfile -t repo_pkgs < <(read_pkglist "${SCRIPT_DIR}/pkglist.txt")
mapfile -t missing_repo < <(filter_missing_pkgs "${repo_pkgs[@]}")
if [[ ${#missing_repo[@]} -gt 0 ]]; then
  info "Skipping $(( ${#repo_pkgs[@]} - ${#missing_repo[@]} )) already-installed package(s); installing ${#missing_repo[@]} missing..."
  sudo pacman -S --noconfirm --needed "${missing_repo[@]}"
else
  info "All official repository packages in pkglist.txt are already installed."
fi

# 3. Install yay (AUR helper)
if ! command -v yay &>/dev/null; then
  info "Installing yay-bin from AUR..."
  tmpdir="$(mktemp -d)"
  if git clone https://aur.archlinux.org/yay-bin.git "${tmpdir}/yay-bin" \
    && (cd "${tmpdir}/yay-bin" && makepkg -si --noconfirm); then
    info "yay-bin installed."
  else
    warn "yay-bin failed to install; AUR packages will be skipped."
  fi
  rm -rf "$tmpdir"
fi

# 4. Install AUR packages (don't abort critical SDDM/GRUB steps if one AUR package fails)
FAILED_AUR=()
if command -v yay &>/dev/null; then
  info "Installing AUR packages..."
  mapfile -t aur_pkgs < <(read_pkglist "${SCRIPT_DIR}/aurlist.txt")
  mapfile -t missing_aur < <(filter_missing_pkgs "${aur_pkgs[@]}")
  if [[ ${#missing_aur[@]} -gt 0 ]]; then
    info "Skipping $(( ${#aur_pkgs[@]} - ${#missing_aur[@]} )) already-installed AUR package(s); installing ${#missing_aur[@]} missing..."
    if ! yay -S --noconfirm --needed "${missing_aur[@]}"; then
      warn "Batch AUR install had errors; retrying individually..."
      for pkg in "${missing_aur[@]}"; do
        yay -S --noconfirm --needed "$pkg" || FAILED_AUR+=("$pkg")
      done
    fi
  else
    info "All AUR packages in aurlist.txt are already installed."
  fi
fi

# 5. Firewall configuration (only open what is needed)
info "Configuring firewalld..."
if systemctl is-active --quiet firewalld; then
  sudo firewall-cmd --permanent --add-service=kdeconnect || warn "Could not add kdeconnect firewall rule."
  sudo firewall-cmd --reload || warn "firewall-cmd --reload failed."
elif command -v firewall-offline-cmd &>/dev/null; then
  sudo firewall-offline-cmd --add-service=kdeconnect || warn "Could not add offline kdeconnect firewall rule."
else
  warn "firewalld is not running; skipping kdeconnect rule."
fi

# 6. Enable SDDM on Wayland (avoids Xorg AddGPUScreen crashes on Optimus laptops)
info "Enabling SDDM..."
if command -v kwin_wayland &>/dev/null; then
  info "Configuring SDDM to use Wayland (kwin_wayland)..."
  sudo mkdir -p /etc/sddm.conf.d
  sudo tee /etc/sddm.conf.d/10-wayland.conf >/dev/null <<'EOF'
[General]
DisplayServer=wayland
GreeterEnvironment=QT_WAYLAND_SHELL_INTEGRATION=layer-shell

[Wayland]
CompositorCommand=kwin_wayland --drm --no-lockscreen --no-global-shortcuts --locale1
EOF
fi
sudo systemctl enable sddm

# 7. Zsh, Oh My Zsh, Plugins & Powerlevel10k
info "Configuring Zsh and Oh My Zsh..."
if [[ ! -d "${HOME}/.oh-my-zsh" ]]; then
  RUNZSH=no CHSH=no sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" \
    || warn "Oh My Zsh install failed (network issue?); skipping."
fi

if [[ -d "${HOME}/.oh-my-zsh" ]]; then
  ZSH_CUSTOM="${ZSH_CUSTOM:-${HOME}/.oh-my-zsh/custom}"

  [[ -d "${ZSH_CUSTOM}/plugins/zsh-autosuggestions" ]] || \
    git clone https://github.com/zsh-users/zsh-autosuggestions "${ZSH_CUSTOM}/plugins/zsh-autosuggestions" \
    || warn "Failed to clone zsh-autosuggestions."

  [[ -d "${ZSH_CUSTOM}/plugins/zsh-syntax-highlighting" ]] || \
    git clone https://github.com/zsh-users/zsh-syntax-highlighting.git "${ZSH_CUSTOM}/plugins/zsh-syntax-highlighting" \
    || warn "Failed to clone zsh-syntax-highlighting."

  [[ -d "${ZSH_CUSTOM}/themes/powerlevel10k" ]] || \
    git clone --depth=1 https://github.com/romkatv/powerlevel10k.git "${ZSH_CUSTOM}/themes/powerlevel10k" \
    || warn "Failed to clone powerlevel10k."

  if [[ -f "${SCRIPT_DIR}/dotfiles/zshrc" ]]; then
    info "Restoring custom zshrc from dotfiles/zshrc..."
    cp "${SCRIPT_DIR}/dotfiles/zshrc" "${HOME}/.zshrc"
    [[ -f "${SCRIPT_DIR}/dotfiles/p10k.zsh" ]] && cp "${SCRIPT_DIR}/dotfiles/p10k.zsh" "${HOME}/.p10k.zsh"
  elif [[ -f "${HOME}/.zshrc" ]]; then
    sed -i 's/^ZSH_THEME=.*/ZSH_THEME="powerlevel10k\/powerlevel10k"/' "${HOME}/.zshrc"
    sed -i 's/^plugins=(.*)/plugins=(git archlinux zsh-syntax-highlighting zsh-autosuggestions)/' "${HOME}/.zshrc"
  fi
fi

if [[ "${SHELL:-}" != "/bin/zsh" && -x /bin/zsh ]]; then
  sudo chsh -s /bin/zsh "$USER" || warn "Could not change shell to /bin/zsh."
fi

# 7b. Restore VS Code settings & extensions if backed up in dotfiles/vscode/
if [[ -d "${SCRIPT_DIR}/dotfiles/vscode" ]]; then
  if [[ -f "${SCRIPT_DIR}/dotfiles/vscode/settings.json" ]]; then
    info "Restoring VS Code settings.json..."
    mkdir -p "${HOME}/.config/Code/User"
    cp "${SCRIPT_DIR}/dotfiles/vscode/settings.json" "${HOME}/.config/Code/User/settings.json"
  fi
  if [[ -f "${SCRIPT_DIR}/dotfiles/vscode/extensions.txt" ]] && command -v code &>/dev/null; then
    info "Installing VS Code extensions..."
    grep -vE '^\s*(#|$)' "${SCRIPT_DIR}/dotfiles/vscode/extensions.txt" | xargs -r -n1 code --install-extension || true
  fi
fi

# 8. Configure /mnt/hdd in /etc/fstab (auto-detects your existing HDD UUID, or prompts for another)
KNOWN_HDD_UUID="6c46cb16-9efb-494b-8bcf-949ee7ce8eec"
if sudo blkid -U "$KNOWN_HDD_UUID" &>/dev/null; then
  info "Detected existing HDD (UUID=${KNOWN_HDD_UUID}), configuring /mnt/hdd in /etc/fstab..."
  sudo mkdir -p /mnt/hdd
  if ! grep -qF "$KNOWN_HDD_UUID" /etc/fstab; then
    echo "UUID=${KNOWN_HDD_UUID}  /mnt/hdd  ext4  defaults,noatime,nofail,x-systemd.device-timeout=10  0 2" | sudo tee -a /etc/fstab >/dev/null
  fi
  sudo mount -a || warn "sudo mount -a reported an error; check /etc/fstab."
  if mountpoint -q /mnt/hdd; then
    sudo chown "${USER}:${USER}" /mnt/hdd
  fi
else
  read -rp "Configure an extra/external hard disk in /etc/fstab (read/write, nofail)? [y/N]: " add_hdd
  if [[ "${add_hdd,,}" == "y" ]]; then
    lsblk -f
    read -rp "Enter partition (e.g., /dev/sdb1) or UUID: " hdd_input
    if [[ -b "$hdd_input" ]]; then
      hdd_uuid="$(sudo blkid -s UUID -o value "$hdd_input" || true)"
      hdd_fstype="$(sudo blkid -s TYPE -o value "$hdd_input" || true)"
    else
      hdd_uuid="$hdd_input"
      read -rp "Enter filesystem type (ext4/ntfs/exfat) [ext4]: " hdd_fstype
      hdd_fstype="${hdd_fstype:-ext4}"
    fi

    if [[ -n "$hdd_uuid" ]]; then
      read -rp "Enter mount point [/mnt/hdd]: " hdd_mount
      hdd_mount="${hdd_mount:-/mnt/hdd}"
      sudo mkdir -p "$hdd_mount"

      case "$hdd_fstype" in
        ntfs|ntfs3)
          fstab_line="UUID=${hdd_uuid}  ${hdd_mount}  ntfs3  defaults,noatime,nofail,x-systemd.device-timeout=10,uid=$(id -u),gid=$(id -g)  0 0"
          ;;
        exfat|vfat)
          fstab_line="UUID=${hdd_uuid}  ${hdd_mount}  ${hdd_fstype}  defaults,noatime,nofail,x-systemd.device-timeout=10,uid=$(id -u),gid=$(id -g)  0 0"
          ;;
        *)
          fstab_line="UUID=${hdd_uuid}  ${hdd_mount}  ${hdd_fstype}  defaults,noatime,nofail,x-systemd.device-timeout=10  0 2"
          ;;
      esac

      if ! grep -qF "$hdd_uuid" /etc/fstab; then
        echo "$fstab_line" | sudo tee -a /etc/fstab >/dev/null
      fi
      sudo mount -a || warn "sudo mount -a reported an error; check /etc/fstab."
      if [[ "$hdd_fstype" == "ext4" ]] && mountpoint -q "$hdd_mount"; then
        sudo chown "${USER}:${USER}" "$hdd_mount"
      fi
      info "Configured ${hdd_mount} in /etc/fstab."
    else
      echo "Skipping fstab: could not determine UUID."
    fi
  fi
fi

# 9. Optional: Legacy NVIDIA driver for Pascal/Maxwell GPUs (e.g., GeForce MX150 / GTX 10xx)
if lspci | grep -qiE 'nvidia.*(GP10|GM10|GM20|GK10|GK20|MX1[0-9]{2}|GTX 10|GTX 9|GT 10)'; then
  read -rp "Legacy NVIDIA GPU (Pascal/Maxwell) detected. Install nvidia-580xx-dkms from AUR? (Choose 'n' for Intel-only battery life) [y/N]: " install_legacy_nv
  if [[ "${install_legacy_nv,,}" == "y" ]]; then
    if command -v yay &>/dev/null; then
      info "Installing nvidia-580xx-dkms, utils, settings, and nvidia-prime..."
      yay -S --noconfirm --needed nvidia-580xx-dkms nvidia-580xx-utils nvidia-580xx-settings
      sudo pacman -S --noconfirm --needed nvidia-prime
      if [[ -f /etc/default/grub ]] && ! grep -q "nvidia_drm.modeset=1" /etc/default/grub; then
        sudo sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 nvidia_drm.modeset=1"/' /etc/default/grub
      fi
      sudo mkinitcpio -P
    else
      warn "yay is not available; skipping nvidia-580xx-dkms."
    fi
  fi
fi

# 10. Refresh GRUB so os-prober detects other OSes on the live booted system
if [[ ! -d /boot/efi ]] || ! mountpoint -q /boot/efi; then
  warn "/boot/efi is NOT currently mounted! Check /etc/fstab and your EFI partition."
elif [[ ! -f /boot/efi/EFI/Arch/grubx64.efi && ! -f /boot/efi/EFI/GRUB/grubx64.efi && ! -f /boot/efi/EFI/BOOT/BOOTX64.EFI ]]; then
  warn "No GRUB EFI binary found under /boot/efi/EFI/{Arch,GRUB,BOOT}! Re-run grub-install before rebooting."
fi

if [[ -f /etc/default/grub && -d /boot/grub ]] && command -v grub-mkconfig &>/dev/null; then
  info "Ensuring GRUB menu visibility and os-prober are enabled..."
  set_grub_kv_sudo "GRUB_DISABLE_OS_PROBER" "false"
  set_grub_kv_sudo "GRUB_TIMEOUT_STYLE" "menu"
  set_grub_kv_sudo "GRUB_TIMEOUT" "5"
  if command -v os-prober &>/dev/null; then
    info "Probing for other OSes with os-prober..."
    sudo os-prober || true
  fi
  sudo grub-mkconfig -o /boot/grub/grub.cfg
  if [[ -f /boot/grub/grub.cfg ]] && grep -q "vmlinuz-linux" /boot/grub/grub.cfg; then
    info "Verified /boot/grub/grub.cfg contains Arch Linux boot entries."
  else
    warn "/boot/grub/grub.cfg does NOT contain a vmlinuz-linux entry! Check /boot before rebooting."
  fi
else
  warn "GRUB config/tools missing (/etc/default/grub, /boot/grub, or grub-mkconfig) — bootloader was NOT refreshed!"
fi

if [[ ${#FAILED_AUR[@]} -gt 0 ]]; then
  warn "Some AUR packages failed to install: ${FAILED_AUR[*]}"
  echo "You can retry later with: yay -S ${FAILED_AUR[*]}"
fi

info "Post-installation complete!"
echo "Reboot (or run 'sudo systemctl start sddm') to launch KDE Plasma."
echo "Optional: Run '${SCRIPT_DIR}/install-vm.sh' if you want QEMU/KVM + virt-manager."
