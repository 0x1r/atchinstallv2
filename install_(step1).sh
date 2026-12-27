#!/usr/bin/env bash
# Phase 1: Base Arch Linux Installation (Run from Live ISO as root)
set -euo pipefail

# --- Configuration Defaults ---
TIMEZONE="${TIMEZONE:-Asia/Kolkata}"
LOCALE="${LOCALE:-en_US.UTF-8}"
KEYMAP="${KEYMAP:-us}"
SWAP_SIZE="${SWAP_SIZE:-8G}"

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo -e "\n\033[1;34m==>\033[0m \033[1m$*\033[0m"; }

# ==============================================================================
# PART 1: Live ISO Setup, Partitioning & Pacstrap
# ==============================================================================
part1() {
  [[ $EUID -eq 0 ]] || die "Run this script as root from the Arch Live ISO."
  [[ -d /sys/firmware/efi/efivars ]] || die "UEFI mode is required."

  clear
  info "Starting Arch Linux Base Installation"
  lsblk -d -o NAME,SIZE,MODEL

  read -rp "Update mirrorlist with reflector? [y/N]: " reflect
  if [[ "${reflect,,}" == "y" ]]; then
    info "Updating mirrorlist..."
    reflector --latest 20 --protocol https --sort rate --save /etc/pacman.d/mirrorlist
  fi

  # Enable parallel downloads on live ISO
  sed -i 's/^#ParallelDownloads = .*/ParallelDownloads = 15/' /etc/pacman.conf

  info "Syncing keyring and clock..."
  loadkeys "$KEYMAP"
  timedatectl set-ntp true
  pacman -Sy --noconfirm archlinux-keyring

  echo ""
  lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT
  read -rp "Enter target drive to partition (e.g., /dev/nvme0n1 or /dev/sda): " drive
  [[ -b "$drive" ]] || die "Invalid block device: $drive"

  echo "Note: Create an EFI partition (if not dual-booting) and a Linux root partition."
  echo "Swap will be created automatically as a ${SWAP_SIZE} swapfile."
  read -rp "Press Enter to open cfdisk on $drive..."
  cfdisk "$drive"

  clear
  lsblk -o NAME,SIZE,TYPE,FSTYPE "$drive"
  read -rp "Enter Linux root partition (e.g., /dev/nvme0n1p2): " root_part
  [[ -b "$root_part" ]] || die "Invalid partition: $root_part"

  read -rp "Enter EFI partition (e.g., /dev/nvme0n1p1): " efi_part
  [[ -b "$efi_part" ]] || die "Invalid partition: $efi_part"
  [[ "$root_part" != "$efi_part" ]] || die "Root and EFI partitions cannot be the same."

  read -rp "Format EFI partition ($efi_part) as FAT32? (Choose 'n' if dual-booting with existing EFI) [y/N]: " fmt_efi

  info "Formatting root partition ($root_part) as ext4..."
  mkfs.ext4 -F "$root_part"

  if [[ "${fmt_efi,,}" == "y" ]]; then
    info "Formatting EFI partition ($efi_part) as FAT32..."
    mkfs.vfat -F 32 "$efi_part"
  fi

  info "Mounting partitions..."
  mount -o noatime "$root_part" /mnt
  mkdir -p /mnt/boot/efi
  mount "$efi_part" /mnt/boot/efi

  info "Installing base system via pacstrap..."
  pacstrap -K /mnt base base-devel linux linux-headers linux-firmware intel-ucode git vim networkmanager pciutils

  info "Generating /etc/fstab (with noatime on /)..."
  genfstab -U /mnt >> /mnt/etc/fstab
  sed -i 's/\srelatime/ noatime/g' /mnt/etc/fstab

  # Copy repo into /mnt/root/archinstall-v2 for chroot & post-install
  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  cp -r "$script_dir" /mnt/root/archinstall-v2
  chmod +x "/mnt/root/archinstall-v2/install_(step1).sh" "/mnt/root/archinstall-v2/post-install_(step2).sh"

  info "Entering chroot for Phase 1 Part 2..."
  arch-chroot /mnt "/root/archinstall-v2/install_(step1).sh" --chroot

  info "Base installation complete! You can now run 'umount -R /mnt && reboot'."
  info "After reboot, log in as your user and run: ~/archinstall-v2/post-install_(step2).sh"
}

# ==============================================================================
# PART 2: Inside Chroot Configuration
# ==============================================================================
part2_chroot() {
  clear
  info "Configuring system inside chroot..."

  sed -i 's/^#ParallelDownloads = .*/ParallelDownloads = 15/' /etc/pacman.conf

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

  # ZRAM compressed swap (optimal for 20GB RAM + NVMe)
  info "Configuring ZRAM (zstd)..."
  pacman -S --noconfirm --needed zram-generator
  cat > /etc/systemd/zram-generator.conf <<EOF
[zram0]
zram-size = min(ram / 2, 8192)
compression-algorithm = zstd
EOF

  # Optional disk swapfile (only needed for hibernation)
  read -rp "Also create an ${SWAP_SIZE} disk swapfile (only needed for hibernation)? [y/N]: " use_swapfile
  if [[ "${use_swapfile,,}" == "y" ]]; then
    info "Creating ${SWAP_SIZE} swapfile..."
    mkswap -U clear --size "$SWAP_SIZE" --file /swapfile
    swapon /swapfile
    echo "/swapfile   none   swap   defaults   0 0" >> /etc/fstab
  fi

  # Core networking, bootloader, audio, thermal, and Intel UHD 620 GPU packages
  # (MX150 is Pascal GP108M — unsupported by nvidia-open; optional nvidia-580xx-dkms in post-install.sh)
  info "Installing bootloader, networking, audio, thermal, and Intel GPU drivers..."
  pacman -S --noconfirm --needed \
    grub efibootmgr os-prober mtools dosfstools ntfs-3g \
    pacman-contrib reflector rsync openssh avahi nss-mdns \
    bluez bluez-utils firewalld power-profiles-daemon thermald acpid \
    pipewire pipewire-alsa pipewire-pulse pipewire-jack sof-firmware \
    mesa vulkan-intel vulkan-icd-loader intel-media-driver libva-utils

  # Configure mkinitcpio for Intel UHD 620
  sed -i 's/^MODULES=(.*)/MODULES=(i915)/' /etc/mkinitcpio.conf
  mkinitcpio -P

  # Configure GRUB (with os-prober)
  info "Installing GRUB bootloader..."
  if grep -qE '^#?\s*GRUB_DISABLE_OS_PROBER=' /etc/default/grub; then
    sed -i 's/^#\?\s*GRUB_DISABLE_OS_PROBER=.*/GRUB_DISABLE_OS_PROBER=false/' /etc/default/grub
  else
    echo "GRUB_DISABLE_OS_PROBER=false" >> /etc/default/grub
  fi

  grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=GRUB
  info "Probing for other operating systems..."
  os-prober || true
  grub-mkconfig -o /boot/grub/grub.cfg

  # Enable systemd services (power-profiles-daemon + thermald + fstrim.timer for NVMe/laptop)
  info "Enabling system services..."
  systemctl enable \
    NetworkManager \
    systemd-timesyncd \
    bluetooth \
    sshd \
    avahi-daemon \
    reflector.timer \
    power-profiles-daemon \
    thermald \
    firewalld \
    acpid \
    fstrim.timer \
    paccache.timer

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
  cp -r /root/archinstall-v2 "/home/${username}/archinstall-v2"
  chown -R "${username}:${username}" "/home/${username}/archinstall-v2"
}

if [[ "${1:-}" == "--chroot" ]]; then
  part2_chroot
else
  part1
fi
