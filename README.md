# HP EliteBook 630 G9 Keyboard Quirk Fix (`p` → `q`, `0` → `1`)

A hardware/firmware debugging postmortem and permanent Linux fix for an **HP EliteBook 630 G9** bug where pressing **`p`** types **`q`** and pressing **`0`** types **`1`**—caused not by a broken keyboard, but by the Realtek ALC236 audio driver energizing the keyboard mute/mic-mute LEDs (`snd_ctl_led`).

## Quick Fix (One Command)

> Tip: If your `p` and `0` keys are currently broken, copy-paste the one-liner below—or test immediately with `sudo modprobe -r snd_ctl_led` (takes effect live, no reboot needed).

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

If `p` and `0` start working the instant `snd_ctl_led` unloads, you have this exact bug. Audio playback, microphone capture, and the F6/F8 mute *keys* all continue working normally—only software control of the physical mute indicator LEDs is disabled.

---

## The "Replace Your Keyboard" Trap (Why This Repo Exists)

We were genuinely ready to tear this laptop apart and order a replacement keyboard.

This bug is uniquely maddening because **every classic diagnostic signal screams "dead hardware"**:

1. **`p` outputs `q` and `0` outputs `1`** — two keys in the exact same physical column/adjacent scan lines of the keyboard matrix, the textbook signature of a shorted membrane or damaged ribbon cable.
2. **It reproduces identically on both Linux and Windows** — ruling out a desktop environment, distro, or single-OS quirk.
3. **Even raw PS/2 I/O port `0x60` (`i8042.debug=1`) shows identical hex bytes (`0x10` for both `p`/`q`, `0x02` for both `0`/`1`)** — proving the corruption already exists before Linux's `atkbd` or input stack ever sees the keystroke.

Show those three facts to any troubleshooting guide, AI assistant, or repair shop and the verdict is unanimous: *"Your keyboard membrane/flex ribbon is physically shorted. Replace the keyboard."*

### The One Contradiction That Saved the Keyboard

One stubborn fact refused to fit the "broken hardware" theory:

**`p` and `0` worked cleanly every single time inside HP UEFI/BIOS setup and at the Limine bootloader prompt—literally 2 seconds before Linux started—and broke 60 seconds later once the OS booted.**

A physically shorted keyboard membrane does not wait for `systemd` to finish booting before shorting out. Something the operating system initialized during boot was corrupting the Embedded Controller's key matrix live. That single contradiction was the only reason we kept digging instead of replacing a perfectly good keyboard.

---

## Affected Hardware & Firmware

Confirmed on the following machine:

| Component | Details |
| --- | --- |
| **System** | HP EliteBook 630 13 inch G9 Notebook PC (Intel Alder Lake-U) |
| **BIOS** | `U75 Ver. 01.19.01` |
| **Embedded Controller (EC)** | `7.119` |
| **Audio Controller** | PCI `00:1f.3` Intel Alder Lake PCH-P High Definition Audio Controller (`8086:51c8`, rev `01`, Subsystem `103c:897a`) |
| **Audio Driver** | `sof-audio-pci-intel-tgl` (Intel SOF) + `snd_hda_codec_alc269` |
| **Audio Codec** | Realtek ALC236 (Vendor `0x10ec0236`, SSID `103c:89aa`, rev `0x100002`) |
| **LED Class Devices** | `hda::mute` and `hda::micmute` on ALC236 GPIO `IO[0]` / `IO[1]` |

> Other HP EliteBook / ProBook G9–G10 laptops sharing this keyboard assembly and Realtek ALC236 GPIO LED wiring may exhibit the same failure. Run [`scripts/diagnose.sh`](scripts/diagnose.sh) (read-only, safe without root) to inspect your hardware.

---

## Step-by-Step Failure Diagnosis (Every Dead End, in Order)

Every dead end is documented in the exact order we hit it so nobody else burns hours re-testing the same hypotheses.

### Phase 1 — Userspace & Layouts (The Partial Red Herring)

- **Hypothesis:** A corrupted Wayland/Hyprland XKB layout, input method (`fcitx5`), or key remapper was mangling keystrokes.
- **What we tested:**
  - Found accidental `kb_layout = "us,dk,eu"` and `kb_variant = "intl"` overrides in Hyprland / `fcitx5` and reset them to plain `us`.
  - Audited `xkbcli`, `udev` `hwdb`, `.Xmodmap`, and checked for `keyd` / `kanata` daemons.
