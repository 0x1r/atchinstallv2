#!/usr/bin/env bash
# Phase 2: KDE Plasma 6, Applications, AUR & Zsh Setup (Run after reboot as normal user)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUDO_DROPIN="/etc/sudoers.d/99-archinstall-nopasswd"

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo -e "\n\033[1;34m==>\033[0m \033[1m$*\033[0m"; }

cleanup_sudoers() {
  if [[ -f "$SUDO_DROPIN" ]]; then
    info "Restoring standard sudo password prompt..."
    sudo rm -f "$SUDO_DROPIN"
  fi
}

trap cleanup_sudoers EXIT

[[ $EUID -ne 0 ]] || die "Do not run post-install.sh as root. Run as your normal user."

read_pkglist() {
  grep -vE '^\s*(#|$)' "$1" | awk '{print $1}'
}

# 1. Sync clock and update system
info "Syncing clock and updating packages..."
sudo timedatectl set-ntp true
sudo pacman -Syu --noconfirm

# 2. Install official repository packages (KDE Plasma 6 + Apps)
info "Installing KDE Plasma 6 and official repository packages..."
mapfile -t repo_pkgs < <(read_pkglist "${SCRIPT_DIR}/pkglist.txt")
sudo pacman -S --noconfirm --needed "${repo_pkgs[@]}"

# 3. Install yay (AUR helper)
if ! command -v yay &>/dev/null; then
  info "Installing yay-bin from AUR..."
  tmpdir="$(mktemp -d)"
  git clone https://aur.archlinux.org/yay-bin.git "${tmpdir}/yay-bin"
  (cd "${tmpdir}/yay-bin" && makepkg -si --noconfirm)
  rm -rf "$tmpdir"
fi

# 4. Install AUR packages
info "Installing AUR packages..."
mapfile -t aur_pkgs < <(read_pkglist "${SCRIPT_DIR}/aurlist.txt")
yay -S --noconfirm --needed "${aur_pkgs[@]}"

# 5. Firewall configuration (only open what is needed)
info "Configuring firewalld..."
sudo firewall-cmd --permanent --add-service=kdeconnect || true
sudo firewall-cmd --reload

# 6. Enable SDDM (Display Manager)
info "Enabling SDDM..."
sudo systemctl enable sddm

# 7. Zsh, Oh My Zsh, Plugins & Powerlevel10k
info "Configuring Zsh and Oh My Zsh..."
if [[ ! -d "${HOME}/.oh-my-zsh" ]]; then
  RUNZSH=no CHSH=no sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)"
fi

ZSH_CUSTOM="${ZSH_CUSTOM:-${HOME}/.oh-my-zsh/custom}"

[[ -d "${ZSH_CUSTOM}/plugins/zsh-autosuggestions" ]] || \
  git clone https://github.com/zsh-users/zsh-autosuggestions "${ZSH_CUSTOM}/plugins/zsh-autosuggestions"

[[ -d "${ZSH_CUSTOM}/plugins/zsh-syntax-highlighting" ]] || \
  git clone https://github.com/zsh-users/zsh-syntax-highlighting.git "${ZSH_CUSTOM}/plugins/zsh-syntax-highlighting"

[[ -d "${ZSH_CUSTOM}/themes/powerlevel10k" ]] || \
  git clone --depth=1 https://github.com/romkatv/powerlevel10k.git "${ZSH_CUSTOM}/themes/powerlevel10k"

if [[ -f "${SCRIPT_DIR}/dotfiles/zshrc" ]]; then
  info "Restoring custom zshrc from dotfiles/zshrc..."
  cp "${SCRIPT_DIR}/dotfiles/zshrc" "${HOME}/.zshrc"
  [[ -f "${SCRIPT_DIR}/dotfiles/p10k.zsh" ]] && cp "${SCRIPT_DIR}/dotfiles/p10k.zsh" "${HOME}/.p10k.zsh"
elif [[ -f "${HOME}/.zshrc" ]]; then
  sed -i 's/^ZSH_THEME=.*/ZSH_THEME="powerlevel10k\/powerlevel10k"/' "${HOME}/.zshrc"
  sed -i 's/^plugins=(.*)/plugins=(git archlinux zsh-syntax-highlighting zsh-autosuggestions)/' "${HOME}/.zshrc"
fi

if [[ "$SHELL" != "/bin/zsh" ]]; then
  sudo chsh -s /bin/zsh "$USER"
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
  if ! grep -q "$KNOWN_HDD_UUID" /etc/fstab; then
    echo "UUID=${KNOWN_HDD_UUID}  /mnt/hdd  ext4  defaults,noatime,nofail,x-systemd.device-timeout=10  0 2" | sudo tee -a /etc/fstab >/dev/null
  fi
  sudo mount -a || true
  sudo chown "${USER}:${USER}" /mnt/hdd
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

    if ! grep -q "$hdd_uuid" /etc/fstab; then
      echo "$fstab_line" | sudo tee -a /etc/fstab >/dev/null
    fi
    sudo mount -a || true
    if [[ "$hdd_fstype" == "ext4" ]]; then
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
    info "Installing nvidia-580xx-dkms, utils, settings, and nvidia-prime..."
    yay -S --noconfirm --needed nvidia-580xx-dkms nvidia-580xx-utils nvidia-580xx-settings
    sudo pacman -S --noconfirm --needed nvidia-prime
    if ! grep -q "nvidia_drm.modeset=1" /etc/default/grub; then
      sudo sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 nvidia_drm.modeset=1"/' /etc/default/grub
    fi
    sudo mkinitcpio -P
  fi
fi

# 10. Refresh GRUB so os-prober detects other OSes on the live booted system
if [[ -f /boot/grub/grub.cfg ]] && command -v os-prober &>/dev/null; then
  info "Refreshing GRUB configuration (detecting other OSes with os-prober)..."
  sudo os-prober || true
  sudo grub-mkconfig -o /boot/grub/grub.cfg
fi

info "Post-installation complete!"
echo "Reboot (or run 'sudo systemctl start sddm') to launch KDE Plasma."
echo "Optional: Run '${SCRIPT_DIR}/install-vm.sh' if you want QEMU/KVM + virt-manager."
