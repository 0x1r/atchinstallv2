#!/usr/bin/env bash
# Phase 1: Adaptive, Zero-Bloat Arch Linux Base Installation (Run from Live ISO as root)
set -euo pipefail

# --- Configuration Defaults (override via env vars, e.g. TIMEZONE=UTC ./install.sh) ---
TIMEZONE="${TIMEZONE:-Asia/Kolkata}"
LOCALE="${LOCALE:-en_US.UTF-8}"
KEYMAP="${KEYMAP:-us}"
SWAP_SIZE="${SWAP_SIZE:-8G}"
BOOTLOADER_ID="${BOOTLOADER_ID:-Arch}"
ESP_GPT_GUID="c12a7328-f81f-11d2-ba4b-00a0c93ec93b"
MSR_GPT_GUID="e3c9e316-0b5c-4db8-817d-f92df00215ae"

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo -e "\n\033[1;34m==>\033[0m \033[1m$*\033[0m"; }
warn() { echo -e "\n\033[1;33mWARNING:\033[0m $*" >&2; }

detect_cpu_ucode() {
  if grep -q "AuthenticAMD" /proc/cpuinfo; then
    echo "amd-ucode"
  elif grep -q "GenuineIntel" /proc/cpuinfo; then
    echo "intel-ucode"
  fi
}

is_esp_parttype() {
  local pt="${1,,}"
  [[ "$pt" == "$ESP_GPT_GUID" || "$pt" == "0xef" ]]
}

check_secure_boot() {
  local sb_file sb_val
  for sb_file in /sys/firmware/efi/efivars/SecureBoot-*; do
    if [[ -r "$sb_file" ]]; then
      sb_val="$(od -An -t u1 -j 4 -N 1 "$sb_file" 2>/dev/null | tr -d '[:space:]' || true)"
      if [[ "$sb_val" == "1" ]]; then
        warn "Secure Boot appears to be ENABLED in UEFI firmware!"
        warn "Arch Linux's default GRUB binary is unsigned and will NOT boot with Secure Boot enabled."
        warn "Disable Secure Boot in your UEFI/BIOS settings if Arch fails to appear or boot."
      fi
      return 0
    fi
  done
}

set_grub_kv() {
  local key="$1" val="$2" file="/etc/default/grub"
  if grep -qE "^#?\s*${key}=" "$file"; then
    sed -i "s|^#\?\s*${key}=.*|${key}=${val}|" "$file"
  else
    echo "${key}=${val}" >> "$file"
  fi
}

find_efi_bootnum() {
  local id="$1"
  efibootmgr 2>/dev/null | awk -v id="$id" -F'\t' '
    tolower($1) ~ "^boot[0-9a-f]{4}[* ] " tolower(id) "$" {
      match($1, /[0-9A-Fa-f]{4}/)
      print substr($1, RSTART, RLENGTH)
      exit
    }
  ' || true
}

