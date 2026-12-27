#!/usr/bin/env bash
# Phase 1: Adaptive, Zero-Bloat Arch Linux Base Installation (Run from Live ISO as root)
set -euo pipefail

# --- Configuration Defaults (override via env vars, e.g. TIMEZONE=UTC ./install.sh) ---
TIMEZONE="${TIMEZONE:-Asia/Kolkata}"
LOCALE="${LOCALE:-en_US.UTF-8}"
KEYMAP="${KEYMAP:-us}"
SWAP_SIZE="${SWAP_SIZE:-8G}"

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo -e "\n\033[1;34m==>\033[0m \033[1m$*\033[0m"; }

detect_cpu_ucode() {
  if grep -q "AuthenticAMD" /proc/cpuinfo; then
    echo "amd-ucode"
  elif grep -q "GenuineIntel" /proc/cpuinfo; then
    echo "intel-ucode"
  fi
}

# ==============================================================================
# PART 1: Live ISO Setup, Partitioning & Pacstrap
# ==============================================================================
part1() {
  [[ $EUID -eq 0 ]] || die "Run this script as root from the Arch Live ISO."
  [[ -d /sys/firmware/efi/efivars ]] || die "UEFI mode is required."

  clear
  info "Starting Adaptive Arch Linux Base Installation"
  lsblk -d -o NAME,SIZE,MODEL

  read -rp "Update Live ISO mirrorlist with reflector before installing? [y/N]: " reflect
  if [[ "${reflect,,}" == "y" ]]; then
    info "Updating mirrorlist..."
    reflector --latest 15 --protocol https --sort rate --save /etc/pacman.d/mirrorlist
  fi

  # Enable Color, ILoveCandy, and ParallelDownloads on Live ISO
  sed -i 's/^#Color/Color/' /etc/pacman.conf
  sed -i 's/^#ParallelDownloads = .*/ParallelDownloads = 15/' /etc/pacman.conf

  info "Syncing keyring and clock..."
  loadkeys "$KEYMAP"
  timedatectl set-ntp true
  pacman -Sy --noconfirm archlinux-keyring

  echo ""
  lsblk -d -o NAME,SIZE,TYPE,MODEL
  read -rp "Do you want to open cfdisk to partition a disk? [y/N]: " run_cfdisk
  if [[ "${run_cfdisk,,}" == "y" ]]; then
    read -rp "Enter WHOLE disk to partition (e.g., /dev/nvme0n1 or /dev/sda — NOT a partition): " drive
    [[ -b "$drive" ]] || die "Invalid block device: $drive"
    [[ "$(lsblk -no TYPE "$drive" | head -n1)" == "disk" ]] || die "$drive is a partition, not a whole disk! Pass e.g. /dev/sda instead."
    echo "Note: Create an EFI partition (if not dual-booting) and a Linux root partition."
    read -rp "Press Enter to open cfdisk on $drive..."
    cfdisk "$drive"
  fi

  clear
  lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT
  echo ""
  read -rp "Enter Linux root partition (e.g., /dev/sda2 or /dev/nvme0n1p2): " root_part
  [[ -b "$root_part" ]] || die "Invalid partition: $root_part"

  read -rp "Did you create a NEW EFI partition to format? (Choose 'n' if reusing existing EFI like /dev/nvme0n1p2) [y/N]: " fmt_efi
  read -rp "Enter EFI partition (e.g., /dev/nvme0n1p2, or leave blank to skip): " efi_part
  if [[ -n "$efi_part" ]]; then
    [[ -b "$efi_part" ]] || die "Invalid EFI partition: $efi_part"
    [[ "$root_part" != "$efi_part" ]] || die "Root and EFI partitions cannot be the same."
  fi

  info "Formatting root partition ($root_part) as ext4..."
  mkfs.ext4 -F "$root_part"

  if [[ -n "$efi_part" && "${fmt_efi,,}" == "y" ]]; then
    info "Formatting EFI partition ($efi_part) as FAT32..."
    mkfs.vfat -F 32 "$efi_part"
  fi

  info "Mounting partitions..."
  mount -o noatime "$root_part" /mnt
  if [[ -n "$efi_part" ]]; then
    mkdir -p /mnt/boot/efi
    mount "$efi_part" /mnt/boot/efi
  fi

  local ucode_pkg
  ucode_pkg="$(detect_cpu_ucode)"
  info "Installing base system via pacstrap (CPU microcode: ${ucode_pkg:-none})..."
  # shellcheck disable=SC2086
  pacstrap -K /mnt base base-devel linux linux-headers linux-firmware $ucode_pkg git vim networkmanager pciutils

  info "Generating /etc/fstab (with noatime on /)..."
  genfstab -U /mnt >> /mnt/etc/fstab
  sed -i 's/\srelatime/ noatime/g' /mnt/etc/fstab

  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  cp -r "$script_dir" /mnt/root/archUniversal
  chmod +x "/mnt/root/archUniversal/install_(step1).sh" "/mnt/root/archUniversal/post-install_(step2).sh" /mnt/root/archUniversal/install-vm.sh

  info "Entering chroot for Phase 1 Part 2..."
  arch-chroot /mnt "/root/archUniversal/install_(step1).sh" --chroot

  info "Base installation complete! Run 'umount -R /mnt && reboot'."
  info "After reboot, log in as your user and run: ~/archUniversal/post-install_(step2).sh"
}

