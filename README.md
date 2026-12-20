# HP EliteBook 630 G9 Keyboard Quirk Fix (`p` → `q`, `0` → `1`)

An end-to-end hardware/firmware case study and permanent Linux fix for the **HP EliteBook 630 G9** keyboard bug where pressing **`p`** outputs **`q`** and pressing **`0`** outputs **`1`** once the OS audio driver initializes the Realtek ALC236 mute/mic-mute keyboard LEDs.

## Quick Fix (One Command)

> Tip: If your built-in `p` and `0` keys are currently broken, copy-paste the one-liner below (or test immediately with `sudo modprobe -r snd_ctl_led`, which takes effect live with no reboot).

**Option A — Direct one-liner (`curl | sudo bash`):**

```bash
curl -fsSL https://raw.githubusercontent.com/awais-ashfaq/hp-elitebook-630-g9-keyboard-fix/main/scripts/install.sh | sudo bash
```

**Option B — Clone, inspect, and install:**

```bash
git clone https://github.com/awais-ashfaq/hp-elitebook-630-g9-keyboard-fix.git
cd hp-elitebook-630-g9-keyboard-fix
sudo ./scripts/install.sh
```

**Instant live test (no reboot, non-persistent):**

```bash
sudo modprobe -r snd_ctl_led
```

If `p` and `0` immediately start typing cleanly after running `sudo modprobe -r snd_ctl_led`, you have this exact bug and the installer above makes the fix permanent across reboots and suspend/resume.

---

## Problem & Symptoms

- Pressing **`p`** outputs **`q`**; pressing **`0`** outputs **`1`**.
- Occurs identically on **both Linux (bare TTY, Wayland, X11) and Windows** as soon as the OS boots normally.
- The **F8 microphone-mute yellow LED** is illuminated when the audio driver initializes.
- The exact same physical keys work **cleanly (`p0`)** in:
  - **UEFI / BIOS setup**
  - **Limine / bootloader prompts** (across reboots)
  - Early Linux boot via **`init=/bin/sh`** (before PCI audio drivers bind)
- External USB keyboards are completely unaffected.

## Affected Hardware & Firmware

Confirmed on the following configuration:

| Component | Details |
| --- | --- |
| **System** | HP EliteBook 630 13 inch G9 Notebook PC (Intel Alder Lake-U) |
| **BIOS** | `U75 Ver. 01.19.01` |
| **Embedded Controller (EC)** | `7.119` |
| **Audio Controller** | PCI `00:1f.3` Intel Alder Lake PCH-P High Definition Audio Controller (`8086:51c8`, rev `01`, Subsystem `103c:897a`) |
| **Audio Driver** | `sof-audio-pci-intel-tgl` (Intel SOF) + `snd_hda_codec_alc269` |
| **Audio Codec** | Realtek ALC236 (Vendor `0x10ec0236`, SSID `103c:89aa`, rev `0x100002`) |
| **LED Class Devices** | `hda::mute` and `hda::micmute` on ALC236 GPIO `IO[0]` / `IO[1]` |

> Other HP EliteBook / ProBook G9–G10 units sharing this keyboard assembly and Realtek ALC236 GPIO LED wiring may exhibit the same behavior. Run [`scripts/diagnose.sh`](scripts/diagnose.sh) (read-only, no root required) to check your hardware.

---

## What Didn't Work (Ruled Out)

Documented here so nobody else wastes hours on the same dead ends:

