# Fix Built-in Microphone Volume Stuck at 100% on Linux (PipeWire / WirePlumber)

<!--
tags: linux, ubuntu, pipewire, wireplumber, microphone, mic-volume, alsa,
      amd, acp6x, renoir, acp, family-17h, realtek, built-in-mic,
      asus, strix, rog, g513, g513ie, g513ic, g513ih, g513im, g513qm,
      g513qr, g513qy, g513rc, g513rm, g15, tuf, zephyrus,
      gnome, pulseaudio, volume-reset, 100-percent, mic-fix,
      lua-hook, alsa_card, pci-0000_06_00.6, analog-input-internal-mic
-->

> **TL;DR** — GNOME (and other desktop environments) silently reset the built-in
> microphone to 100 % every time the default audio source changes (e.g. Bluetooth
> connect/disconnect). This WirePlumber Lua hook catches the reset and snaps volume
> back to 20 % within a fraction of a second — no cron, no systemd timers, no
> external scripts.

---

## Table of Contents

- [Problem](#problem)
- [Root Cause](#root-cause)
- [How the Fix Works](#how-the-fix-works)
- [Affected Hardware](#affected-hardware)
- [Requirements](#requirements)
- [Installation](#installation)
- [Verification](#verification)
- [Customization](#customization)
- [Uninstall / Rollback](#uninstall--rollback)
- [FAQ](#faq)
- [Troubleshooting](#troubleshooting)
- [File Reference](#file-reference)
- [License](#license)

---

## Problem

On many ASUS (and other AMD-based) laptops the **built-in microphone** works
correctly only at **~20 % volume**. At 100 % the signal is heavily clipped and
distorted — you sound like a broken robot to everyone on a call.

The real annoyance: **Linux keeps resetting it to 100 %**. Every time you
connect or disconnect Bluetooth audio, switch profiles, or sometimes just
resume from suspend — volume jumps right back to maximum.

Manually running `wpctl set-volume <id> 0.20` works for a moment, but the
value does not survive the next source switch.

**Tested on:** Ubuntu 22.04 / 23.10 / 24.04 / 24.10 / 25.10. The behavior is
consistent across versions because it originates in the GNOME + WirePlumber
interaction, not in a specific Ubuntu release.

---

## Root Cause

1. **GNOME Sound Settings** (and `gnome-shell` via `gsd-media-keys`) write
   `volume = 1.0` (100 %) to the default source every time the default source
   selection changes.
2. WirePlumber's built-in `store-or-restore-routes` hook then **persists** that
   1.0 value to its state database.
3. On the next restore cycle the saved 1.0 is applied — making the reset
   permanent until someone manually intervenes.

This is a long-standing behavior, not a bug per se — GNOME assumes the driver
should handle hardware gain limits, but the `snd_acp6x` / `snd_hda_intel`
drivers for these AMD audio codecs expose the full 0–100 % range without any
soft clipping.

---

## How the Fix Works

A single **Lua hook** is loaded natively inside WirePlumber (no external
processes). It:

1. Listens for `device-params-changed` events filtered to `Route` parameter
   changes.
2. Fires **after** the built-in `store-or-restore-routes` hook (so the "bad"
   value is already written).
3. Checks if the device is the target ALSA card and the route is
   `analog-input-internal-mic`.
4. Compares channel volumes against the target (**0.008 cubic** = 20 % displayed).
5. If any channel deviates beyond tolerance (±0.001), it rewrites the Route
   param with the correct volume and `save = true` so WirePlumber persists it.
6. A tolerance guard prevents infinite loops — if volume is already at target,
   the hook exits with a no-op.

**Result:** even when GNOME pushes 1.0, the hook corrects it to 0.008 on the
very same event cycle. Users, Bluetooth devices, and USB microphones are
completely unaffected.

### Volume Math

PipeWire stores volumes in **cubic scale**:

```
displayed = cubic ^ (1/3)
cubic     = displayed ^ 3
```

| Displayed % | Cubic value |
|:-----------:|:-----------:|
| 20 %        | 0.008       |
| 50 %        | 0.125       |
| 100 %       | 1.000       |

---

## Affected Hardware

This fix was developed on and is confirmed working with:

| Component | Value |
|-----------|-------|
| **Laptop** | ASUS ROG Strix G513IE-HF056 (MB v1.0) |
| **APU** | AMD Ryzen 7 5800H (Cezanne) |
| **Audio codec** | AMD ACP6x / Family 17h/19h HD Audio |
| **ALSA card name** | `alsa_card.pci-0000_06_00.6` |
| **Mic route** | `analog-input-internal-mic` |
| **Driver** | `snd_acp6x` / `snd_hda_intel` |

### Should work on similar hardware

The same ACP6x / Family 17h codec and internal mic clipping behavior is
reported on many ASUS ROG / TUF / Zephyrus models and some non-ASUS AMD
laptops. If `wpctl status` shows a source containing **"Family 17h"** or your
ALSA card is `pci-0000_06_00.6`, this fix very likely applies to you. See the
[Customization](#customization) section if your card name differs.

---

## Requirements

- **PipeWire** ≥ 0.3.x with **WirePlumber** ≥ 0.4.x (default on Ubuntu ≥ 22.04
  and Fedora ≥ 34)
- `wpctl` available in `$PATH`
- User-level systemd (for `systemctl --user restart wireplumber`)

Check:

```bash
wpctl --version          # WirePlumber version
pipewire --version       # PipeWire version
wpctl status             # should list Audio devices and sources
```

---

## Installation

```bash
# Clone or download the repo
git clone https://github.com/verasminsk/asus-strix-microphone.git
cd asus-strix-microphone

# Run the installer
chmod +x 08-install-lua-hook.sh
./08-install-lua-hook.sh
```

The script will:

1. Copy `fix-mic-volume.lua` to `~/.config/wireplumber/scripts/`
2. Create the WirePlumber config fragment at
   `~/.config/wireplumber/wireplumber.conf.d/50-fix-mic-volume.conf`
3. Restart `wireplumber.service` (user scope)
4. Run a basic sanity check

No root / sudo required — everything lives in your home directory.

---

## Verification

After installation:

```bash
# Watch the hook in real time
journalctl --user -u wireplumber -f | grep fix-mic

# Trigger a volume change (e.g. connect/disconnect Bluetooth)
# or manually:
MIC_ID=$(wpctl status | grep "Family 17h" | grep -oP '\d+(?=\.)' | head -1)
wpctl set-volume "$MIC_ID" 1.0    # simulate GNOME reset
sleep 2
wpctl get-volume "$MIC_ID"        # should show ≈0.20
```

If logs show `fixing mic volume: 1.000000 -> 0.008000` and the volume returns
to ~0.20 — everything is working.

---

## Customization

### Different ALSA card name

Find your card name:

```bash
wpctl status | grep "alsa_card"
```

Edit `~/.config/wireplumber/scripts/fix-mic-volume.lua` and update:

```lua
local DEVICE_NAME = "alsa_card.pci-0000_XX_XX.X"   -- your card
```

### Different target volume

Change the target in the same file:

```lua
local TARGET_CUBIC = 0.008    -- 20 % displayed
```

Use the formula: `TARGET_CUBIC = (desired_percent / 100) ^ 3`

| Desired % | Cubic value |
|:---------:|:-----------:|
| 10 %      | 0.001       |
| 15 %      | 0.003375    |
| 20 %      | 0.008       |
| 25 %      | 0.015625    |
| 30 %      | 0.027       |

After editing, restart WirePlumber:

```bash
systemctl --user restart wireplumber.service
```

### Different route name

If your mic route is not `analog-input-internal-mic`:

```bash
wpctl status   # find the source name
```

Update `ROUTE_NAME` in the Lua script accordingly.

---

## Uninstall / Rollback

```bash
rm ~/.config/wireplumber/scripts/fix-mic-volume.lua
rm ~/.config/wireplumber/wireplumber.conf.d/50-fix-mic-volume.conf
systemctl --user restart wireplumber.service
```

WirePlumber returns to default behavior. No system files are modified.

---

## FAQ

### Q: Why not just use `wpctl set-volume` in a cron / systemd timer?

Timers poll at a fixed interval. Between polls, volume stays at 100 % and your
call participants hear distortion. The Lua hook reacts to the actual param
change event — the correction happens on the same WirePlumber event cycle, so
the "bad" volume effectively never reaches the hardware.

### Q: Will this affect my USB mic / headset / Bluetooth audio?

No. The hook checks `device.name` against a specific ALSA card identifier. Any
device that does not match is completely ignored.

### Q: Could this cause an infinite loop?

No. The tolerance check (`TOLERANCE = 0.001`) ensures that once the volume is
at the target value, the hook exits with a no-op. The sequence is:
GNOME sets 1.0 → event fires → hook fixes to 0.008 → event fires again → hook
sees volume is already at target → does nothing.

### Q: Does the fix survive reboots?

Yes. The config files live in `~/.config/wireplumber/` which WirePlumber reads
on every start. There is nothing to re-enable.

### Q: Does this work on Wayland and X11?

Yes. The hook operates inside WirePlumber which is session-type agnostic.

### Q: What if I use KDE / XFCE / Sway instead of GNOME?

The hook works with any desktop environment running WirePlumber. GNOME is the
most aggressive at resetting volume, but other DEs can trigger similar
behavior through `pavucontrol`, PipeWire profile switches, or Bluetooth
reconnects. The fix is effective regardless of the source of the volume change.

### Q: My ALSA card name is different — how do I find it?

```bash
wpctl status
# Look under "Audio > Devices" for your built-in audio.
# Or:
pw-cli list-objects Device | grep -A2 "device.name"
```

### Q: I want a different volume level, not 20 %.

See the [Customization](#customization) section. Short version: change
`TARGET_CUBIC` in the Lua script using `(percent / 100) ^ 3`.

### Q: Why 20 % specifically?

On the ACP6x / Family 17h codec, the ADC gain curve is extremely steep.
Anything above ~25 % introduces significant clipping on the internal MEMS
microphone. 20 % provides clean capture with good signal-to-noise ratio. Your
hardware may differ — test with `arecord` or a voice call and adjust to taste.

### Q: Is this a PipeWire bug?

Not exactly. PipeWire and WirePlumber expose the full range reported by the
ALSA driver. The driver does not clamp the gain to a safe range for the
specific microphone, and GNOME assumes 100 % is a valid default. It is a gap
between multiple layers rather than a single bug.

---

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| WirePlumber fails to start after install | Check syntax: `journalctl --user -u wireplumber -n 30`. Remove the config files (see [Uninstall](#uninstall--rollback)) to restore default behavior. |
| Hook never fires | Verify `DEVICE_NAME` matches your card. Run `pw-cli list-objects Device \| grep device.name`. |
| Volume stays at 100 % | Check that `50-fix-mic-volume.conf` is in the correct directory and the filename in `name = ...` matches the actual Lua script name. |
| "No relevant log lines" during install | The hook only fires when a Route param change occurs. Trigger one by toggling Bluetooth or running `wpctl set-volume <id> 1.0`. |

---

## File Reference

```
.
├── 08-install-lua-hook.sh          # Installer script
├── fix-mic-volume.lua              # WirePlumber Lua hook (the actual fix)
└── README.md                       # This file
```

### Installed file locations

| File | Path |
|------|------|
| Lua hook | `~/.config/wireplumber/scripts/fix-mic-volume.lua` |
| WP config | `~/.config/wireplumber/wireplumber.conf.d/50-fix-mic-volume.conf` |

---

## License

MIT — do whatever you want with it. If it helps you, star the repo.

---

**Keywords:** linux mic volume resets to 100, pipewire microphone too loud,
wireplumber mic fix, ASUS ROG mic clipping, AMD ACP6x microphone,
Family 17h mic distortion, ubuntu microphone volume keeps changing,
gnome resets mic volume, built-in mic unusable linux, wpctl set-volume
not persistent, snd_acp6x mic gain, alsa mic volume jumps back,
pci-0000_06_00.6 microphone fix
