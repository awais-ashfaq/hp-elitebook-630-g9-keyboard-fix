# HP EliteBook 630 G9 Keyboard Quirk Fix (`p` → `q`, `0` → `1`)

A hardware/firmware quirk investigation and persistent Linux fix for the **HP EliteBook 630 G9** where the built-in keyboard corrupts `p` into `q` and `0` into `1` once the OS audio driver initializes the Realtek ALC236 mute/mic-mute keyboard LEDs.

## Problem & Symptoms

- Pressing **`p`** outputs **`q`**; pressing **`0`** outputs **`1`**.
- The corruption reproduces on **both Linux and Windows** as soon as the OS boots normally.
- The **F8 microphone-mute LED** is stuck illuminated (or becomes energized when audio initializes).
- The exact same physical keys work **cleanly** in:
  - **UEFI / BIOS setup**
  - Early Linux boot via **`init=/bin/sh`** (before PCI audio drivers bind)
- External USB keyboards are unaffected.

## Affected Hardware & Firmware

Confirmed on the following configuration:

| Component | Details |
| --- | --- |
| **System** | HP EliteBook 630 13 inch G9 Notebook PC (Intel Alder Lake-U) |
| **BIOS** | `U75 Ver. 01.19.01` |
| **Embedded Controller (EC)** | `7.119` |
| **Audio Controller** | `00:1f.3` Intel Alder Lake PCH-P HD Audio Controller (`8086:51c8`, rev `01`, Subsystem `103c:897a`) |
| **Audio Driver** | `sof-audio-pci-intel-tgl` (Intel SOF) |
| **Audio Codec** | Realtek ALC236 (Vendor `0x10ec0236`, SSID `103c:89aa`, rev `0x100002`) |
| **LED Class Devices** | `hda::mute` and `hda::micmute` on ALC236 GPIO `IO[0]` / `IO[1]` |

> Other HP EliteBook / ProBook G9–G10 units sharing the same keyboard assembly and Realtek ALC236 GPIO LED wiring may exhibit the same behavior. Run [`scripts/diagnose.sh`](scripts/diagnose.sh) to check your hardware.

## Diagnostic Bisect Trail

The bug was isolated from userspace down to the exact kernel module and hardware signal:

1. **Ruled out userspace & display stack (XKB / Wayland / Hyprland)**
   - Identical `p` → `q` and `0` → `1` behavior occurred on bare virtual consoles (TTY) and across Wayland/Hyprland sessions, as well as under Windows.
2. **Proved corruption originates below the Linux input subsystem (`i8042.debug`)**
   - Booting with `i8042.debug=1` and capturing raw PS/2 controller bytes from I/O port `0x60` showed:
     - Pressing **`p`** and pressing **`q`** both delivered identical raw AT Set 1 make byte **`0x10`** (`KEY_Q`; `p` should be `0x19`).
     - Pressing **`0`** and pressing **`1`** both delivered identical raw AT Set 1 make byte **`0x02`** (`KEY_1`; `0` should be `0x0b`).
   - Because the `i8042` controller was already receiving corrupted scancodes directly from the EC/keyboard matrix, no keymap, evdev, or display-server configuration could cause it.
3. **Ruled out PS/2 controller translation / initialization quirks**
   - Kernel parameters `i8042.dumbkbd`, `i8042.direct`, and `i8042.reset` had no effect.
4. **Boot-stage bisect pinned the trigger to PCI audio LED binding**
   - `init=/bin/sh`: `p` and `0` typed cleanly.
   - `systemd.unit=rescue.target`: cleanly isolated udev coldplugging.
   - Running `udevadm trigger`: immediately reproduced `p` → `q` and `0` → `1`.
   - Narrowing to `udevadm trigger --subsystem-match=pci`: reproduced on PCI driver probe, pointing directly to the Intel SOF / Realtek HDA audio stack (`00:1f.3`).
   - **Smoking gun**: running `modprobe -r snd_ctl_led` live on a running system extinguished the stuck LED and **immediately restored `p` and `0`** with zero reboot.

## Root Cause

1. When the Intel SOF / HDA audio driver initializes the **Realtek ALC236** codec (SSID `103c:89aa`), `snd_hda_codec_alc269` configures codec GPIO pins **`IO[0]`** and **`IO[1]`** as outputs (`enable=1, dir=1`) and registers two LED class devices:
   - `/sys/class/leds/hda::mute`
   - `/sys/class/leds/hda::micmute`
