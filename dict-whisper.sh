#!/usr/bin/env bash
# dict-whisper.sh — Local voice dictation with whisper.cpp
# Usage:
#   dict-whisper [en|es|auto]    # default: en
#
# Terminal: unlimited recording → Ctrl+C to stop → clipboard
# Shortcut: records up to MAX_SECS → clipboard
#   Stop early: bind `pkill arecord` to a second shortcut (e.g. Alt+Shift+V)

set -euo pipefail

# --- DEPENDENCY CHECK ---
if ! command -v whisper-cli >/dev/null 2>&1 || ! command -v perl >/dev/null 2>&1; then
  echo "ERROR: Required dependencies ('whisper-cli' and 'perl') are missing." >&2
  notify-send -a "Whisper Dictate" "Dependency Error" "Required tools ('whisper-cli' and/or 'perl') are not installed." 2>/dev/null || true
  exit 1
fi

HAS_RECORDER=0
for cmd in pw-record parecord arecord; do
  if command -v "$cmd" >/dev/null 2>&1; then
    HAS_RECORDER=1
    break
  fi
done

if [[ "$HAS_RECORDER" -eq 0 ]]; then
  echo "ERROR: No recording utility found (checked: pw-record, parecord, arecord)." >&2
  notify-send -a "Whisper Dictate" "Dependency Error" "No recording utility found (install alsa-utils, pipewire, or pulseaudio)." 2>/dev/null || true
  exit 1
fi

# --- CLIPBOARD DEPS ---
IS_WAYLAND=0
if [[ "${XDG_SESSION_TYPE:-}" == "wayland" || -n "${WAYLAND_DISPLAY:-}" ]]; then
  IS_WAYLAND=1
  if ! command -v wl-copy >/dev/null 2>&1 && ! command -v xclip >/dev/null 2>&1; then
    echo "ERROR: Wayland detected but neither 'wl-copy' nor 'xclip' is installed." >&2
    notify-send -a "Whisper Dictate" "Dependency Error" "Install 'wl-clipboard' or 'xclip'." 2>/dev/null || true
    exit 1
  fi
else
  if ! command -v xclip >/dev/null 2>&1; then
    echo "ERROR: X11 detected but 'xclip' is not installed." >&2
    notify-send -a "Whisper Dictate" "Dependency Error" "Install 'xclip'." 2>/dev/null || true
    exit 1
  fi
fi

# --- COLOR STYLING ---
COLOR_RESET=""
COLOR_BOLD=""
COLOR_GREEN=""
COLOR_RED=""
COLOR_CYAN=""
COLOR_YELLOW=""
COLOR_GRAY=""

if [[ -t 2 ]]; then
  COLOR_RESET="\e[0m"
  COLOR_BOLD="\e[1m"
  COLOR_GREEN="\e[32m"
  COLOR_RED="\e[31m"
  COLOR_CYAN="\e[36m"
  COLOR_YELLOW="\e[33m"
  COLOR_GRAY="\e[90m"
fi

# English-first (raw dictation to Claude/terminal). Pass es / auto to override.
WHISPER_LANG="${1:-en}"
# MODEL="${WHISPER_MODEL:-/usr/share/whisper.cpp/models/ggml-small-q8_0.bin}"
MODEL="${WHISPER_MODEL:-/usr/share/whisper.cpp/models/ggml-base-q8_0.bin}"
AUDIO=$(mktemp /tmp/whisper_dictate.XXXXXX)
MAX_SECS=180
APP_NAME="Whisper Dictate"

trap 'rm -f "$AUDIO"' EXIT

copy_to_clipboard() {
  if [[ "$IS_WAYLAND" -eq 1 ]] && command -v wl-copy >/dev/null 2>&1; then
    printf '%s' "$1" | wl-copy
  else
    printf '%s' "$1" | xclip -selection clipboard
  fi
}

