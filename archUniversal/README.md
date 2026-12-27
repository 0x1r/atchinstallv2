# archUniversal — Arch Linux + KDE Plasma 6 Installer (Adaptive & Zero-Bloat)

Clean, two-phase Arch Linux + KDE Plasma 6 installer with CPU/GPU auto-detection, ZRAM, GRUB dual-boot support, PipeWire, Zsh/Powerlevel10k, and zero-bloat defaults (no `multilib`, no gaming libs, optional VM stack).

## What's Optimized
* **Hardware Auto-Detection:** Detects Intel/AMD CPU microcode (`intel-ucode` / `amd-ucode`) and Intel/AMD/NVIDIA GPUs via `lspci`, installing only the drivers, `mkinitcpio` modules, and GRUB flags your hardware actually needs.
* **Memory & Disk:** Configures `zram-generator` (`zstd` compressed swap in RAM) and mounts `/` with `noatime`.
* **Pacman & AUR Speed:** Enables `Color`, `ILoveCandy`, `ParallelDownloads = 15`, `MAKEFLAGS="-j$(nproc)"` in `/etc/makepkg.conf`, and `paccache.timer` for automatic weekly cache cleanup.
* **KDE Plasma 6 Power:** Uses `power-profiles-daemon` so Plasma's native battery/power slider works out of the box without conflicts.
* **Manual Control:** Leaves SSD TRIM (`fstrim`) and `reflector` mirror updates to you instead of running background timers.

---

## Live ISO Pre-flight

1. Connect to Wi-Fi (if not on Ethernet):
   ```sh
   iwctl
   station wlan0 connect "YOUR_WIFI_NAME"
   exit
   ```
2. (If the ISO is older and `pacman` complains about PGP keys):
   ```sh
   pacman-key --init
   pacman-key --populate archlinux
   ```
3. Run Phase 1:
   ```sh
   pacman -Sy --noconfirm git
   git clone https://github.com/0x1r/archinstall
   cd archinstall
   chmod +x 'install_(step1).sh'
   './install_(step1).sh'
   ```

When Phase 1 finishes:
```sh
umount -R /mnt
reboot
```

## Phase 2 (`post-install_(step2).sh`)

Log in as your newly created user and run (keep the quotes because of parentheses):
```sh
"$HOME/archUniversal/post-install_(step2).sh"
```
This installs KDE Plasma 6 (`pkglist.txt`), `yay-bin` + AUR apps (`aurlist.txt`), configures `firewalld` (`kdeconnect`), enables `sddm`, sets up Zsh + Oh My Zsh + Powerlevel10k, optionally adds your extra/external HDD to `/etc/fstab` with read/write + `nofail`, and removes the temporary `sudoers.d` rule.

## Optional: Virtualization (`install-vm.sh`)

If you want QEMU/KVM + `virt-manager` later, run:
```sh
~/archUniversal/install-vm.sh
```

## Extra: Mounting an Additional Drive in `/etc/fstab`

`post-install_(step2).sh` can set this up for you automatically, or you can add it manually:
```sh
lsblk -f
sudo mkdir -p /mnt/hdd
```
Add to `/etc/fstab` (`nofail` + `x-systemd.device-timeout=10` prevents boot hangs when an external drive is unplugged):
* **ext4:**
  ```text
  UUID=your-uuid-here   /mnt/hdd   ext4   defaults,noatime,nofail,x-systemd.device-timeout=10   0 2
  ```
  Then grant your user read/write ownership: `sudo chown $USER:$USER /mnt/hdd`
* **NTFS (Windows drive):**
  ```text
  UUID=your-uuid-here   /mnt/hdd   ntfs3  defaults,noatime,nofail,x-systemd.device-timeout=10,uid=1000,gid=1000   0 0
  ```

Test with `sudo mount -a`.
