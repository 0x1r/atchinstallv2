# Step 3: Extra WM — Niri + Dux Modular Shell (DMS)

Install Niri + DMS alongside KDE Plasma 6 without colliding with SDDM, `/etc/environment`, KDE portals, or `polkit-kde-agent`.

## Usage (After Phase 1 `install_(step1).sh` + Phase 2 `post-install_(step2).sh`)

```sh
~/archinstall-v2/step3-extra-wm/'setup-niri-dux_(step5).sh'
```

Then log out and select **Niri** or **Plasma (Wayland)** from SDDM.

## Included Utilities (`extras/`)
* `install-vm.sh` — QEMU/KVM + `virt-manager` setup
* `dns-override.sh` — Temporary DNS override & restore helper
* `qemu/` — VM bridge helpers