| Attempted Fix / Hypothesis | What Was Tested | Result / Why It Failed |
| --- | --- | --- |
| **Wayland / Hyprland / XKB / `fcitx5` layout resets** | Reset keyboard layouts, XKB options, and `fcitx5` input method state | Only cleared dead keys / accents. Did **not** fix `p` → `q` or `0` → `1` (which also reproduced on bare TTY and Windows). |
| **HP EC hard reset** | Full shutdown, AC unplugged, 25–30 second power-button hold | No effect; corruption returned immediately upon OS boot. |
| **BIOS / EC firmware updates (`fwupdmgr`)** | Checked LVFS via `fwupdmgr` and verified system firmware versions | Already running latest BIOS (`U75 Ver. 01.19.01`) and EC (`7.119`); no update available and no effect. |
| **`i8042.dumbkbd=1`** | Booted with PS/2 dumb keyboard mode enabled | No effect; `p` still emitted `q` and `0` still emitted `1`. |
| **`i8042.direct=1`** | Forced PS/2 controller into raw AT Set 2 mode (bypassing Set 1 translation) | No effect on `p`/`0`, and **broke Backspace, `/`, and Super**. Do not use. |
| **`i8042.reset=1 i8042.nomux=1 i8042.nopnp=1`** | Forced i8042 controller reset, disabled AUX multiplexing and PNP discovery | No effect. |
| **HP / Intel platform kernel modules** | Manually tested `modprobe hp_wmi`, `modprobe hp_bioscfg`, and `modprobe intel_hid` in isolation | All loaded cleanly and **passed** (`p0` remained intact). |
| **All non-PCI `udev` subsystems** | Triggered individually from `init=/bin/sh` via `udevadm trigger --action=add --subsystem-match=<subsys>` across: `input`, `serio`, `leds`, `acpi`, `platform`, `hid`, `usb`, `i2c`, `wmi`, `cpu`, `spi`, `mtd`, `sound`, `hdaudio`, `backlight`, `thermal`, `power_supply` | Every single non-PCI subsystem **passed** (`p0` remained intact). Only `--subsystem-match=pci` triggered the corruption. |

---

## Exact Reproducible Bisect Trail

The investigation narrowed the fault from userspace all the way down to raw I/O port `0x60` bytes and the exact kernel module triggering the hardware coupling.

### 1. Proving Corruption Originates Below Linux Input (`i8042.debug=1`)

Booting with `i8042.debug=1` and `i8042.unmask_kbd_data=1` captures every raw byte arriving from the Embedded Controller over PS/2 I/O port `0x60` before `atkbd`, `evdev`, XKB, or any compositor sees it:

```text
# Expected AT Set 1 scancodes:
#   q = make 0x10 / break 0x90    |    p = make 0x19 / break 0x99
#   1 = make 0x02 / break 0x82    |    0 = make 0x0b / break 0x8b

# Pressing physical 'q':
i8042: [12410] 10 <- i8042 (interrupt, 0, 1)
i8042: [12438] 90 <- i8042 (interrupt, 0, 1)

# Pressing physical 'p' (identical raw bytes to 'q'!):
i8042: [13102] 10 <- i8042 (interrupt, 0, 1)
i8042: [13131] 90 <- i8042 (interrupt, 0, 1)

# Pressing physical '1':
i8042: [14015] 02 <- i8042 (interrupt, 0, 1)
i8042: [14042] 82 <- i8042 (interrupt, 0, 1)

# Pressing physical '0' (identical raw bytes to '1'!):
i8042: [14890] 02 <- i8042 (interrupt, 0, 1)
i8042: [14919] 82 <- i8042 (interrupt, 0, 1)
```

Because port `0x60` was already delivering `0x10`/`0x90` for both `p` and `q`, and `0x02`/`0x82` for both `0` and `1`, no userspace keymap, `evdev` quirk, or `i8042` translation flag could possibly cause—or remap away—the bug (since `p` and `q` were indistinguishable at the controller boundary).

### 2. Boot-Stage & `udev` Bisect

```text
UEFI / BIOS & Limine bootloader (across reboots)   ──► p0 WORKS
        │
        ▼
init=/bin/sh (kernel only, no udevd, no PCI audio) ──► p0 WORKS
        │
        ▼
systemd.unit=rescue.target (systemd-udevd runs)    ──► q1 FAILS
        │
        ▼
Inside init=/bin/sh:
  systemd-udevd --daemon
  udevadm trigger --action=add                     ──► q1 REPRODUCES ON COMMAND
        │
        ▼
Trigger all 17 non-PCI subsystems individually     ──► p0 WORKS
  (input, serio, leds, acpi, platform, hid, usb,
   i2c, wmi, cpu, spi, mtd, sound, hdaudio,
   backlight, thermal, power_supply)
        │
        ▼
udevadm trigger --action=add --subsystem-match=pci ──► q1 FAILS (PCI driver probe!)
        │
        ▼
Live on broken system:
  sudo modprobe -r snd_ctl_led                     ──► p0 RESTORED LIVE (no reboot!)
```

### 3. Hardware & Codec Inspection (Sanitized Logs)

Audio PCI controller (`lspci -nnk`):

```text
00:1f.3 Multimedia audio controller [0401]: Intel Corporation Alder Lake PCH-P High Definition Audio Controller [8086:51c8] (rev 01)
	DeviceName: Onboard Audio
	Subsystem: Hewlett-Packard Company Device [103c:897a]
	Kernel driver in use: sof-audio-pci-intel-tgl
	Kernel modules: snd_soc_avs, snd_sof_pci_intel_tgl, snd_hda_intel
```