send_notify() {
  local summary="$1"
  local body="${2:-}"
  local body_short="${body:0:120}"
  [[ ${#body} -gt 120 ]] && body_short+="..."
  notify-send -a "$APP_NAME" "$summary" "$body_short" 2>/dev/null || true
}

check_hallucination() {
  local text="$1"
  echo "$text" | perl -Mutf8 -C -e '
    undef $/;
    my $text = <STDIN>;
    if ($text =~ /\b([[:alpha:]]{3,})\b(?:[[:punct:]\s]+\1\b){3,}/i) {
      exit 1;
    }
    my $clean = $text;
    $clean =~ s/[[:punct:]]//g;
    my @words = grep { length($_) >= 3 } split /\s+/, lc($clean);
    my $total = scalar @words;
    if ($total >= 6) {
      my %counts;
      $counts{$_}++ for @words;
      for (keys %counts) {
        if ($counts{$_} / $total > 0.45) {
          exit 1;
        }
      }
    }
    exit 0;
  '
}


# --- DETECT RECORDER ---
REC_CMD=()
REC_BACKEND="${WHISPER_RECORDER:-}"

if [[ -z "$REC_BACKEND" ]]; then
  if command -v pw-record >/dev/null 2>&1; then
    REC_BACKEND="pw-record"
  elif command -v parecord >/dev/null 2>&1; then
    REC_BACKEND="parecord"
  else
    REC_BACKEND="arecord"
  fi
fi

case "$REC_BACKEND" in
  pw-record)
    REC_CMD+=(pw-record --format=s16 --rate=16000 --channels=1)
    if [[ -n "${WHISPER_AUDIO_DEVICE:-}" ]]; then
      REC_CMD+=(--target "$WHISPER_AUDIO_DEVICE")
    fi
    ;;
  parecord)
    REC_CMD+=(parecord --format=s16le --rate=16000 --channels=1)
    if [[ -n "${WHISPER_AUDIO_DEVICE:-}" ]]; then
      REC_CMD+=(--device="$WHISPER_AUDIO_DEVICE")
    fi
    ;;
  arecord|*)
    REC_CMD+=(arecord -t wav -f S16_LE -r 16000 -c 1)
    if [[ -n "${WHISPER_AUDIO_DEVICE:-}" ]]; then
      REC_CMD+=(-D "$WHISPER_AUDIO_DEVICE")
    fi
    ;;
esac

if [ -t 0 ]; then
  echo -e "\n${COLOR_CYAN}🎤 Recording...${COLOR_RESET} (Press ${COLOR_BOLD}Ctrl+C${COLOR_RESET} to stop) [using ${COLOR_YELLOW}$REC_BACKEND${COLOR_RESET}]" >&2
  send_notify "🎤 Recording..." "Speak now. Press Ctrl+C in terminal to stop."
  "${REC_CMD[@]}" "$AUDIO" 2>/dev/null &
  REC_PID=$!
  trap 'echo -e "\n${COLOR_YELLOW}⏸ Stopping recording...${COLOR_RESET}" >&2; kill "$REC_PID" 2>/dev/null || true' INT
  wait "$REC_PID" 2>/dev/null || true
  trap - INT
else
  send_notify "🎤 Recording..." "Speak now — up to ${MAX_SECS}s. Use stop shortcut to end early."
  if [[ "$REC_BACKEND" == "arecord" ]]; then
    "${REC_CMD[@]}" -d "$MAX_SECS" "$AUDIO" 2>/dev/null
  else
    timeout "${MAX_SECS}s" "${REC_CMD[@]}" "$AUDIO" 2>/dev/null || true
  fi
fi

# Check if file has audio content (WAV header is 44 bytes)
if [ ! -s "$AUDIO" ] || [ "$(wc -c < "$AUDIO" 2>/dev/null || echo 0)" -le 44 ]; then
  send_notify "⚠️ Recording failed" "No audio was captured."
  echo -e "${COLOR_RED}ERROR:${COLOR_RESET} Recording failed (no audio captured)." >&2
  exit 1
fi

echo -e "${COLOR_CYAN}⏳ Transcribing ($WHISPER_LANG)...${COLOR_RESET}" >&2
# -mc 0: no carried text context (whisper.cpp anti-repeat-loop fix)
# -sns : suppress non-speech tokens ([BLANK_AUDIO], [cough], ...)
OUTPUT=$(whisper-cli -m "$MODEL" -l "$WHISPER_LANG" -nt -mc 0 -sns -f "$AUDIO" 2>/dev/null)

# Join lines, collapse consecutive duplicate words (offline stutter cleanup), trim.
TEXT=$(printf '%s\n' "$OUTPUT" \
  | tr '\n' ' ' \
  | perl -pe '1 while s/\b(\w+)(\s+\1\b)+/$1/gi' \
  | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

if [[ -z "$TEXT" ]]; then
  send_notify "⚠️ Transcription empty" "No speech was recognized."
  echo -e "${COLOR_RED}ERROR:${COLOR_RESET} Transcription resulted in empty text." >&2
  exit 1
fi

if ! check_hallucination "$TEXT"; then
  send_notify "⚠️ Transcription rejected" "Hallucination/repetition detected."
  echo -e "${COLOR_RED}ERROR:${COLOR_RESET} Hallucination/repetition detected in transcription. Clipboard untouched." >&2
  echo -e "${COLOR_GRAY}Rejected output:${COLOR_RESET} $TEXT" >&2
  exit 1
fi

copy_to_clipboard "$TEXT"
echo -e "\n${COLOR_GREEN}${COLOR_BOLD}✓ Copied to clipboard:${COLOR_RESET}" >&2
echo -e "${COLOR_GRAY}------------------------------------------------------------${COLOR_RESET}" >&2
echo "$TEXT"
echo -e "${COLOR_GRAY}------------------------------------------------------------${COLOR_RESET}\n" >&2
send_notify "✓ Copied to clipboard" "$TEXT"


