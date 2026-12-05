#!/usr/bin/env bash
# delegate — send a single-shot task to an OpenAI-compatible model endpoint.
# Providers live in models.conf (key|base_url|model_id|api_key_env), one line each.
# API keys come from env vars only — never from files.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF="${DELEGATE_CONF:-$DIR/models.conf}"
TIMEOUT="${DELEGATE_TIMEOUT:-300}"

usage() {
  cat <<'EOF'
delegate — send a single-shot task to an OpenAI-compatible model endpoint.

  run.sh <model-key> <task...>              single-shot: task in, text out
  run.sh <model-key> -i <img> <task...>     single-shot with an image (vision)
  echo "task" | run.sh <model-key>          single-shot, task from stdin
  run.sh agent <model-key> <task> [files]   agentic: model runs as a coding
                                            agent (aider) in the current dir,
                                            reading and editing files itself
  run.sh list                               configured model keys
  run.sh models <model-key>                 live model ids on that key's endpoint

Registry: models.conf next to this script — key|base_url|model_id|api_key_env.
base_url "agy" = run through the Antigravity CLI on the Google AI subscription (no key).
Adding a provider = adding one line there. Both modes use the same registry.
EOF
}

die() { printf 'delegate: %s\n' "$*" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || die "jq is required (brew install jq)"
command -v curl >/dev/null 2>&1 || die "curl is required"
[ -f "$CONF" ] || die "config not found: $CONF"

keys() { awk -F'|' '!/^[[:space:]]*(#|$)/ && NF>=4 { gsub(/[[:space:]]/,"",$1); printf "%s ", $1 }' "$CONF"; }

# lookup <key> — sets BASE_URL, MODEL, KEY_VAR, API_KEY
lookup() {
  local line
  line="$(awk -F'|' -v k="$1" '!/^[[:space:]]*(#|$)/ { s=$1; gsub(/[[:space:]]/,"",s); if (s==k) { print; exit } }' "$CONF")"
  [ -n "$line" ] || die "unknown model key '$1' — configured: $(keys)"
  IFS='|' read -r _ BASE_URL MODEL KEY_VAR <<<"$line"
  BASE_URL="$(printf '%s' "${BASE_URL:-}" | tr -d '[:space:]')"; BASE_URL="${BASE_URL%/}"
  MODEL="$(printf '%s' "${MODEL:-}" | tr -d '[:space:]')"
  KEY_VAR="$(printf '%s' "${KEY_VAR:-}" | tr -d '[:space:]')"
  { [ -n "$BASE_URL" ] && [ -n "$MODEL" ] && [ -n "$KEY_VAR" ]; } \
    || die "malformed line for '$1' in $CONF (need key|base_url|model_id|api_key_env)"
  API_KEY="${!KEY_VAR:-}"
}

require_key() { [ "$BASE_URL" = "agy" ] || [ -n "$API_KEY" ] || die "\$$KEY_VAR is not set — export it in ~/.zshenv (NOT ~/.zshrc; non-interactive shells don't read zshrc — see README.md)"; }

# ── agy backend ──────────────────────────────────────────────────────────────
# models.conf lines with base_url "agy" run through the Google Antigravity CLI,
# billed to the user's Google AI subscription instead of an API key.
# DELEGATE_AGY_FLAGS: extra agy flags (e.g. "--dangerously-skip-permissions").
agy_bin() { command -v agy >/dev/null 2>&1 || die "agy not installed — see https://antigravity.google/docs/cli"; }

agy_ask() { # $1 = task; optional $IMG. Runs in a throwaway sandboxed dir so it can't touch the repo.
  agy_bin
  local d prompt
  d="$(mktemp -d "${TMPDIR:-/tmp}/delegate-agy.XXXXXX")"
  prompt="$1"
  if [ -n "${IMG:-}" ]; then
    [ -f "$IMG" ] || die "image not found: $IMG"
    cp "$IMG" "$d/"
    prompt="Image attached at $d/$(basename "$IMG") — view it first.

$1"
  fi
  # --sandbox confines reads/writes to $d; auto-approve only applies inside it.
  (cd "$d" && agy --new-project --add-dir "$d" --model "$MODEL" \
      --sandbox --dangerously-skip-permissions --disable-slash-commands \
      --print-timeout "${TIMEOUT}s" ${DELEGATE_AGY_FLAGS:-} --print "$prompt") \
    || { rm -rf "$d"; die "agy run failed (model $MODEL)"; }
  rm -rf "$d"
}

chat() { # $1 = task text; optional $IMG = image path for vision input
  local payload resp mime b64f
  if [ -n "${IMG:-}" ]; then
    [ -f "$IMG" ] || die "image not found: $IMG"
    case "$IMG" in
      *.jpg|*.jpeg|*.JPG|*.JPEG) mime="image/jpeg";;
      *.webp) mime="image/webp";;
      *.gif)  mime="image/gif";;
      *)      mime="image/png";;
    esac
    # base64 goes through a temp file + jq --rawfile, and the payload through
    # curl's stdin — keeps multi-MB images clear of ARG_MAX limits.
    b64f="$(mktemp)"
    base64 < "$IMG" | tr -d '\n' > "$b64f"
    payload="$(jq -n --arg m "$MODEL" --arg t "$1" --arg mime "$mime" --rawfile img "$b64f" \
      '{model:$m, messages:[{role:"user", content:[
          {type:"text", text:$t},
          {type:"image_url", image_url:{url:("data:"+$mime+";base64,"+$img)}}]}]}')"
    rm -f "$b64f"
  else
    payload="$(jq -n --arg m "$MODEL" --arg t "$1" '{model:$m, messages:[{role:"user",content:$t}]}')"
  fi
  resp="$(printf '%s' "$payload" | curl -sS --max-time "$TIMEOUT" "$BASE_URL/chat/completions" \
      -H "Authorization: Bearer $API_KEY" \
      -H "Content-Type: application/json" \
      --data-binary @-)" || die "request to $BASE_URL failed"
  if printf '%s' "$resp" | jq -e '(.choices[0].message.content // null) != null' >/dev/null 2>&1; then
    if [ "${DELEGATE_KEEP_THINK:-}" = "1" ]; then
      printf '%s' "$resp" | jq -r '.choices[0].message.content'
    else
      # strip inlined reasoning (e.g. MiniMax M2.7) and leading/trailing whitespace
      printf '%s' "$resp" | jq -r '.choices[0].message.content
        | gsub("<think>.*?</think>\\s*"; ""; "m") | sub("^\\s+"; "") | sub("\\s+$"; "")'
    fi
  else
    die "API error: $(printf '%s' "$resp" | jq -r '
      if (.error|type)=="object" then (.error.message // (.error|tostring))
      elif .error != null then (.error|tostring)
      else tostring end' 2>/dev/null || printf '%s' "$resp")"
  fi
}