Realtek ALC236 codec GPIO summary (`/proc/asound/card0/codec#0`):

```text
Codec: Realtek ALC236
Vendor Id: 0x10ec0236
Subsystem Id: 0x103c89aa
Revision Id: 0x100002
GPIO: io=3, o=0, i=0, unsolicited=1, wake=0
  IO[0]: enable=1, dir=1, wake=0, sticky=0, data=0, unsol=0
  IO[1]: enable=1, dir=1, wake=0, sticky=0, data=0, unsol=0
  IO[2]: enable=0, dir=0, wake=0, sticky=0, data=0, unsol=0
```

Exposed LED sysfs devices (`/sys/class/leds/*mute*`):

```text
hda::micmute -> /sys/devices/pci0000:00/0000:00:1f.3/ehdaudio0D0/leds/hda::micmute
hda::mute    -> /sys/devices/pci0000:00/0000:00:1f.3/ehdaudio0D0/leds/hda::mute
```

---

## Root Cause & the F8 Mic-Mute LED Note

1. When the Intel SOF / HDA audio driver (`sof-audio-pci-intel-tgl` + `snd_hda_codec_alc269`) initializes the **Realtek ALC236** codec (SSID `103c:89aa`) behind PCI `00:1f.3`, it configures codec GPIO pins **`IO[0]`** and **`IO[1]`** as outputs (`enable=1, dir=1`) and registers two LED class devices:
   - `/sys/class/leds/hda::mute`
   - `/sys/class/leds/hda::micmute`
2. The ALSA **`snd_ctl_led`** kernel module binds mixer mute / capture-switch controls to these LED class devices and drives the keyboard mute LED line via the ALC236 GPIOs.
3. Driving the HDA GPIO LED line **electrically couples into the keyboard flex cable / EC key-matrix scan lines** (hardware crosstalk/leakage on the shared keyboard ribbon or matrix). That electrical pull causes the Embedded Controller to misread the matrix coordinates for `p` as `q` (`0x10`) and `0` as `1` (`0x02`).
4. This explains every single symptom:
   - **UEFI/BIOS, Limine, and `init=/bin/sh` work** because no HDA codec driver has driven ALC236 GPIO `IO[0]`/`IO[1]`.
   - **Both Linux and Windows fail** because both operating systems' audio drivers drive the exact same ALC236 GPIO LED pins.
   - **Unloading `snd_ctl_led` and keeping `hda::mute` / `hda::micmute` at `trigger=none`, `brightness=0`** eliminates the electrical disturbance immediately while preserving full audio playback, microphone capture, and F6/F8 mute *key* functionality.

### Important Note: F8 Yellow Mic-Mute LED Standby Latch

> On some units, the physical **F8 yellow LED** may remain lit even when `/sys/class/leds/hda::micmute/brightness` reads `0`—or even while the laptop is powered off. This is a **harmless hardware standby latch** on the LED circuit. Once `snd_ctl_led` is disabled and `hda::mute` / `hda::micmute` are held at `brightness=0`, `p` and `0` work cleanly and reliably regardless of whether that LED visually stays lit.

---

## Distro-Agnostic Linux Guide

The fix uses standard Linux kernel (`modprobe.d`) and `udev` mechanisms and works across **Arch / Omarchy**, **Ubuntu / Debian**, **Fedora**, and any other systemd/udev Linux distribution.

### 1. Automated Install (Recommended)

```bash
curl -fsSL https://raw.githubusercontent.com/awais-ashfaq/hp-elitebook-630-g9-keyboard-fix/main/scripts/install.sh | sudo bash
```

What [`scripts/install.sh`](scripts/install.sh) does:
1. Installs `/etc/modprobe.d/disable-snd-ctl-led.conf` to blacklist and hard-disable `snd_ctl_led`.
2. Installs `/etc/udev/rules.d/99-disable-hda-kbd-leds.rules` to force `hda::mute` and `hda::micmute` to `trigger=none` and `brightness=0`.
3. Reloads `udev` rules, unloads `snd_ctl_led` live (no reboot required), forces the sysfs LEDs off, and prints a verification summary.

### 2. Manual Installation