# ==============================================================================
# PART 1: Live ISO Setup, Partitioning & Pacstrap
# ==============================================================================
part1() {
  [[ $EUID -eq 0 ]] || die "Run this script as root from the Arch Live ISO."
  [[ -d /sys/firmware/efi/efivars ]] || die "UEFI mode is required. Boot the Live ISO in UEFI mode (not Legacy/CSM)."

  check_secure_boot

  if mountpoint -q /mnt; then
    warn "/mnt is already mounted from a previous attempt."
    read -rp "Unmount /mnt recursively before continuing? [y/N]: " do_umount
    if [[ "${do_umount,,}" == "y" ]]; then
      umount -R /mnt
    else
      die "Please unmount /mnt manually (umount -R /mnt) before re-running."
    fi
  fi

  clear
  info "Starting Adaptive Arch Linux Base Installation"
  lsblk -d -o NAME,SIZE,MODEL

  read -rp "Update Live ISO mirrorlist with reflector before installing? [y/N]: " reflect
  if [[ "${reflect,,}" == "y" ]]; then
    info "Updating mirrorlist..."
    reflector --latest 15 --protocol https --sort rate --save /etc/pacman.d/mirrorlist \
      || warn "reflector failed; continuing with existing Live ISO mirrorlist."
  fi

  # Enable Color, ILoveCandy, and ParallelDownloads on Live ISO
  sed -i 's/^#Color/Color/' /etc/pacman.conf
  sed -i 's/^#ParallelDownloads = .*/ParallelDownloads = 15/' /etc/pacman.conf

  info "Syncing keyring and clock..."
  loadkeys "$KEYMAP"
  timedatectl set-ntp true || warn "timedatectl set-ntp true failed; verify system clock if PGP errors occur."
  pacman -Sy --noconfirm archlinux-keyring

  echo ""
  lsblk -d -o NAME,SIZE,TYPE,MODEL
  read -rp "Do you want to open cfdisk to partition a disk? [y/N]: " run_cfdisk
  if [[ "${run_cfdisk,,}" == "y" ]]; then
    read -rp "Enter WHOLE disk to partition (e.g., /dev/nvme0n1 or /dev/sda — NOT a partition): " drive
    [[ -b "$drive" ]] || die "Invalid block device: $drive"
    [[ "$(lsblk -dn -o TYPE "$drive" | head -n1)" == "disk" ]] || die "$drive is a partition, not a whole disk! Pass e.g. /dev/sda instead."
    echo "Note: Create an EFI System partition (type 'EFI System', >=512M, if not dual-booting) and a Linux root partition."
    read -rp "Press Enter to open cfdisk on $drive..."
    cfdisk "$drive"
    partprobe "$drive" 2>/dev/null || true
    udevadm settle 2>/dev/null || true
  fi

  clear
  info "Available partitions across ALL drives:"
  lsblk -o NAME,PATH,SIZE,TYPE,FSTYPE,PARTTYPENAME,LABEL,MOUNTPOINT
  echo ""

  local detected_esps=() part_path part_pt part_type
  while read -r part_path part_pt; do
    if [[ -n "$part_path" ]] && is_esp_parttype "${part_pt:-}"; then
      detected_esps+=("$part_path")
    fi
  done < <(lsblk -rnpo PATH,PARTTYPE)

  if [[ ${#detected_esps[@]} -gt 0 ]]; then
    info "Detected EFI System Partition(s): ${detected_esps[*]}"
  else
    warn "No partition with EFI System Partition type (GUID ${ESP_GPT_GUID}) was detected!"
    warn "Make sure your EFI partition type is set to 'EFI System' in cfdisk before continuing."
  fi

  local root_part=""
  while true; do
    read -rp "Enter Linux root partition (e.g., /dev/sda2 or /dev/nvme0n1p2): " root_part
    if [[ ! -b "$root_part" ]]; then
      warn "Invalid block device: $root_part"
      continue
    fi
    part_type="$(lsblk -dn -o TYPE "$root_part" | head -n1)"
    if [[ "$part_type" != "part" ]]; then
      warn "$root_part is type '$part_type', not a partition ('part'). Refusing to format a whole disk."
      continue
    fi
    break
  done

  local efi_part="" fmt_efi="n" skip_bootloader=0 default_efi="" efi_fstype="" efi_parttype="" efi_size_bytes=0
  if [[ ${#detected_esps[@]} -eq 1 ]]; then
    default_efi="${detected_esps[0]}"
  fi

  while true; do
    if [[ -n "$default_efi" ]]; then
      read -rp "Enter EFI partition [${default_efi}]: " efi_part
      efi_part="${efi_part:-$default_efi}"
    else
      read -rp "Enter EFI partition (e.g., /dev/nvme0n1p1): " efi_part
    fi

    if [[ -z "$efi_part" ]]; then
      warn "Skipping the EFI partition means NO bootloader will be installed and Arch will NOT boot by itself!"
      read -rp "Type SKIP to skip EFI/bootloader setup, or press Enter to pick an EFI partition: " confirm_skip
      if [[ "$confirm_skip" == "SKIP" ]]; then
        skip_bootloader=1
        break
      fi
      continue
    fi

    if [[ ! -b "$efi_part" ]]; then
      warn "Invalid block device: $efi_part"
      continue
    fi
    part_type="$(lsblk -dn -o TYPE "$efi_part" | head -n1)"
    if [[ "$part_type" != "part" ]]; then
      warn "$efi_part is type '$part_type', not a partition ('part')."
      continue
    fi
    if [[ "$root_part" == "$efi_part" ]]; then
      warn "Root and EFI partitions cannot be the same."
      continue
    fi

    efi_parttype="$(lsblk -dn -o PARTTYPE "$efi_part" | head -n1 | tr '[:upper:]' '[:lower:]')"
    efi_fstype="$(lsblk -dn -o FSTYPE "$efi_part" | head -n1 | tr '[:upper:]' '[:lower:]')"
    efi_size_bytes="$(lsblk -bdn -o SIZE "$efi_part" | head -n1)"

    if [[ "$efi_parttype" == "$MSR_GPT_GUID" ]]; then
      warn "$efi_part is a Microsoft Reserved (MSR) partition — NOT an EFI System Partition! Choose a different partition."
      continue
    fi

    if [[ "${efi_size_bytes:-0}" -lt 104857600 ]]; then
      warn "$efi_part is smaller than 100 MiB (${efi_size_bytes} bytes). GRUB and boot files may not fit."
      read -rp "Continue with $efi_part anyway? [y/N]: " cont_small
      [[ "${cont_small,,}" == "y" ]] || continue
    fi

    if ! is_esp_parttype "$efi_parttype"; then
      warn "$efi_part has partition type '${efi_parttype:-none}' instead of EFI System (${ESP_GPT_GUID})."
      warn "Some UEFI firmwares refuse to detect a bootloader on a non-ESP partition."
      read -rp "Continue with $efi_part anyway? [y/N]: " cont_type
      [[ "${cont_type,,}" == "y" ]] || continue
    fi

    if [[ "$efi_fstype" == "vfat" ]]; then
      read -rp "EFI partition $efi_part is already FAT32. Format it? (Choose 'n' when dual-booting!) [y/N]: " fmt_efi
      if [[ "${fmt_efi,,}" == "y" ]]; then
        read -rp "WARNING: Formatting $efi_part will erase existing bootloaders (e.g., Windows). Type YES to confirm: " confirm_fmt
        if [[ "$confirm_fmt" != "YES" ]]; then
          fmt_efi="n"
          info "Keeping existing FAT32 filesystem on $efi_part."
        fi
      fi
    else
      warn "$efi_part currently has filesystem '${efi_fstype:-none}' (EFI partitions MUST be FAT32/vfat)."
      read -rp "Format $efi_part as FAT32? [y/N]: " fmt_efi
      if [[ "${fmt_efi,,}" != "y" ]]; then
        warn "Cannot mount a non-FAT32 partition as EFI System Partition. Please format it or pick another partition."
        continue
      fi
    fi

    break
  done

  echo ""
  info "Installation Summary:"
  echo "  Root partition : $root_part (will be formatted as ext4)"
  if [[ $skip_bootloader -eq 0 ]]; then
    echo "  EFI partition  : $efi_part (format FAT32: ${fmt_efi,,})"
  else
    echo "  EFI partition  : SKIPPED (no bootloader will be installed)"
  fi
  read -rp "Proceed with formatting and installation? Type YES to continue: " proceed
  [[ "$proceed" == "YES" ]] || die "Aborted by user."

  info "Formatting root partition ($root_part) as ext4..."
  mkfs.ext4 -F "$root_part"

  if [[ $skip_bootloader -eq 0 && "${fmt_efi,,}" == "y" ]]; then
    info "Formatting EFI partition ($efi_part) as FAT32..."
    mkfs.vfat -F 32 "$efi_part"
  fi
  udevadm settle 2>/dev/null || true

  info "Mounting partitions..."
  mount -o noatime "$root_part" /mnt
  mountpoint -q /mnt || die "Failed to mount $root_part at /mnt."

  if [[ $skip_bootloader -eq 0 ]]; then
    mkdir -p /mnt/boot/efi
    mount "$efi_part" /mnt/boot/efi
    mountpoint -q /mnt/boot/efi || die "Failed to mount EFI partition $efi_part at /mnt/boot/efi."
    local mounted_efi_fs
    mounted_efi_fs="$(findmnt -n -o FSTYPE /mnt/boot/efi)"
    [[ "$mounted_efi_fs" == "vfat" ]] || die "/mnt/boot/efi mounted as '$mounted_efi_fs', expected 'vfat' (FAT32)."
  fi

  local ucode_pkg
  ucode_pkg="$(detect_cpu_ucode)"
  info "Installing base system via pacstrap (CPU microcode: ${ucode_pkg:-none})..."
  # shellcheck disable=SC2086
  pacstrap -K /mnt base base-devel linux linux-headers linux-firmware $ucode_pkg git vim networkmanager pciutils

  info "Generating /etc/fstab (with noatime on /)..."
  genfstab -U /mnt > /mnt/etc/fstab
  sed -i 's/\srelatime/ noatime/g' /mnt/etc/fstab

  grep -qE '\s/\s' /mnt/etc/fstab || die "/etc/fstab is missing the root (/) entry!"
  if [[ $skip_bootloader -eq 0 ]]; then
    grep -qE '\s/boot/efi\s' /mnt/etc/fstab || die "/etc/fstab is missing the /boot/efi entry!"
  fi

  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  rm -rf /mnt/root/archUniversal
  cp -r "$script_dir" /mnt/root/archUniversal
  find /mnt/root/archUniversal -type f -name '*.sh' -exec chmod +x {} +

  info "Entering chroot for Phase 1 Part 2..."
  SKIP_BOOTLOADER="$skip_bootloader" arch-chroot /mnt "/root/archUniversal/install_(step1).sh" --chroot

  info "Base installation complete! Run 'umount -R /mnt && reboot'."
  info "After reboot, log in as your user and run: \"\$HOME/archUniversal/post-install_(step2).sh\""
  echo "(Keep the quotes because of the parentheses in the filename.)"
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
    if [[ -f /swapfile ]]; then
      info "/swapfile already exists; ensuring it is enabled..."
      swapon /swapfile 2>/dev/null || true
    else
      info "Creating ${SWAP_SIZE} swapfile..."
      mkswap -U clear --size "$SWAP_SIZE" --file /swapfile
      swapon /swapfile
    fi
    grep -qE '^/swapfile\s' /etc/fstab || echo "/swapfile   none   swap   defaults   0 0" >> /etc/fstab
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

  # Verify kernel and initramfs exist before configuring GRUB
  [[ -f /boot/vmlinuz-linux ]] || die "Missing /boot/vmlinuz-linux after installation!"
  [[ -f /boot/initramfs-linux.img ]] || die "Missing /boot/initramfs-linux.img after mkinitcpio -P!"

  # Configure GRUB (explicit menu + timeout + os-prober, and nvidia-drm modeset only if NVIDIA is present)
  info "Installing GRUB bootloader..."
  set_grub_kv "GRUB_DISABLE_OS_PROBER" "false"
  set_grub_kv "GRUB_TIMEOUT_STYLE" "menu"
  set_grub_kv "GRUB_TIMEOUT" "5"
  if [[ $has_nvidia -eq 1 ]] && ! grep -q "nvidia_drm.modeset=1" /etc/default/grub; then
    sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 nvidia_drm.modeset=1 nvidia_drm.fbdev=1"/' /etc/default/grub
  fi

  if [[ "${SKIP_BOOTLOADER:-0}" == "1" ]]; then
    warn "SKIP_BOOTLOADER=1 — skipping grub-install and grub-mkconfig!"
    warn "Arch Linux will NOT appear in UEFI boot menu until you install a bootloader manually."
  else
    [[ -d /sys/firmware/efi/efivars ]] || die "EFI variables (/sys/firmware/efi/efivars) are not accessible inside chroot!"
    mountpoint -q /boot/efi || die "/boot/efi is not mounted inside chroot! Refusing to leave system unbootable."
    local chroot_efi_fs
    chroot_efi_fs="$(findmnt -n -o FSTYPE /boot/efi)"
    [[ "$chroot_efi_fs" == "vfat" ]] || die "/boot/efi has filesystem '$chroot_efi_fs', expected 'vfat' (FAT32)."

    check_secure_boot

    local has_windows_efi=0
    if [[ -f /boot/efi/EFI/Microsoft/Boot/bootmgfw.efi ]]; then
      has_windows_efi=1
      info "Detected existing Windows Boot Manager on /boot/efi."
    fi

    local nvram_ok=1 installed_removable=0
    if ! grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id="$BOOTLOADER_ID" --recheck; then
      warn "Standard grub-install (NVRAM) failed! Falling back to --removable (/EFI/BOOT/BOOTX64.EFI)..."
      nvram_ok=0
    fi

    local arch_bootnum=""
    arch_bootnum="$(find_efi_bootnum "$BOOTLOADER_ID")"

    if [[ $nvram_ok -eq 0 || -z "$arch_bootnum" ]]; then
      warn "EFI boot entry '${BOOTLOADER_ID}' was NOT registered in UEFI NVRAM."
      info "Installing GRUB removable fallback (/boot/efi/EFI/BOOT/BOOTX64.EFI)..."
      grub-install --target=x86_64-efi --efi-directory=/boot/efi --removable --recheck
      [[ -f /boot/efi/EFI/BOOT/BOOTX64.EFI ]] || die "GRUB fallback binary /boot/efi/EFI/BOOT/BOOTX64.EFI is missing!"
      installed_removable=1
    else
      [[ -f "/boot/efi/EFI/${BOOTLOADER_ID}/grubx64.efi" ]] || die "GRUB binary /boot/efi/EFI/${BOOTLOADER_ID}/grubx64.efi is missing!"
      info "Verified GRUB binary and UEFI NVRAM entry: Boot${arch_bootnum} (${BOOTLOADER_ID})"

      if [[ ! -f /boot/efi/EFI/BOOT/BOOTX64.EFI ]]; then
        read -rp "Also install GRUB removable fallback (/EFI/BOOT/BOOTX64.EFI) for picky UEFI firmware? [Y/n]: " install_fb
        if [[ "${install_fb,,}" != "n" ]]; then
          grub-install --target=x86_64-efi --efi-directory=/boot/efi --removable --recheck
          [[ -f /boot/efi/EFI/BOOT/BOOTX64.EFI ]] || die "GRUB fallback binary /boot/efi/EFI/BOOT/BOOTX64.EFI is missing!"
          installed_removable=1
        fi
      else
        info "Existing /boot/efi/EFI/BOOT/BOOTX64.EFI detected — leaving it intact."
      fi
    fi

    info "Probing for other operating systems..."
    os-prober || true
    grub-mkconfig -o /boot/grub/grub.cfg

    # Verify grub.cfg actually has an Arch Linux boot entry
    [[ -f /boot/grub/grub.cfg ]] || die "GRUB config /boot/grub/grub.cfg was not created!"
    grep -q "menuentry " /boot/grub/grub.cfg || die "/boot/grub/grub.cfg contains no menu entries!"
    grep -q "vmlinuz-linux" /boot/grub/grub.cfg || die "/boot/grub/grub.cfg is missing an Arch Linux (vmlinuz-linux) entry!"
    info "Verified /boot/grub/grub.cfg contains Arch Linux boot entries."

    if [[ $has_windows_efi -eq 1 ]] && ! grep -qi "windows" /boot/grub/grub.cfg; then
      warn "Windows Boot Manager was detected on /boot/efi, but os-prober did not add it inside chroot (this is common)."
      info "Running 'post-install_(step2).sh' after booting Arch will re-run os-prober and add Windows to GRUB."
    fi

    info "Current UEFI boot entries (efibootmgr):"
    local boot_order="" first_boot="" new_order=""
    efibootmgr || warn "efibootmgr could not read UEFI boot variables."
    if [[ -n "$arch_bootnum" ]]; then
      boot_order="$(efibootmgr 2>/dev/null | awk -F': ' '/^BootOrder:/ {print $2}' | tr -d '[:space:]' || true)"
      first_boot="${boot_order%%,*}"
      if [[ -n "$boot_order" && "${first_boot^^}" != "${arch_bootnum^^}" ]]; then
        warn "Boot${arch_bootnum} (${BOOTLOADER_ID}) is NOT first in UEFI BootOrder (${boot_order})."
        read -rp "Move ${BOOTLOADER_ID} (Boot${arch_bootnum}) to the front of BootOrder? [Y/n]: " set_first
        if [[ "${set_first,,}" != "n" ]]; then
          new_order="$(echo "$boot_order" | tr ',' '\n' | grep -vi "^${arch_bootnum}$" | paste -sd ',' - || true)"
          if [[ -n "$new_order" ]]; then
            efibootmgr -o "${arch_bootnum},${new_order}" || warn "Could not update BootOrder; select '${BOOTLOADER_ID}' in your BIOS boot menu."
          else
            efibootmgr -o "${arch_bootnum}" || warn "Could not update BootOrder; select '${BOOTLOADER_ID}' in your BIOS boot menu."
          fi
        fi
      fi
    elif [[ $installed_removable -eq 1 ]]; then
      warn "Since NVRAM registration failed, select your drive (UEFI OS) in your BIOS boot menu (F12/F9/Esc) if it boots another OS."
    fi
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
  if id "$username" &>/dev/null; then
    info "User '$username' already exists; ensuring wheel group membership..."
    usermod -aG wheel "$username"
  else
    useradd -m -G wheel -s /bin/bash "$username"
  fi
  info "Set password for $username:"
  passwd "$username"

  # Permanent standard sudo access for wheel group (so user is NEVER locked out of sudo!)
  info "Enabling standard sudo access for wheel group (/etc/sudoers.d/10-wheel)..."
  echo "%wheel ALL=(ALL:ALL) ALL" > /etc/sudoers.d/10-wheel
  chmod 440 /etc/sudoers.d/10-wheel
  visudo -cf /etc/sudoers.d/10-wheel || die "Failed to validate /etc/sudoers.d/10-wheel!"

  # Safe temporary passwordless sudo drop-in (removed automatically by post-install_(step2).sh)
  echo "%wheel ALL=(ALL:ALL) NOPASSWD: ALL" > /etc/sudoers.d/99-archinstall-nopasswd
  chmod 440 /etc/sudoers.d/99-archinstall-nopasswd
  visudo -cf /etc/sudoers.d/99-archinstall-nopasswd || die "Failed to validate /etc/sudoers.d/99-archinstall-nopasswd!"

  # Install yay-bin as the new user during base install
  info "Installing yay-bin (AUR helper) as ${username}..."
  su - "$username" -c '
    set -euo pipefail
    tmpdir="$(mktemp -d)"
    trap "rm -rf \"$tmpdir\"" EXIT
    git clone https://aur.archlinux.org/yay-bin.git "${tmpdir}/yay-bin"
    cd "${tmpdir}/yay-bin"
    makepkg -si --noconfirm
  ' || warn "yay-bin install failed in chroot; post-install_(step2).sh will retry."

  # Copy repo to user's home for Phase 2 after reboot
  rm -rf "/home/${username}/archUniversal"
  cp -r /root/archUniversal "/home/${username}/archUniversal"
  find "/home/${username}/archUniversal" -type f -name '*.sh' -exec chmod +x {} +
  chown -R "${username}:${username}" "/home/${username}/archUniversal"
}

if [[ "${1:-}" == "--chroot" ]]; then
  part2_chroot
else
  part1
fi
