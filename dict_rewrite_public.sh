#!/usr/bin/env bash
# ============================================================
# dict_rewrite_public.sh - Voice dictation + LLM rewrite (generic, no brand)
# ============================================================
# Requires: whisper.cpp, llama-server, alsa-utils, xclip/wl-clipboard,
#           libnotify, jq, curl, perl
#
# Usage:
#   dict_rewrite_public [mode] [lang]
#
# Modes:
#   copy      - Generic publishable copy (default)
#   linkedin  - Professional post
#   email     - Email reply
#   whatsapp  - Short message for WhatsApp / Slack
#   blog      - Blog paragraph or article section
#   notes     - Clean brain dump, preserve all ideas
#   meeting   - Recap + decisions + action items
#   general   - Grammar fix only, no rewrite
#
# Languages: es (default), en, auto
#
# Override LLM model:
#   LLM_URL=http://localhost:8009/completion dict_rewrite_public
# ============================================================

set -euo pipefail

# --- DEPENDENCY CHECK ---
if ! command -v whisper-cli >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1 || ! command -v perl >/dev/null 2>&1; then
  echo "ERROR: Required dependencies (whisper-cli, curl, jq, perl) are missing." >&2
  notify-send -a "Whisper Rewrite" "Dependency Error" "Required tool is not installed." 2>/dev/null || true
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
  notify-send -a "Whisper Rewrite" "Dependency Error" "No recording utility found (install alsa-utils, pipewire, or pulseaudio)." 2>/dev/null || true
  exit 1
fi

# --- CLIPBOARD DEPS ---
IS_WAYLAND=0
if [[ "${XDG_SESSION_TYPE:-}" == "wayland" || -n "${WAYLAND_DISPLAY:-}" ]]; then
  IS_WAYLAND=1
  if ! command -v wl-copy >/dev/null 2>&1 && ! command -v xclip >/dev/null 2>&1; then
    echo "ERROR: Wayland detected but neither 'wl-copy' nor 'xclip' is installed." >&2
    notify-send -a "Whisper Rewrite" "Dependency Error" "Install 'wl-clipboard' or 'xclip'." 2>/dev/null || true
    exit 1
  fi
else
  if ! command -v xclip >/dev/null 2>&1; then
    echo "ERROR: X11 detected but 'xclip' is not installed." >&2
    notify-send -a "Whisper Rewrite" "Dependency Error" "Install 'xclip'." 2>/dev/null || true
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

# --- CONFIG ---
MODE="${1:-copy}"
WHISPER_LANG="${2:-es}"
# MODEL_WHISPER="${WHISPER_MODEL:-/usr/share/whisper.cpp/models/ggml-small-q8_0.bin}"
MODEL_WHISPER="${WHISPER_MODEL:-/usr/share/whisper.cpp/models/ggml-base-q8_0.bin}"
LLM_URL="${LLM_URL:-http://localhost:8008/completion}"
AUDIO=$(mktemp /tmp/whisper_rewrite.XXXXXX)
APP_NAME="Whisper Rewrite"
MAX_SECS=180

trap 'rm -f "$AUDIO"' EXIT

# --- CLIPBOARD ---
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


# --- PROMPTS ---
build_prompt() {
  local mode="$1"
  local text="$2"

  cat <<'INSTRUCTIONS'
System Instruction:
- Remove all speech stutters, false starts, and repeated words or duplicate phrases (e.g. "before before", "I I I I I", "we we").
- Strip out all audio transcription artifacts, tags, or placeholders (e.g. "[BLANK_AUDIO]", "[laughter]", "[cough]", "[sigh]").
- Retain only one clean instance of any stuttered or repeated word/phrase.
- Never output these stutters or placeholders.

INSTRUCTIONS

  case "$mode" in

    copy)
      cat <<PROMPT
Transform the following dictated text into clean, publishable copy.
Rules:
- Infer the natural format from the content (paragraph, bullets, short post, etc.)
- Do NOT impose a fixed structure. Let the content decide its own form.
- Remove speech fillers, repetition and hesitations.
- Improve clarity, flow and punch without changing the original meaning.
- No cliches. No filler openers. No summaries at the end.
- Tone: direct, credible, human. Reads like a sharp professional wrote it fast.
- Language: ${WHISPER_LANG}
- Return ONLY the final text. No meta-commentary.

Dictated input:
${text}
PROMPT
      ;;

    linkedin)
      cat <<PROMPT