1. **Blacklist and hard-disable `snd_ctl_led`:**

   ```bash
   sudo install -m 644 config/disable-snd-ctl-led.conf /etc/modprobe.d/disable-snd-ctl-led.conf
   ```

   Contents of `/etc/modprobe.d/disable-snd-ctl-led.conf`:

   ```ini
   blacklist snd_ctl_led
   install snd_ctl_led /bin/true
   ```

2. **Add the `udev` rule to keep HDA mute LEDs off:**

   ```bash
   sudo install -m 644 config/99-disable-hda-kbd-leds.rules /etc/udev/rules.d/99-disable-hda-kbd-leds.rules
   ```

   Contents of `/etc/udev/rules.d/99-disable-hda-kbd-leds.rules`:

   ```udev
   ACTION=="add|change", SUBSYSTEM=="leds", KERNEL=="hda::mute", ATTR{trigger}="none", ATTR{brightness}="0"
   ACTION=="add|change", SUBSYSTEM=="leds", KERNEL=="hda::micmute", ATTR{trigger}="none", ATTR{brightness}="0"
   ```

3. **Apply live (no reboot required):**

   ```bash
   sudo udevadm control --reload-rules
   sudo modprobe -r snd_ctl_led || true
   for led in /sys/class/leds/hda::mute /sys/class/leds/hda::micmute; do
       [ -d "$led" ] && echo none | sudo tee "$led/trigger" >/dev/null && echo 0 | sudo tee "$led/brightness" >/dev/null
   done
   ```

4. **Optional — Rebuild initramfs (only if your distro bundles ALSA modules in initramfs):**

   - **Arch / Omarchy:** `sudo mkinitcpio -P` (or `sudo limine-mkinitcpio` if using Limine hooks)
   - **Ubuntu / Debian:** `sudo update-initramfs -u`
   - **Fedora:** `sudo dracut --regenerate-all --force`

### 3. Verification

Run the read-only diagnostic script:

```bash
./scripts/diagnose.sh
```

Or check manually:

```bash
# Should return empty (exit code 1)
lsmod | grep '^snd_ctl_led'

# Both should report 0
cat /sys/class/leds/hda::mute/brightness /sys/class/leds/hda::micmute/brightness

# Confirm modprobe maps snd_ctl_led to /bin/true
modprobe -c | grep snd_ctl_led
```

Then type `p0` on the built-in keyboard—it should register cleanly as `p0` immediately and persist across reboots and suspend/resume.

### 4. Uninstall

```bash
sudo ./scripts/uninstall.sh
```

Or manually:

```bash
sudo rm -f /etc/modprobe.d/disable-snd-ctl-led.conf /etc/udev/rules.d/99-disable-hda-kbd-leds.rules
sudo udevadm control --reload-rules
```

Reboot (or run `sudo modprobe snd_ctl_led`) to restore default HDA LED behavior.

---

## Windows Workaround

Because the underlying fault is electrical coupling when the Realtek ALC236 GPIO LED lines are driven, Windows exhibits the exact same `p` → `q` / `0` → `1` corruption when the vendor audio driver energizes the mute/mic-mute LED:

1. **Quick workaround:** Unmute the microphone (and speakers) in Windows Sound Settings or toggle **F8** so the mic-mute LED turns off. Once the driver stops driving the LED line, `p` and `0` immediately return to normal.
2. **Persistent driver workaround:** Replace the HP/Realtek vendor audio driver with Microsoft's generic HDA class driver, which does not drive the vendor-specific ALC236 GPIO keyboard LEDs:
   - Open **Device Manager** → **Sound, video and game controllers**.
   - Right-click **Realtek(R) Audio** → **Update driver**.
   - Select **Browse my computer for drivers** → **Let me pick from a list of available drivers on my computer**.
   - Choose **High Definition Audio Device** (Microsoft), confirm, and reboot.

---

## Repository Structure

```text
.
├── config/
│   ├── 99-disable-hda-kbd-leds.rules   # udev rule forcing hda::mute & hda::micmute off
│   └── disable-snd-ctl-led.conf        # modprobe blacklist + /bin/true override
├── scripts/
│   ├── diagnose.sh                     # Read-only diagnostic & verification script
│   ├── install.sh                      # Idempotent installer (local or curl | sudo bash)
│   └── uninstall.sh                    # Clean uninstaller
├── LICENSE                             # MIT License
└── README.md                           # Full case study, bisect trail, root cause, and fixes
```

## License

Released under the [MIT License](LICENSE).
