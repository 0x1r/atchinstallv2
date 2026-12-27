# Arch Linux + KDE Plasma Installer (v2)

Clean, two-phase Arch Linux + KDE Plasma 6 installer with Intel + NVIDIA hybrid graphics, GRUB dual-boot support, PipeWire, Zsh/Powerlevel10k, and AUR packages.

## Live ISO Pre-flight

1. Connect to Wi-Fi (if not on Ethernet):
   ```sh
   iwctl
   # Inside iwctl:
   station wlan0 connect "YOUR_WIFI_NAME"
   exit
   ```
2. (If the ISO is older and `pacman` complains about PGP keys):
   ```sh
   pacman-key --init
   pacman-key --populate archlinux
   ```
3. Clone the repo and run Phase 1:
   ```sh
   pacman -Sy --noconfirm git
   git clone https://github.com/0x1r/archinstall
   cd archinstall
   chmod +x install.sh
   ./install.sh
   ```

## Phase 1 (`install.sh`)

* Updates mirrors (optional via `reflector`) and enables `ParallelDownloads = 15`.
* Opens `cfdisk` so you can create your Linux root partition (and EFI partition if not dual-booting).
* Formats root (`ext4`) and optionally EFI (`FAT32`), mounts them, and runs `pacstrap`.
* Sets up timezone (`Asia/Kolkata` by default, override with `TIMEZONE=Region/City ./install.sh`), locale, hostname, an `8G` swapfile, Intel + NVIDIA (`modeset=1`, `fbdev=1`), GRUB (`os-prober` enabled), systemd services, and your user account.

When Phase 1 finishes:
```sh
umount -R /mnt
reboot
```

## Phase 2 (`post-install.sh`)

Log in as your newly created user and run:
```sh
~/archinstall-v2/post-install.sh
```
This installs:
* KDE Plasma 6 (`plasma-meta` + essential KDE apps from `pkglist.txt` without `kde-applications` bloat)
* `yay-bin` and all AUR packages from `aurlist.txt`
* `firewalld` rule for `kdeconnect` (instead of exposing all ports)
* `sddm` display manager
* Zsh + Oh My Zsh (`zsh-autosuggestions`, `zsh-syntax-highlighting`, `powerlevel10k`)
* Automatically removes the temporary passwordless sudo rule when done.

Reboot or run `sudo systemctl start sddm` to enter KDE Plasma.

---

## Extra: Mounting an Additional Drive in `/etc/fstab`

Find the drive's `UUID` and filesystem type:
```sh
lsblk -f
sudo mkdir -p /mnt/hardDisk
```

Add one of the following lines to `/etc/fstab` (replace the UUID with yours):

* **ext4:**
  ```text
  UUID=your-uuid-here   /mnt/hardDisk   ext4   defaults   0 2
  ```
* **NTFS (Windows drive, kernel `ntfs3` driver):**
  ```text
  UUID=your-uuid-here   /mnt/hardDisk   ntfs3  defaults,uid=1000,gid=1000   0 0
  ```

Test with `sudo mount -a`.
# atchinstallv2
