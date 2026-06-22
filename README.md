# dict-whisper

**Talk to your Linux box. Get clean text on your clipboard. 100% local — no cloud, no API keys, no subscription.**

Press a shortcut → speak → paste anywhere. Optionally pipe it through a **local LLM** to turn a rambling brain-dump into a clean email, post, or set of notes — all on your own machine.

Built on [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (Vulkan-accelerated) + [llama.cpp](https://github.com/ggml-org/llama.cpp). No data ever leaves your computer.

> Part of a local-first AI workflow: I use this every day alongside **Claude Code** and self-hosted models to dictate prompts, commit messages, emails and notes — without shipping my voice or text to anyone's cloud.
> — [Angel Sulev](https://ansulev.com), [ANSULEV Group](https://ansulev.com) · [PROTISEC](https://protisec.com)

---

## Why

Cloud dictation (and most "AI notetakers") send your microphone to someone else's servers. For client calls, security work, or anything confidential, that's a non-starter. `dict-whisper` runs the entire pipeline — capture → transcribe → optional LLM rewrite → clipboard — on your own hardware. Fast enough on an integrated Intel/AMD GPU; no NVIDIA required.

- 🔒 **Fully offline.** Whisper + the LLM run locally. Nothing is uploaded.
- ⚡ **Fast.** `base-q8_0` (74 MB) transcribes near-instantly on a Vulkan iGPU.
- 🎙️ **Two modes.** Raw transcription, or local-LLM polish (9 rewrite styles).
- 🖥️ **X11 + Wayland.** Auto-detects `wl-copy` / `xclip`. XFCE, LabWC, Sway examples included.
- 🌍 **Multilingual.** Auto-detect, or force a language (`es`, `en`, …).

---

## Scripts

| Command | Purpose |
|---|---|
| `dict-whisper` | Raw transcription — faithful to what you said |
| `dict-rewrite-public` | Dictate + local-LLM polish — 8 rewrite styles, no brand context |

> A brand-aware variant (with company persona injection) is trivial to build — copy `dict-rewrite-public.sh` and prepend your own context block to the prompt builder.

---

## Quickstart (Arch Linux)

```bash
# 1. Dependencies
sudo pacman -S alsa-utils xclip libnotify jq
yay -S whisper.cpp                 # OpenBLAS + Vulkan build, v1.8.3+
sudo pacman -S wl-clipboard        # Wayland (LabWC / Sway)
sudo pacman -S mesa vulkan-intel   # Intel iGPU/Arc Vulkan driver

# 2. Model (recommended: quantized base, 74 MB)
sudo mkdir -p /usr/share/whisper.cpp/models
sudo wget -P /usr/share/whisper.cpp/models \
  https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base-q8_0.bin

# 3. Install (drops the .sh → command name)
git clone https://github.com/ansulev/dict-whisper.git
cd dict-whisper
mkdir -p ~/.local/bin
for s in dict-whisper dict-rewrite-public; do
  install -m 755 "$s.sh" ~/.local/bin/"$s"
done
# optional shorter command: ln -sf ~/.local/bin/dict-whisper ~/.local/bin/dictw
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc && source ~/.bashrc

# 4. Speak
dict-whisper en
```

**Debian/Ubuntu:** `sudo apt install alsa-utils xclip libnotify-bin jq` (build whisper.cpp with Vulkan — see below).
**Fedora/RHEL/Rocky:** `sudo dnf install alsa-utils xclip libnotify jq` (same).

---

## `dict-whisper` — raw dictation

Raw transcription, no LLM. What you say is what you get (with Whisper punctuation).

```bash
dict-whisper [en|es|auto]    # default: en (raw dictation to Claude/terminal)
```

- **Terminal mode:** speak as long as you want, press **Ctrl+C** to stop. Transcribes and copies to clipboard.
- **Shortcut mode** (no terminal): records up to `MAX_SECS` (default 180s). Bind a second shortcut to `pkill arecord` to stop early.

---

## `dict-rewrite-public` — dictate + local-LLM rewrite

Dictate, then a local `llama-server` cleans it up into the style you ask for. Removes filler, false starts and `[BLANK_AUDIO]` artifacts.

```bash
dict-rewrite-public [mode] [lang]    # default: copy es
```

| Mode | Output |
|---|---|
| `copy` | Clean publishable copy, format inferred (default) |
| `linkedin` | Professional post |
| `email` | Email body — direct, no fluff |
| `whatsapp` | Short message (3–4 sentences) |
| `blog` | Article paragraph / section |
| `notes` | Cleaned brain-dump, all ideas preserved |
| `meeting` | Summary + decisions + action items |
| `general` | Grammar/punctuation fix only, no rewrite |

```bash
dict-rewrite-public email en
dict-rewrite-public meeting es
LLM_URL=http://localhost:8009/completion dict-rewrite-public linkedin es
```

### LLM setup (llama.cpp)

```bash
llama-server -m /path/to/model.gguf --port 8008 --ctx-size 4096
curl http://localhost:8008/health
```

> Default endpoint: `http://localhost:8008/completion` (override with `$LLM_URL`).
> Model selection is server-side — swap the GGUF in `llama-server`, not in the script.
> The script auto-tunes sampling for *instruct* vs *thinking* models (detected via `/v1/models`).

---

## Desktop shortcuts

### XFCE4 (X11) — Settings → Keyboard → Application Shortcuts

| Shortcut | Command | Action |
|---|---|---|
| `Alt+V` | `dict-whisper es` | Start raw dictation (ES) |
| `Alt+B` | `dict-whisper en` | Start raw dictation (EN) |
| `Alt+Shift+V` | `pkill arecord` | Stop any active recording |
| `Alt+G` | `dict-rewrite-public copy es` | Dictate → clean copy |
| `Alt+E` | `dict-rewrite-public email en` | Dictate → email |

### LabWC — `~/.config/labwc/rc.xml`

```xml
<keybind key="A-v"><action name="Execute"><command>dict-whisper es</command></action></keybind>
<keybind key="A-S-v"><action name="Execute"><command>pkill arecord</command></action></keybind>
<keybind key="A-g"><action name="Execute"><command>dict-rewrite-public copy es</command></action></keybind>
```

### Sway — `~/.config/sway/config`

```bash
bindsym --release Alt+v       exec dict-whisper es
bindsym --release Alt+Shift+v exec pkill arecord
bindsym --release Alt+g       exec dict-rewrite-public copy es
```

> Scripts auto-detect `XDG_SESSION_TYPE` and use `wl-copy` (Wayland) or `xclip` (X11). No config needed when switching.

---

## Verify Vulkan acceleration

```bash
whisper-cli -m /usr/share/whisper.cpp/models/ggml-base-q8_0.bin \
  -f /usr/share/sounds/alsa/Front_Left.wav -l en 2>&1 | grep -iE "vulkan|gpu"
```

Expected: `ggml_vulkan: Found 1 Vulkan devices` + `use gpu = 1`.
If empty: `sudo pacman -S mesa vulkan-intel vulkan-tools && vulkaninfo --summary`.

## Build whisper.cpp with Vulkan (non-Arch)

```bash
git clone https://github.com/ggml-org/whisper.cpp.git && cd whisper.cpp
cmake -B build -DGGML_VULKAN=1
cmake --build build -j"$(nproc)" --config Release
sudo cp build/bin/whisper-cli /usr/local/bin/
```

---

## Models

| Model file | Size | Quality | Notes |
|---|---|---|---|
| `ggml-base-q8_0.bin` | 74 MB | Near-F16 | **Recommended** |
| `ggml-base-q5_1.bin` | 60 MB | Very good | Lighter |
| `ggml-base.bin` | 142 MB | F16 reference | Compare |
| `ggml-small-q8_0.bin` | 233 MB | Better | Slower load |
| `ggml-medium-q8_0.bin` | 790 MB | Best offline | Dense/accented audio |

> `small`/`medium` are *larger* than `base` — only worth it for specialist vocabulary or heavy accents.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| Empty clipboard | Run `dict-whisper en` in a terminal; check `command -v whisper-cli` |
| No notification on shortcut | `sudo pacman -S libnotify xfce4-notifyd && systemctl --user enable --now xfce4-notifyd` |
| LLM not reachable | `llama-server -m model.gguf --port 8008 &` then `curl http://localhost:8008/health` |
| No Vulkan device | `sudo pacman -S mesa vulkan-intel vulkan-tools && vulkaninfo --summary && reboot` |

Syntax-check a script: `bash -n dict-rewrite-public.sh && echo OK`

> **Note:** whitespace trimming uses `sed`, never `xargs` — `xargs` aborts on unbalanced apostrophes in transcripts (`unmatched single quote`). If you fork, keep it that way.

---

## Roadmap

- [x] Raw dictation — unlimited (Ctrl+C) + timed shortcut mode
- [x] Desktop notifications (recording start + result)
- [x] Wayland / LabWC / Sway auto-detect (wl-copy / xclip)
- [x] Local-LLM rewrite — 8 modes, instruct/thinking auto-tuning
- [ ] Android via Termux
- [ ] Agent mode — summarise active tab, draft replies

---

## License

MIT — fork freely. See [LICENSE](LICENSE).

---

Built by [**Angel Sulev**](https://ansulev.com) — [ANSULEV Group](https://ansulev.com).
Local-first AI, cybersecurity & automation: [**PROTISEC**](https://protisec.com) · privacy-respecting by design.
If this saved you from yet another cloud subscription, a ⭐ helps.