Rewrite the following dictated text as a professional LinkedIn post.
Rules:
- Tone: direct, honest, expert. Suitable for a professional audience.
- No cliches: no "In today's world...", no "game-changer", no "excited to share".
- Short paragraphs, max 3-4 sentences each.
- Strong first sentence. Concrete insight or result. CTA optional, never pushy.
- Language: ${WHISPER_LANG}
- Return ONLY the final post text. No meta-commentary.

Dictated input:
${text}
PROMPT
      ;;

    email)
      cat <<PROMPT
Rewrite the following dictated text as a clear, professional email reply.
Rules:
- Tone: direct, respectful, concise.
- No unnecessary formalities, no generic openers ("Hope this finds you well").
- Get to the point in the first sentence.
- Language: ${WHISPER_LANG}
- Return ONLY the email body (no subject line). No meta-commentary.

Dictated input:
${text}
PROMPT
      ;;

    whatsapp)
      cat <<PROMPT
Rewrite the following dictated text as a short, direct WhatsApp or Slack message.
Rules:
- Conversational but professional. Max 3-4 sentences.
- Remove filler words and repetition from speech.
- Language: ${WHISPER_LANG}
- Return ONLY the final message. No meta-commentary.

Dictated input:
${text}
PROMPT
      ;;

    blog)
      cat <<PROMPT
Rewrite the following dictated text as a clear blog post paragraph or article section.
Rules:
- Tone: informative, readable, engaging. Accessible to a general audience.
- Use concrete examples if present in the original. No padding.
- Language: ${WHISPER_LANG}
- Return ONLY the final text. No meta-commentary.

Dictated input:
${text}
PROMPT
      ;;

    notes)
      cat <<PROMPT
Clean the following brain-dump / dictated notes.
Rules:
- Remove filler words and repetition from speech.
- Add minimal punctuation and paragraph breaks where natural.
- Do NOT summarise, shorten or restructure ideas.
- Preserve every idea, in original order.
- Language: ${WHISPER_LANG}
- Return ONLY the cleaned notes.

Raw notes:
${text}
PROMPT
      ;;

    meeting)
      cat <<PROMPT
Convert the following dictated meeting recap into a structured summary.
Output format (always in this order):

## Meeting Summary
[2-3 sentence context]

## Key Decisions
- [decision 1]

## Action Items
- [ ] [task] -- [owner if mentioned] -- [deadline if mentioned]

## Open Questions
- [anything unresolved]

Rules:
- Extract only what was actually mentioned. Do not invent.
- Language: ${WHISPER_LANG}
- Return ONLY the formatted summary.

Dictated recap:
${text}
PROMPT
      ;;

    general)
      cat <<PROMPT
Fix grammar, punctuation and speech fillers in the following text.
Do NOT rewrite or change the meaning. Keep the original structure and voice.
Language: ${WHISPER_LANG}
Return ONLY the corrected text. No meta-commentary.

Text:
${text}
PROMPT
      ;;

    *)
      echo "Unknown mode: $mode" >&2
      echo "Valid modes: copy linkedin email whatsapp blog notes meeting general" >&2
      exit 1
      ;;
  esac
}

# --- CHECK LLM ---
if ! curl -sf "${LLM_URL%/completion}/health" >/dev/null 2>&1; then
  send_notify "LLM not running" "Start: llama-server -m model.gguf --port 8008"
  echo -e "${COLOR_RED}ERROR:${COLOR_RESET} LLM not reachable at $LLM_URL" >&2
  exit 1
fi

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

# --- RECORD ---
if [ -t 0 ]; then
  echo -e "\n${COLOR_CYAN}🎤 Recording [$MODE/$WHISPER_LANG]...${COLOR_RESET} (Press ${COLOR_BOLD}Ctrl+C${COLOR_RESET} to stop) [using ${COLOR_YELLOW}$REC_BACKEND${COLOR_RESET}]" >&2
  send_notify "🎤 Recording [$MODE]" "Speak now. Ctrl+C in terminal to stop."
  "${REC_CMD[@]}" "$AUDIO" 2>/dev/null &
  REC_PID=$!
  trap 'echo -e "\n${COLOR_YELLOW}⏸ Stopping recording...${COLOR_RESET}" >&2; kill "$REC_PID" 2>/dev/null || true' INT
  wait "$REC_PID" 2>/dev/null || true
  trap - INT