2. The ALSA **`snd_ctl_led`** module binds mixer mute/capture-switch state to these LED class devices and energizes the keyboard mute LED line (manifesting visibly as the stuck F8 mic-mute LED).
3. Energizing the HDA GPIO LED line **electrically couples into the keyboard flex cable / EC matrix scan lines** (hardware crosstalk / leakage on the shared keyboard ribbon or matrix), pulling scan lines such that the EC misreads `p` as `q` (`0x10`) and `0` as `1` (`0x02`).
4. This explains every observation:
   - **UEFI/BIOS and `init=/bin/sh` work** because no HDA codec driver has driven ALC236 GPIO `IO[0]`/`IO[1]` high.
   - **Both Linux and Windows fail** because both operating systems' audio drivers drive the same ALC236 GPIO LED pins.
   - **Unloading `snd_ctl_led` and keeping `hda::mute` / `hda::micmute` at `brightness=0`** removes the electrical disturbance instantly while keeping all audio functionality and mute *keys* working normally.

## Permanent Fix (Linux)

The fix disables `snd_ctl_led` via `modprobe.d` and installs a `udev` rule forcing `hda::mute` and `hda::micmute` to `trigger=none` and `brightness=0`.

> **Trade-off:** Audio playback, microphone capture, and the F6/F8 mute *keys* continue to work normally—only the physical mute indicator LEDs on the keyboard remain off.

### One-Command Install

```bash
curl -fsSL https://raw.githubusercontent.com/awais-ashfaq/hp-elitebook-630-g9-keyboard-fix/main/scripts/install.sh | bash
```

Or clone the repository and inspect before running:

```bash
git clone https://github.com/awais-ashfaq/hp-elitebook-630-g9-keyboard-fix.git
cd hp-elitebook-630-g9-keyboard-fix
./scripts/install.sh
```

### Manual Installation

1. **Blacklist and hard-disable `snd_ctl_led`:**

   ```bash
   sudo install -m 644 config/disable-snd-ctl-led.conf /etc/modprobe.d/disable-snd-ctl-led.conf
   ```

   Contents of `/etc/modprobe.d/disable-snd-ctl-led.conf`:

   ```ini
   blacklist snd_ctl_led
   install snd_ctl_led /bin/true
   ```

2. **Add the udev rule to keep HDA mute LEDs off:**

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

   *(If your distribution includes ALSA modules inside its initramfs, rebuild your initramfs with `mkinitcpio -P`, `dracut --regenerate-all --force`, or `update-initramfs -u`.)*

### Verification

Run the read-only diagnostic script:

```bash
./scripts/diagnose.sh
```

Or verify manually:

```bash
# Should return empty (exit code 1)
lsmod | grep '^snd_ctl_led'

# Both should report 0
cat /sys/class/leds/hda::mute/brightness /sys/class/leds/hda::micmute/brightness

# Confirm modprobe resolution maps to /bin/true
modprobe -c | grep snd_ctl_led
```

Then type `p0` on the built-in keyboard—it should register cleanly as `p0` immediately and persist across reboots and suspend/resume.

### Uninstall

```bash
./scripts/uninstall.sh
```

Or manually:

```bash
sudo rm -f /etc/modprobe.d/disable-snd-ctl-led.conf /etc/udev/rules.d/99-disable-hda-kbd-leds.rules
sudo udevadm control --reload-rules
```

Reboot (or run `sudo modprobe snd_ctl_led`) to restore default HDA LED behavior.

## Windows Workaround

Because the underlying coupling is electrical when the Realtek ALC236 GPIO LED lines are energized, Windows exhibits the same `p` → `q` / `0` → `1` corruption when the vendor audio driver lights the mute/mic-mute LED:

1. **Quick workaround:** Unmute the microphone (and speakers) in Windows Sound Settings or toggle **F8** so the mic-mute LED turns off. If the LED stays off, `p` and `0` immediately return to normal.
2. **Persistent driver workaround:** Replace the HP/Realtek vendor audio driver with Microsoft's generic class driver, which does not drive the vendor-specific ALC236 GPIO keyboard LEDs:
   - Open **Device Manager** → **Sound, video and game controllers**.
   - Right-click **Realtek(R) Audio** → **Update driver**.
   - Select **Browse my computer for drivers** → **Let me pick from a list of available drivers on my computer**.
   - Choose **High Definition Audio Device** (Microsoft) and confirm, then reboot.

## Repository Structure

```text
.
├── config/
│   ├── 99-disable-hda-kbd-leds.rules   # udev rule forcing hda::mute & hda::micmute off
│   └── disable-snd-ctl-led.conf        # modprobe blacklist + /bin/true override
├── scripts/
│   ├── diagnose.sh                     # Read-only diagnostic & verification script
│   ├── install.sh                      # Idempotent installer (local or curl | bash)
│   └── uninstall.sh                    # Clean uninstaller
├── LICENSE                             # MIT License
└── README.md                           # Case study, root cause, and instructions
```

## License

Released under the [MIT License](LICENSE).