case "${1:-}" in
  ""|-h|--help)
    usage; exit 0;;
  list)
    awk -F'|' '!/^[[:space:]]*(#|$)/ && NF>=4 {
      gsub(/[[:space:]]/,"",$1); gsub(/[[:space:]]/,"",$3); gsub(/[[:space:]]/,"",$4);
      printf "%-10s %-42s ($%s)\n", $1, $3, $4 }' "$CONF";;
  agent)
    [ -n "${2:-}" ] && [ -n "${3:-}" ] || die "usage: run.sh agent <model-key> <task> [files...]"
    [ "$(pwd -P)" != "$(cd "$HOME" && pwd -P)" ] \
      || die "refusing to run an agent in your home directory — cd into the project first"
    lookup "$2"; require_key
    task="$3"; shift 3
    if [ "$BASE_URL" = "agy" ]; then
      agy_bin
      # Edits auto-accepted; shell commands follow agy's own allow-list
      # (~/.gemini/antigravity-cli/settings.json). Extra args: existing paths are
      # named in the prompt, anything else passes through to agy.
      agy_args=(); files=()
      for f in "$@"; do if [ -e "$f" ]; then files+=("$f"); else agy_args+=("$f"); fi; done
      [ ${#files[@]} -gt 0 ] && task="$task

Start with these files: ${files[*]}"
      exec agy --new-project --add-dir "$(pwd -P)" --model "$MODEL" \
        --mode "${DELEGATE_AGY_MODE:-accept-edits}" --disable-slash-commands \
        --print-timeout "${DELEGATE_AGY_TIMEOUT:-60m}" ${DELEGATE_AGY_FLAGS:-} \
        ${agy_args[@]+"${agy_args[@]}"} --print "$task"
    fi
    # Override hook: point DELEGATE_AGENT_CMD at any script/binary; it receives
    # the task + file args, with OPENAI_API_BASE/OPENAI_API_KEY/DELEGATE_MODEL set.
    if [ -n "${DELEGATE_AGENT_CMD:-}" ]; then
      OPENAI_API_BASE="$BASE_URL" OPENAI_API_KEY="$API_KEY" DELEGATE_MODEL="$MODEL" \
        exec "$DELEGATE_AGENT_CMD" "$task" "$@"
    fi
    # Backend: DELEGATE_AGENT=pi|opencode|aider. Default: first installed of
    # pi (minimal, token-efficient agent) → opencode (batteries included) →
    # aider (single-pass edits, fallback). pi/opencode are real agent loops:
    # they explore the repo, edit files, and run commands themselves.
    backend="${DELEGATE_AGENT:-}"
    if [ -z "$backend" ]; then
      if command -v pi >/dev/null 2>&1; then backend=pi
      elif command -v opencode >/dev/null 2>&1; then backend=opencode
      else backend=aider; fi
    fi
    case "$backend" in
      pi)
        command -v pi >/dev/null 2>&1 \
          || die "pi not installed — run: curl -fsSL https://pi.dev/install.sh | sh"
        # Isolated per-run config dir: provider generated from models.conf,
        # key stays in env via $VAR reference. Repo CLAUDE.md/AGENTS.md and
        # .agents/skills are still discovered from the working directory.
        pi_dir="$(mktemp -d "${TMPDIR:-/tmp}/delegate-pi.XXXXXX")"
        # DELEGATE_PI_COMPAT: optional JSON of pi compat flags for quirky gateways,
        # e.g. '{"requiresToolResultName":true}' for endpoints with strict/nonstandard
        # tool-result validation (dahl). See pi docs/models.md "OpenAI Compatibility".
        pi_compat="${DELEGATE_PI_COMPAT:-null}"
        jq -n --arg base "$BASE_URL" --arg model "$MODEL" --arg keyvar "$KEY_VAR" \
           --argjson compat "$pi_compat" \
          '{providers:{delegate:({baseUrl:$base, api:"openai-completions",
             apiKey:("$"+$keyvar), models:[{id:$model}]}
             + (if $compat == null then {} else {compat:$compat} end))}}' \
          > "$pi_dir/models.json" || die "DELEGATE_PI_COMPAT is not valid JSON"
        pi_args=()
        for f in "$@"; do
          if [ -e "$f" ]; then pi_args+=("@$f"); else pi_args+=("$f"); fi
        done
        PI_CODING_AGENT_DIR="$pi_dir" PI_OFFLINE=1 \
          exec pi -p --no-session --provider delegate --model "$MODEL" \
            ${pi_args[@]+"${pi_args[@]}"} "$task";;
      opencode)
        command -v opencode >/dev/null 2>&1 \
          || die "opencode not installed — run: curl -fsSL https://opencode.ai/install | bash"
        # Provider config generated inline from models.conf — key stays in env via {env:VAR}.
        oc_cfg="$(jq -n --arg base "$BASE_URL" --arg model "$MODEL" --arg keyvar "$KEY_VAR" \
          '{provider:{delegate:{npm:"@ai-sdk/openai-compatible",name:"delegate",
             options:{baseURL:$base,apiKey:("{env:"+$keyvar+"}")},
             models:{($model):{name:$model}}}}}')"
        oc_perm="${DELEGATE_OC_PERMISSION:-}"
        [ -n "$oc_perm" ] || oc_perm='{"edit":"allow","bash":"allow"}'
        oc_args=()
        for f in "$@"; do
          if [ -e "$f" ]; then oc_args+=(--file "$f"); else oc_args+=("$f"); fi
        done
        OPENCODE_CONFIG_CONTENT="$oc_cfg" OPENCODE_PERMISSION="$oc_perm" \
        OPENCODE_DISABLE_AUTOUPDATE=1 \
          exec opencode run --model "delegate/$MODEL" --auto \
            ${oc_args[@]+"${oc_args[@]}"} "$task";;
      aider)
        command -v aider >/dev/null 2>&1 \
          || die "aider not installed (or not on this shell's PATH — add ~/.local/bin to PATH in ~/.zshenv). Install: curl https://aider.chat/install.sh | sh"
        # PYTHONUNBUFFERED so progress streams live even when output is piped/backgrounded;
        # DELEGATE_AGENT_TIMEOUT (seconds) caps each API call on flaky endpoints if set.
        OPENAI_API_BASE="$BASE_URL" OPENAI_API_KEY="$API_KEY" PYTHONUNBUFFERED=1 \
          exec aider --model "openai/$MODEL" --weak-model "openai/$MODEL" \
            --message "$task" --yes-always --no-auto-commits --no-pretty \
            --edit-format "${DELEGATE_EDIT_FORMAT:-diff}" \
            ${DELEGATE_AGENT_TIMEOUT:+--timeout "$DELEGATE_AGENT_TIMEOUT"} \
            --no-check-update --no-show-model-warnings "$@";;
      *)
        die "unknown DELEGATE_AGENT '$backend' (use pi, opencode, or aider)";;
    esac;;
  models)
    [ -n "${2:-}" ] || die "usage: run.sh models <model-key>"
    lookup "$2"
    if [ "$BASE_URL" = "agy" ]; then agy_bin; exec agy models; fi
    args=(-sS --max-time 60 "$BASE_URL/models")
    [ -n "$API_KEY" ] && args+=(-H "Authorization: Bearer $API_KEY")
    resp="$(curl "${args[@]}")" || die "request to $BASE_URL failed"
    printf '%s\n' "$resp" | jq -r '.data[].id' 2>/dev/null || printf '%s\n' "$resp";;
  *)
    key="$1"; shift
    IMG=""
    if [ "${1:-}" = "-i" ]; then
      IMG="${2:-}"; [ -n "$IMG" ] || die "usage: run.sh <model-key> -i <image> <task...>"
      shift 2
    fi
    lookup "$key"; require_key
    case "$MODEL" in CHANGEME*) die "placeholder model id for '$key' — run 'run.sh models $key' and edit $CONF";; esac
    if [ $# -gt 0 ]; then task="$*"; else task="$(cat)"; fi
    [[ "$task" =~ [^[:space:]] ]] || die "empty task"
    if [ "$BASE_URL" = "agy" ]; then agy_ask "$task"; else chat "$task"; fi;;
esac