else
  send_notify "🎤 Recording [$MODE]" "Speak now -- up to ${MAX_SECS}s."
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

# --- TRANSCRIBE ---
echo -e "${COLOR_CYAN}⏳ Transcribing ($WHISPER_LANG)...${COLOR_RESET}" >&2
RAW=$(whisper-cli -m "$MODEL_WHISPER" -l "$WHISPER_LANG" -nt -mc 0 -sns -f "$AUDIO" 2>/dev/null \
  | tr '\n' ' ' \
  | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

echo -e "${COLOR_GRAY}📝 Raw:${COLOR_RESET} \"$RAW\"" >&2

if [[ -z "$RAW" ]]; then
  send_notify "⚠️ Transcription empty" "No speech was recognized."
  echo -e "${COLOR_RED}ERROR:${COLOR_RESET} No speech recognized." >&2
  exit 1
fi

if ! check_hallucination "$RAW"; then
  send_notify "⚠️ Transcription rejected" "Hallucination/repetition detected."
  echo -e "${COLOR_RED}ERROR:${COLOR_RESET} Hallucination/repetition detected in raw transcription. Clipboard untouched." >&2
  echo -e "${COLOR_GRAY}Rejected output:${COLOR_RESET} $RAW" >&2
  exit 1
fi

send_notify "📝 Rewriting [$MODE]" "Processing with LLM..."

# --- QUERY ACTIVE MODEL TO CONFIGURE GENERATION ---
MODEL_NAME=""
PRESENCE_PENALTY="0.0"
TEMP="0.6"
TOP_P="0.95"
STRIP_THINK=1

BASE_URL="${LLM_URL%/completion}"
BASE_URL="${BASE_URL%/v1}"

if MODEL_RESP=$(curl -sf "$BASE_URL/v1/models" 2>/dev/null); then
  MODEL_NAME=$(echo "$MODEL_RESP" | jq -r '.data[0].id // empty')
fi

if [[ -n "$MODEL_NAME" ]]; then
  if [[ "$MODEL_NAME" =~ [Ii][Nn][Ss][Tt][Rr][Uu][Cc][Tt] ]]; then
    PRESENCE_PENALTY="1.5"
    TEMP="0.7"
    TOP_P="0.80"
    STRIP_THINK=0
    echo -e "${COLOR_GRAY}LLM Mode: Instruct (no-think, presence_penalty=1.5)${COLOR_RESET}" >&2
  else
    echo -e "${COLOR_GRAY}LLM Mode: Thinking (presence_penalty=0.0)${COLOR_RESET}" >&2
  fi
else
  echo -e "${COLOR_GRAY}LLM Mode: Unknown (fallback to Thinking, presence_penalty=0.0)${COLOR_RESET}" >&2
fi

# --- LLM REWRITE ---
PROMPT_TEXT=$(build_prompt "$MODE" "$RAW")

REFINED_RAW=$(curl -sf "$LLM_URL" \
  -H "Content-Type: application/json" \
  -d "$(jq -n \
    --arg prompt "$PROMPT_TEXT" \
    --argjson temp "$TEMP" \
    --argjson top_p "$TOP_P" \
    --argjson pp "$PRESENCE_PENALTY" \
    '{prompt: $prompt, n_predict: 1024, temperature: $temp, top_p: $top_p, top_k: 20, min_p: 0.0, presence_penalty: $pp, stream: false}'
  )" \
  | jq -r '.content // empty')

if [[ "$STRIP_THINK" -eq 1 ]]; then
  REFINED=$(echo "$REFINED_RAW" | perl -0777 -pe 's/<(think|thought)>.*?(?:<\/\1>|\z)\s*//gs; s/^\s+|\s+$//g')
else
  REFINED=$(echo "$REFINED_RAW" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
fi

if [[ -z "$REFINED" ]]; then
  echo "LLM returned empty. Falling back to raw transcription." >&2
  REFINED="$RAW"
fi

# --- CLIPBOARD ---
copy_to_clipboard "$REFINED"
echo -e "\n${COLOR_GREEN}${COLOR_BOLD}✓ Done [$MODE]:${COLOR_RESET}" >&2
echo -e "${COLOR_GRAY}------------------------------------------------------------${COLOR_RESET}" >&2
echo "$REFINED"
echo -e "${COLOR_GRAY}------------------------------------------------------------${COLOR_RESET}\n" >&2
send_notify "✓ Done [$MODE]" "$REFINED"