# ==============================================================================
# PART 2: Inside Chroot Configuration
# ==============================================================================
part2_chroot() {
  clear
  info "Configuring system inside chroot..."

  # Optimize pacman.conf (no multilib, Color + ILoveCandy + ParallelDownloads)
  sed -i 's/^#Color/Color/' /etc/pacman.conf
  grep -q '^ILoveCandy' /etc/pacman.conf || sed -i '/^Color/a ILoveCandy' /etc/pacman.conf
  sed -i 's/^#ParallelDownloads = .*/ParallelDownloads = 15/' /etc/pacman.conf

  # Optimize makepkg.conf to use all CPU cores for AUR builds
  sed -i "s/^#MAKEFLAGS=.*/MAKEFLAGS=\"-j$(nproc)\"/" /etc/makepkg.conf

  # Timezone & Locale
  ln -sf "/usr/share/zoneinfo/${TIMEZONE}" /etc/localtime
  hwclock --systohc
  sed -i "s/^#${LOCALE}/${LOCALE}/" /etc/locale.gen
  locale-gen
  echo "LANG=${LOCALE}" > /etc/locale.conf
  echo "KEYMAP=${KEYMAP}" > /etc/vconsole.conf

  # Hostname
  read -rp "Enter hostname: " hostname
  [[ -n "$hostname" ]] || die "Hostname cannot be empty."
  echo "$hostname" > /etc/hostname
  cat > /etc/hosts <<EOF
127.0.0.1   localhost
::1         localhost
127.0.1.1   ${hostname}.localdomain ${hostname}
EOF

  # ZRAM compressed swap (fast in-memory swap)
  info "Configuring ZRAM (zstd)..."
  pacman -S --noconfirm --needed zram-generator
  cat > /etc/systemd/zram-generator.conf <<EOF
[zram0]
zram-size = min(ram / 2, 8192)
compression-algorithm = zstd
EOF

  # Optional disk swapfile
  read -rp "Also create an ${SWAP_SIZE} disk swapfile (only needed for hibernation)? [y/N]: " use_swapfile
  if [[ "${use_swapfile,,}" == "y" ]]; then
    info "Creating ${SWAP_SIZE} swapfile..."
    mkswap -U clear --size "$SWAP_SIZE" --file /swapfile
    swapon /swapfile
    echo "/swapfile   none   swap   defaults   0 0" >> /etc/fstab
  fi

  # Auto-detect GPUs via lspci
  local gpu_info has_intel=0 has_nvidia=0 has_nvidia_legacy=0 has_amd=0
  gpu_info="$(lspci | grep -iE 'vga|3d|display' || true)"
  if echo "$gpu_info" | grep -qi "intel"; then has_intel=1; fi
  if echo "$gpu_info" | grep -qi "nvidia"; then
    if echo "$gpu_info" | grep -qiE 'GP10|GM10|GM20|GK10|GK20|MX1[0-9]{2}|GTX 10|GTX 9|GT 10'; then
      has_nvidia_legacy=1
    else
      has_nvidia=1
    fi
  fi
  if echo "$gpu_info" | grep -qiE '\b(amd|ati|radeon)\b'; then has_amd=1; fi

  local gpu_pkgs=() mkinit_mods=() extra_pkgs=() extra_svcs=()
  if [[ $has_intel -eq 1 ]]; then
    gpu_pkgs+=(mesa vulkan-intel vulkan-icd-loader intel-media-driver libva-utils)
    mkinit_mods+=(i915)
  fi
  if [[ $has_amd -eq 1 ]]; then
    gpu_pkgs+=(mesa vulkan-radeon vulkan-icd-loader)
    mkinit_mods+=(amdgpu)
  fi
  if [[ $has_nvidia -eq 1 ]]; then
    gpu_pkgs+=(nvidia-open nvidia-utils nvidia-settings)
    if [[ $has_intel -eq 1 || $has_amd -eq 1 ]]; then
      gpu_pkgs+=(nvidia-prime)
    fi
    mkinit_mods+=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)
  elif [[ $has_nvidia_legacy -eq 1 ]]; then
    info "Legacy NVIDIA GPU (Pascal/Maxwell or older) detected — skipping nvidia-open (unsupported). You can install nvidia-580xx-dkms in post-install.sh."
  fi

  if grep -q "GenuineIntel" /proc/cpuinfo; then
    extra_pkgs+=(thermald)
    extra_svcs+=(thermald)
  fi

  info "Detected GPU(s) — Intel:${has_intel} AMD:${has_amd} NVIDIA-Open:${has_nvidia} NVIDIA-Legacy:${has_nvidia_legacy}"
  info "Installing bootloader, networking, audio, power, and detected GPU drivers..."
  pacman -S --noconfirm --needed \
    grub efibootmgr os-prober mtools dosfstools ntfs-3g \
    pacman-contrib reflector rsync openssh avahi nss-mdns \
    bluez bluez-utils firewalld power-profiles-daemon acpid \
    pipewire pipewire-alsa pipewire-pulse pipewire-jack sof-firmware \
    "${extra_pkgs[@]}" "${gpu_pkgs[@]}"

  # Configure mkinitcpio modules for detected GPUs
  if [[ ${#mkinit_mods[@]} -gt 0 ]]; then
    sed -i "s/^MODULES=(.*)/MODULES=(${mkinit_mods[*]})/" /etc/mkinitcpio.conf
  fi
  mkinitcpio -P

  # Configure GRUB (with os-prober, and nvidia-drm modeset only if NVIDIA is present)
  info "Installing GRUB bootloader..."
  if grep -qE '^#?\s*GRUB_DISABLE_OS_PROBER=' /etc/default/grub; then
    sed -i 's/^#\?\s*GRUB_DISABLE_OS_PROBER=.*/GRUB_DISABLE_OS_PROBER=false/' /etc/default/grub
  else
    echo "GRUB_DISABLE_OS_PROBER=false" >> /etc/default/grub
  fi
  if [[ $has_nvidia -eq 1 ]]; then
    sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 nvidia_drm.modeset=1 nvidia_drm.fbdev=1"/' /etc/default/grub
  fi

  if mountpoint -q /boot/efi; then
    grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=GRUB
    info "Probing for other operating systems..."
    os-prober || true
    grub-mkconfig -o /boot/grub/grub.cfg
  else
    info "Skipping grub-install (/boot/efi is not mounted). Run grub-mkconfig on your main OS if dual-booting."
  fi

  # Enable systemd services
  info "Enabling system services..."
  systemctl enable \
    NetworkManager \
    systemd-timesyncd \
    bluetooth \
    sshd \
    avahi-daemon \
    power-profiles-daemon \
    firewalld \
    acpid \
    fstrim.timer \
    paccache.timer \
    "${extra_svcs[@]}"

  # Root password
  info "Set root password:"
  passwd

  # Create user
  read -rp "Enter new username (lowercase): " username
  [[ "$username" =~ ^[a-z_][a-z0-9_-]*$ ]] || die "Invalid username: $username"
  useradd -m -G wheel -s /bin/bash "$username"
  info "Set password for $username:"
  passwd "$username"

  # Safe temporary passwordless sudo drop-in (removed automatically by post-install.sh)
  echo "%wheel ALL=(ALL:ALL) NOPASSWD: ALL" > /etc/sudoers.d/99-archinstall-nopasswd
  chmod 440 /etc/sudoers.d/99-archinstall-nopasswd

  # Install yay-bin as the new user during base install
  info "Installing yay-bin (AUR helper) as ${username}..."
  su - "$username" -c '
    set -euo pipefail
    tmpdir="$(mktemp -d)"
    git clone https://aur.archlinux.org/yay-bin.git "${tmpdir}/yay-bin"
    cd "${tmpdir}/yay-bin"
    makepkg -si --noconfirm
    rm -rf "$tmpdir"
  ' || echo "WARNING: yay-bin install failed in chroot; post-install.sh will retry."

  # Copy repo to user's home for Phase 2 after reboot
  cp -r /root/archUniversal "/home/${username}/archUniversal"
  chown -R "${username}:${username}" "/home/${username}/archUniversal"
}

if [[ "${1:-}" == "--chroot" ]]; then
  part2_chroot
else
  part1
fi