- **What failed / what it proved:**
  - Clearing the layout overrides fixed dead-key accents (like `iḿ` and Danish `ø`)—an infuriating partial red herring that looked like progress for a moment—but **`p` → `q` and `0` → `1` remained completely untouched**.
  - `xkbcli`, `hwdb`, `.Xmodmap`, `keyd`, and `kanata` were all clean. Worse, the exact same corruption reproduced on bare virtual consoles (TTY) and in Windows.

### Phase 2 — Raw Hardware Port `0x60` Capture (The Scariest Dead End)

- **Hypothesis:** Maybe Linux's `atkbd` scancode table or `evdev` mapping was translating `p`/`0` wrongly, even if userspace wasn't.
- **What we tested:**
  - Enabled `/sys/module/i8042/parameters/debug` (immediately hit the kernel's `**` keystroke-masking gotcha—modern kernels redact keyboard data bytes as `**` in `dmesg` unless you also enable `unmask_kbd_data=1` via `/sys/module/i8042/parameters/unmask_kbd_data` or kernel param `i8042.unmask_kbd_data=1`).
  - Pressed `q`, `p`, `1`, and `0` while watching raw PS/2 interrupts in `dmesg`:

```text
# Expected AT Set 1 scancodes from port 0x60:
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

- **What failed / what it proved:**
  - The raw bytes coming directly off hardware port `0x60` were **bit-for-bit identical** for `p`/`q` (`10`/`90`) and `0`/`1` (`02`/`82`).
  - No userspace tool, XKB rule, or `evdev` remap could *ever* fix this because `p` and `q` were already indistinguishable at the hardware controller boundary. This was the point where buying a replacement keyboard felt almost unavoidable.

### Phase 3 — Firmware, EC Reset & `i8042` Boot Flag Dead Ends

- **Hypothesis:** Either buggy BIOS/EC firmware, a wedged EC state, NumLock/PS2 initialization, or Linux's `i8042` controller quirks were confusing the keyboard controller during boot.
- **What we tested & what happened:**
  1. **`dmidecode` + `fwupdmgr`:** Confirmed system was already on the latest HP BIOS (`U75 Ver. 01.19.01`) and EC (`7.119`), with no LVFS updates pending.
  2. **HP EC 30-second hard reset:** Powered off, unplugged AC, held power button 25–30 seconds → **failed** (`p`/`0` broke again as soon as OS booted).
  3. **`numlock_by_default = false` + live `serio0` reconnect** (`echo -n reconnect | sudo tee /sys/bus/serio/devices/serio0/drvctl`) → **failed**.
  4. **`i8042.dumbkbd=1`** (verified active in `/proc/cmdline`) → **failed** (`p`/`0` still produced `q`/`1`).
  5. **`i8042.direct=1`** → switched the driver to `AT Raw Set 2 keyboard`, **still failed on `p`/`0`**, and **broke Backspace, `/`, and Super**. (Do not use.)
  6. **`i8042.reset=1 i8042.nomux=1 i8042.nopnp=1`** → brought Backspace, `/`, and Super back, **still failed on `p`/`0`**.
- **What it proved:** The PS/2 `i8042` driver wasn't misconfiguring the keyboard controller at all. Something *outside* the keyboard subsystem was poisoning the EC during boot.

### Phase 4 — The Boot Bisect That Cracked It Wide Open

Since `p` and `0` worked in UEFI and Limine literally 2 seconds before Linux booted, we stopped guessing and ran a binary search across the Linux boot sequence.

1. **Booted with `init=/bin/sh`:**
   - *(Gotcha: the first attempt hit a blank screen because Plymouth's `splash quiet` hid the shell prompt. Removing `splash quiet` dropped straight into `sh-5.3#`.)*
   - Typed `p0` at `sh-5.3#` → **`p0` WORKED!**
   - **Proved 100%:** The keyboard hardware, BIOS, EC, and base Linux kernel were all completely healthy. Something loaded *after* kernel init was breaking the keyboard live.
2. **Tested HP/Intel platform modules inside `init=/bin/sh`:**
   - Manually ran `modprobe hp_wmi`, `modprobe hp_bioscfg`, `modprobe intel_hid` → **`p0` still worked.**
3. **Booted `systemd.unit=multi-user.target`:**
   - Typed `p0` → **`q1` broke.** (Ruled out Hyprland, Wayland, `fcitx5`, and the entire graphical stack.)
4. **Booted `systemd.unit=rescue.target`:**
   - Typed `p0` → **`q1` ALREADY broke.** (Ruled out `intel_lpmd`, `thermald`, `upower`, `bluetooth`, `alsa-restore`, `NetworkManager`, and regular system services.)
5. **Back in `init=/bin/sh` — tested early boot units & major drivers manually:**
   - Ran `systemd-vconsole-setup`, `systemd-modules-load`, and manually loaded 7 major hardware modules: `i2c_hid_acpi`, `snd_sof_pci_intel_tgl`, `btusb`, `iwlwifi`, `typec_ucsi`, `thunderbolt`, `i915` → **`p0` still worked!**
6. **Started `udevd` and triggered coldplug inside `init=/bin/sh`:**
   ```bash
   /usr/lib/systemd/systemd-udevd --daemon
   udevadm trigger --action=add
   ```
   - **BOOM — instantly flipped `p0` → `q1` on command!** For the first time, we could trigger the bug deterministically in 1 second.
7. **Bisected every `udev` subsystem one by one (`udevadm trigger --action=add --subsystem-match=<subsys>`):**
   - Tested all 17 non-PCI subsystems: `input`, `serio`, `leds`, `acpi`, `platform`, `hid`, `usb`, `i2c`, `wmi`, `cpu`, `spi`, `mtd`, `sound`, `hdaudio`, `backlight`, `thermal`, `power_supply` → **every single one passed (`p0` stayed clean).**
   - Ran `udevadm trigger --action=add --subsystem-match=pci` → **instantly flipped `p0` → `q1`!**
8. **Unloaded PCI / audio drivers live (`lspci -k`):**
   - Booted normally into the broken state (`q1`), inspected bound PCI drivers, and started unloading audio/LED modules live—starting with:
   ```bash
   sudo modprobe -r snd_ctl_led
   ```
   - **`p0` came back immediately on the very first unload—no reboot required!**

### What Didn't Work (Quick-Scan Summary)

| Ruled-Out Attempt | Result |
| --- | --- |
| Hyprland / XKB / `fcitx5` layout reset (`us,dk,eu` / `intl`) | Fixed dead-key accents (`iḿ`, `ø`), did **not** fix `p` → `q` / `0` → `1` |
| `xkbcli`, `udev hwdb`, `.Xmodmap`, `keyd` / `kanata` | All clean |
| BIOS / EC update check (`dmidecode`, `fwupdmgr`) | Already on latest (`U75 Ver. 01.19.01`, EC `7.119`) |
| HP EC 30-second power-hold hard reset | No effect |
| `numlock_by_default = false` + live `serio0` reconnect | No effect |
| `i8042.dumbkbd=1` | No effect |
| `i8042.direct=1` | Switched to AT Raw Set 2, no effect on `p`/`0`, **broke Backspace, `/`, and Super** |
| `i8042.reset=1 i8042.nomux=1 i8042.nopnp=1` | Restored Backspace/`/`/Super, no effect on `p`/`0` |
| Manual `hp_wmi`, `hp_bioscfg`, `intel_hid` | Passed (`p0` stayed clean) |
| Manual `systemd-vconsole-setup`, `systemd-modules-load`, `i2c_hid_acpi`, `snd_sof_pci_intel_tgl`, `btusb`, `iwlwifi`, `typec_ucsi`, `thunderbolt`, `i915` | Passed (`p0` stayed clean) |
| All 17 non-PCI `udev` subsystems (`input`, `serio`, `leds`, `acpi`, `platform`, `hid`, `usb`, `i2c`, `wmi`, `cpu`, `spi`, `mtd`, `sound`, `hdaudio`, `backlight`, `thermal`, `power_supply`) | Passed (`p0` stayed clean) |

---

## Root Cause & The F8 Mic-Mute LED Clue

Once `snd_ctl_led` was caught red-handed, the hardware evidence lined up cleanly:

```text
# lspci -nnk (audio controller)
00:1f.3 Multimedia audio controller [0401]: Intel Corporation Alder Lake PCH-P High Definition Audio Controller [8086:51c8] (rev 01)
	DeviceName: Onboard Audio
	Subsystem: Hewlett-Packard Company Device [103c:897a]
	Kernel driver in use: sof-audio-pci-intel-tgl
	Kernel modules: snd_soc_avs, snd_sof_pci_intel_tgl, snd_hda_intel

# /proc/asound/card0/codec#0 (Realtek ALC236 GPIO lines)
Codec: Realtek ALC236
Vendor Id: 0x10ec0236
Subsystem Id: 0x103c89aa
Revision Id: 0x100002
GPIO: io=3, o=0, i=0, unsolicited=1, wake=0
  IO[0]: enable=1, dir=1, wake=0, sticky=0, data=0, unsol=0
  IO[1]: enable=1, dir=1, wake=0, sticky=0, data=0, unsol=0
  IO[2]: enable=0, dir=0, wake=0, sticky=0, data=0, unsol=0

# /sys/class/leds/*mute*
hda::micmute -> /sys/devices/pci0000:00/0000:00:1f.3/ehdaudio0D0/leds/hda::micmute
hda::mute    -> /sys/devices/pci0000:00/0000:00:1f.3/ehdaudio0D0/leds/hda::mute
```

Here is the full failure chain:

1. When `udev` probes PCI device **`00:1f.3`**, Intel SOF (`sof-audio-pci-intel-tgl`) and `snd_hda_codec_alc269` initialize the **Realtek ALC236** codec (SSID `103c:89aa`), configure codec GPIO pins **`IO[0]`** and **`IO[1]`** as outputs (`enable=1, dir=1`), and expose `/sys/class/leds/hda::mute` and `/sys/class/leds/hda::micmute`.
2. Loading **`snd_ctl_led`** binds ALSA mixer mute/capture-switch state to those LED class devices and energizes the keyboard mute LED line via ALC236 GPIO `IO[0]`/`IO[1]`. *(This also explains why loading `snd_sof_pci_intel_tgl` alone inside `init=/bin/sh` didn't break `p0`—without `udevd` bringing up the full codec + `snd_ctl_led` pipeline, the GPIO LED line was never driven.)*
3. Energizing the HDA GPIO LED line **electrically couples into the keyboard flex cable / Embedded Controller matrix scan lines** (hardware crosstalk/leakage on the shared keyboard ribbon or matrix), pulling scan lines so the EC misreads **`p`** as **`q`** (`0x10`) and **`0`** as **`1`** (`0x02`) before a single byte ever leaves port `0x60`.
4. That single mechanism explains every mystery:
   - **UEFI, Limine, and `init=/bin/sh` work** because nothing has driven ALC236 GPIO `IO[0]`/`IO[1]` yet.
   - **Both Linux and Windows fail** because both OS audio drivers drive the exact same ALC236 GPIO mute LED pins.
   - **Unloading `snd_ctl_led` fixes `p` and `0` instantly** because it stops driving the offending GPIO LED line.

### The F8 Yellow Mic-Mute LED Clue (Harmless Standby Latch)

> **Note:** On some units, the physical **F8 yellow mic-mute LED** may remain visually lit even when `/sys/class/leds/hda::micmute/brightness` reads `0`—or even when the laptop is completely powered off. That residual glow is a **harmless hardware standby latch** on the LED circuit. Once `snd_ctl_led` is disabled and `hda::mute` / `hda::micmute` are held at `trigger=none` and `brightness=0`, `p` and `0` work cleanly and reliably even if the F8 LED stays lit.

---

## Permanent Fix (Distro-Agnostic Linux)

Works on **Arch / Omarchy**, **Ubuntu / Debian**, **Fedora**, and any systemd/udev Linux distribution.

### Automated Install

```bash
curl -fsSL https://raw.githubusercontent.com/awais-ashfaq/hp-elitebook-630-g9-keyboard-fix/main/scripts/install.sh | sudo bash
```

[`scripts/install.sh`](scripts/install.sh) installs the `modprobe.d` blacklist and `udev` rule, reloads `udev`, unloads `snd_ctl_led` live, forces both sysfs LEDs off, and prints a verification summary.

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

2. **Add the `udev` rule to force HDA mute LEDs off:**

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

4. **Optional — Rebuild initramfs (only if your distro packs ALSA modules into initramfs):**

   - **Arch / Omarchy:** `sudo mkinitcpio -P` (or `sudo limine-mkinitcpio` if using Limine hooks)
   - **Ubuntu / Debian:** `sudo update-initramfs -u`
   - **Fedora:** `sudo dracut --regenerate-all --force`

### Verification (`diagnose.sh`)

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

# Confirm modprobe resolves snd_ctl_led to /bin/true
modprobe -c | grep snd_ctl_led
```

Type `p0` on the built-in keyboard—it should register cleanly immediately and persist across reboots and suspend/resume.

### Uninstall (`uninstall.sh`)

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

Because Windows' vendor audio driver drives the same Realtek ALC236 GPIO mute LED pins, it triggers the exact same `p` → `q` / `0` → `1` electrical coupling:

1. **Quick workaround:** Unmute the microphone (and speakers) in Windows Sound Settings or toggle **F8** so the mic-mute LED switches off. Once the driver stops driving the LED line, `p` and `0` recover immediately.
2. **Persistent driver workaround:** Replace the HP/Realtek vendor audio driver with Microsoft's generic class driver, which does not drive the vendor-specific ALC236 GPIO keyboard LEDs:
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
└── README.md                           # Full debugging postmortem, root cause, and fixes
```

## License

Released under the [MIT License](LICENSE).
