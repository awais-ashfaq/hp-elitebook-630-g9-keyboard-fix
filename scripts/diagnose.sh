#!/usr/bin/env bash
set -euo pipefail
export PATH="${PATH}:/usr/sbin:/sbin"

# Read-only diagnostic script for HP EliteBook 630 G9 HDA LED / keyboard matrix quirk.
# Safe to run without root; does not modify system state or collect serial numbers/UUIDs.

section() {
    printf '\n=== %s ===\n' "$1"
}

read_dmi() {
    local field="$1"
    local path="/sys/class/dmi/id/${field}"
    if [[ -r "${path}" ]]; then
        cat "${path}"
    else
        echo "unavailable"
    fi
}

section "System & Firmware"
echo "Product : $(read_dmi product_name)"
echo "BIOS    : $(read_dmi bios_version) ($(read_dmi bios_date))"
echo "EC      : $(read_dmi ec_firmware_release)"
echo "Kernel  : $(uname -r)"

section "Loaded Audio / LED Kernel Modules (lsmod)"
if command -v lsmod >/dev/null 2>&1; then
    if ! lsmod | grep -E '^(snd_ctl_led|snd_hda_codec_alc269|snd_hda_codec_realtek|snd_sof_pci_intel_tgl|snd_hda_intel)\b'; then
        echo "(none of the tracked audio/LED modules are loaded)"
    fi
else
    echo "lsmod not available"
fi

section "Audio PCI Controller (lspci -nnk)"
if command -v lspci >/dev/null 2>&1; then
    lspci -nnk | awk '
        /^[^[:space:]]/ { show = (/Audio|Multimedia audio/) ? 1 : 0 }
        show { print }
    '
else
    echo "lspci not available"
fi

section "HDA Codec & GPIO Summary (/proc/asound/card*/codec*)"
shopt -s nullglob
codecs=(/proc/asound/card*/codec*)
shopt -u nullglob
if [[ ${#codecs[@]} -gt 0 ]]; then
    for codec in "${codecs[@]}"; do
        echo "-- ${codec} --"
        grep -E '^(Codec:|Vendor Id:|Subsystem Id:|Revision Id:|GPIO:|  IO\[)' "${codec}" 2>/dev/null || true
    done
else
    echo "(no /proc/asound/card*/codec* files found)"
fi

section "Mute LED Sysfs Devices (/sys/class/leds/*mute*)"
shopt -s nullglob
mute_leds=(/sys/class/leds/*mute*)
shopt -u nullglob
if [[ ${#mute_leds[@]} -gt 0 ]]; then
    for led in "${mute_leds[@]}"; do
        name="$(basename "${led}")"
        target="$(readlink -f "${led}" 2>/dev/null || echo unknown)"
        brightness="$(cat "${led}/brightness" 2>/dev/null || echo unreadable)"
        max_brightness="$(cat "${led}/max_brightness" 2>/dev/null || echo unreadable)"
        trigger="$(grep -o '\[[^]]*\]' "${led}/trigger" 2>/dev/null || echo unreadable)"
        echo "${name}:"
        echo "  device         : ${target}"
        echo "  brightness     : ${brightness} / ${max_brightness}"
        echo "  active trigger : ${trigger}"
    done
else
    echo "(no /sys/class/leds/*mute* devices found)"
fi

section "Installed Fix Configuration"
for cfg in /etc/modprobe.d/disable-snd-ctl-led.conf /etc/udev/rules.d/99-disable-hda-kbd-leds.rules; do
    if [[ -f "${cfg}" ]]; then
        echo "[PRESENT] ${cfg}"
        sed 's/^/  /' "${cfg}"
    else
        echo "[ABSENT]  ${cfg}"
    fi
done

section "Kernel Log Excerpt (dmesg)"
if command -v dmesg >/dev/null 2>&1; then
    if dmesg_out="$(dmesg 2>/dev/null)"; then
        filtered="$(printf '%s\n' "${dmesg_out}" | grep -Ei 'snd_ctl_led|alc236|alc269|hda::|sof-audio|i8042' | tail -n 40 || true)"
        if [[ -n "${filtered}" ]]; then
            printf '%s\n' "${filtered}"
        else
            echo "(no matching audio/LED/i8042 lines in dmesg)"
        fi
    else
        echo "(dmesg requires elevated privileges on this system; re-run with sudo to include kernel logs)"
    fi
else
    echo "dmesg not available"
fi

section "Quick Assessment"
if grep -q '^snd_ctl_led ' /proc/modules 2>/dev/null; then
    echo "WARNING: snd_ctl_led is currently loaded."
    echo "  Live test: run 'sudo modprobe -r snd_ctl_led' and test typing 'p' and '0'."
else
    echo "OK: snd_ctl_led is not loaded."
fi

if [[ -f /etc/modprobe.d/disable-snd-ctl-led.conf && -f /etc/udev/rules.d/99-disable-hda-kbd-leds.rules ]]; then
    echo "OK: Persistent modprobe and udev fix files are installed."
else
    echo "INFO: Persistent fix files are not fully installed (run scripts/install.sh)."
fi

lit_led=0
if [[ ${#mute_leds[@]} -gt 0 ]]; then
    for led in "${mute_leds[@]}"; do
        b="$(cat "${led}/brightness" 2>/dev/null || echo 0)"
        if [[ "${b}" != "0" ]]; then
            echo "WARNING: $(basename "${led}") is energized (brightness=${b})."
            lit_led=1
        fi
    done
    if [[ "${lit_led}" -eq 0 ]]; then
        echo "OK: All detected mute LEDs report brightness=0."
        echo "    (If the physical F8 yellow LED still stays lit, it is a harmless hardware standby latch.)"
    fi
fi
