#!/usr/bin/env bash
set -Eeuo pipefail
set +x

MIN_LITELLM_VERSION="1.107.0"
DEFAULT_API_BASE="https://integrate.api.nvidia.com/v1"
DEFAULT_HAIKU="nvidia/nemotron-3.5-super-vl-120b-a12b"
DEFAULT_SONNET="nvidia/nemotron-3.5-super-vl-120b-a12b"
DEFAULT_OPUS="nvidia/nemotron-3.5-super-vl-120b-a12b"
DEFAULT_FABLE="nvidia/nemotron-3.5-super-vl-120b-a12b"
DEFAULT_CLASSIFIER="nvidia/nemotron-3.5-super-vl-120b-a12b"
HOST="127.0.0.1"
PORT="4000"

say(){ printf "\n[+] %s\n" "$*"; }
ok(){ printf "[OK] %s\n" "$*"; }
die(){ printf "\n[ERROR] %s\n" "$*" >&2; exit 1; }
valid_model_id(){ [[ "$1" =~ ^[A-Za-z0-9._:/-]+$ ]]; }

[[ "$(uname -s)" == "Darwin" ]] || die "macOS installer only. On Windows run: powershell -ExecutionPolicy Bypass -File .\\install.ps1"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ -f "$ROOT/bin/claude-nvidia" ]] || die "Repository files are incomplete."
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
command -v python3 >/dev/null 2>&1 || die "Python 3 is required. Install it with: brew install python"
git --version >/dev/null 2>&1 || die "Git not found. Install it with: xcode-select --install"
command -v claude >/dev/null 2>&1 || die "Claude Code CLI not found. Install it first: https://code.claude.com/docs/en/overview"
CLAUDE_VERSION_OUT="$(claude --version 2>&1 || true)"
CLAUDE_VERSION="$(python3 -c 'import re,sys; m=re.search(r"(\d+\.\d+\.\d+)",sys.argv[1]); print(m.group(1) if m else "")' "$CLAUDE_VERSION_OUT")"
[[ -n "$CLAUDE_VERSION" ]] || die "Could not determine Claude Code version: $CLAUDE_VERSION_OUT"
python3 - "$CLAUDE_VERSION" <<'PYVER'
import sys
def v(s): return tuple(map(int,s.split(".")))
if v(sys.argv[1]) < (2,1,321):
    raise SystemExit("Claude Code 2.1.321 or newer is required for the Fable role. Run: claude update")
PYVER

CONFIG_DIR="$HOME/.config/claude-nvidia"
STATE_DIR="$HOME/.local/state/claude-nvidia"
BIN_DIR="$HOME/.local/bin"
SECRET_FILE="$CONFIG_DIR/secrets.json"
LITELLM_CONFIG="$CONFIG_DIR/litellm.yaml"
AGENT_SETTINGS="$CONFIG_DIR/agent-settings.json"
LOG_FILE="$STATE_DIR/litellm.log"
PID_FILE="$STATE_DIR/litellm.pid"
mkdir -p "$CONFIG_DIR" "$STATE_DIR" "$BIN_DIR"
chmod 700 "$CONFIG_DIR" "$STATE_DIR"

say "Checking uv..."
if ! command -v uv >/dev/null 2>&1; then
  if command -v brew >/dev/null 2>&1; then brew install uv
  else curl -LsSf https://astral.sh/uv/install.sh | sh
  fi
fi
export PATH="$(uv tool dir --bin):$HOME/.local/bin:$PATH"
command -v uv >/dev/null 2>&1 || die "uv installation failed."

say "Installing/updating LiteLLM Proxy..."
uv tool install --upgrade 'litellm[proxy]'
export PATH="$(uv tool dir --bin):$HOME/.local/bin:$PATH"
hash -r
LITELLM_BIN="$(command -v litellm || true)"
[[ -n "$LITELLM_BIN" && -x "$LITELLM_BIN" ]] || die "LiteLLM executable not found."
VERSION_OUT="$("$LITELLM_BIN" --version 2>&1 || true)"
VERSION="$(python3 -c 'import re,sys; m=re.search(r"(\d+\.\d+\.\d+)",sys.argv[1]); print(m.group(1) if m else "")' "$VERSION_OUT")"
[[ -n "$VERSION" ]] || die "Could not detect LiteLLM version."
python3 - "$VERSION" "$MIN_LITELLM_VERSION" <<'PY'
import sys
def v(s): return tuple(map(int,s.split(".")))
if v(sys.argv[1]) < v(sys.argv[2]):
    raise SystemExit(f"LiteLLM {sys.argv[1]} is too old; need {sys.argv[2]} or newer.")
PY
ok "LiteLLM $VERSION"

OLD_GATEWAY=""; OLD_NVIDIA=""
if [[ -f "$SECRET_FILE" ]]; then
  OLD_GATEWAY="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("LITELLM_MASTER_KEY",""))' "$SECRET_FILE" 2>/dev/null || true)"
  OLD_NVIDIA="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("NVIDIA_API_KEY",""))' "$SECRET_FILE" 2>/dev/null || true)"
fi
GATEWAY_KEY="$OLD_GATEWAY"
[[ ${#GATEWAY_KEY} -ge 32 ]] || GATEWAY_KEY="$(python3 -c 'import secrets; print(secrets.token_urlsafe(32))')"

if [[ -n "$OLD_NVIDIA" ]]; then
  read -r -s -p "Paste your NVIDIA API key (Enter keeps the saved one): " NVIDIA_KEY; printf "\n"
  NVIDIA_KEY="${NVIDIA_KEY:-$OLD_NVIDIA}"
else
  read -r -s -p "Paste your NVIDIA API key (nothing will show), then press Enter: " NVIDIA_KEY; printf "\n"
fi
[[ -n "$NVIDIA_KEY" ]] || die "NVIDIA API key cannot be empty."

say "Testing your key with Nemotron..."
STATUS="$(printf 'Authorization: Bearer %s' "$NVIDIA_KEY" | curl -sS -o /dev/null -w '%{http_code}' --max-time 90 -H @- -H 'Content-Type: application/json' \
  -d "{\"model\":\"$DEFAULT_SONNET\",\"messages\":[{\"role\":\"user\",\"content\":\"Reply OK\"}],\"max_tokens\":10}" \
  "$DEFAULT_API_BASE/chat/completions" || true)"
[[ "$STATUS" == "200" ]] || die "NVIDIA test failed (HTTP $STATUS). 401: check your key. 400 or 429: try again later."
ok "Key and model work."

HAIKU_MODEL="$DEFAULT_HAIKU"; SONNET_MODEL="$DEFAULT_SONNET"; OPUS_MODEL="$DEFAULT_OPUS"
FABLE_MODEL="$DEFAULT_FABLE"; CLASSIFIER_MODEL="$DEFAULT_CLASSIFIER"; API_BASE="$DEFAULT_API_BASE"

export INSTALL_GATEWAY_KEY="$GATEWAY_KEY" INSTALL_NVIDIA_KEY="$NVIDIA_KEY"
python3 - "$SECRET_FILE" <<'PY'
import json,os,sys,tempfile
p=sys.argv[1]; fd,tmp=tempfile.mkstemp(prefix=".secrets.",dir=os.path.dirname(p))
try:
    os.fchmod(fd,0o600)
    with os.fdopen(fd,"w") as f: json.dump({"LITELLM_MASTER_KEY":os.environ["INSTALL_GATEWAY_KEY"],"NVIDIA_API_KEY":os.environ["INSTALL_NVIDIA_KEY"]},f); f.write("\n")
    os.replace(tmp,p); os.chmod(p,0o600)
finally:
    if os.path.exists(tmp): os.unlink(tmp)
PY
unset INSTALL_GATEWAY_KEY INSTALL_NVIDIA_KEY GATEWAY_KEY NVIDIA_KEY OLD_GATEWAY OLD_NVIDIA
chmod 600 "$SECRET_FILE"

for f in "$LITELLM_CONFIG" "$AGENT_SETTINGS"; do
  [[ ! -f "$f" ]] || cp -p "$f" "$f.backup.$(date +%Y%m%d-%H%M%S)"
done

cat > "$LITELLM_CONFIG" <<YAML
litellm_settings:
  use_chat_completions_url_for_anthropic_messages: true

model_list:
  - model_name: "nvidia-haiku"
    litellm_params:
      model: "openai/$HAIKU_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "nvidia-sonnet"
    litellm_params:
      model: "openai/$SONNET_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "nvidia-opus"
    litellm_params:
      model: "openai/$OPUS_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "nvidia-fable"
    litellm_params:
      model: "openai/$FABLE_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "nvidia-classifier"
    litellm_params:
      model: "openai/$CLASSIFIER_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY

  # Claude Code may send its canonical model IDs to a custom ANTHROPIC_BASE_URL.
  # Keep these IDs mapped as well as our stable nvidia-* aliases.
  - model_name: "claude-fable-5-2"
    litellm_params:
      model: "openai/$FABLE_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "claude-fable-5-1"
    litellm_params:
      model: "openai/$FABLE_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "claude-fable-5"
    litellm_params:
      model: "openai/$FABLE_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "claude-opus-5-5"
    litellm_params:
      model: "openai/$OPUS_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "claude-opus-5"
    litellm_params:
      model: "openai/$OPUS_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "claude-opus-4-7"
    litellm_params:
      model: "openai/$OPUS_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "claude-opus-4-6"
    litellm_params:
      model: "openai/$OPUS_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "claude-sonnet-5-5"
    litellm_params:
      model: "openai/$SONNET_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "claude-sonnet-5"
    litellm_params:
      model: "openai/$SONNET_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "claude-sonnet-4-6"
    litellm_params:
      model: "openai/$SONNET_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "claude-haiku-5-5"
    litellm_params:
      model: "openai/$HAIKU_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "claude-haiku-4-5"
    litellm_params:
      model: "openai/$HAIKU_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY
  - model_name: "claude-haiku-4-5-20251001"
    litellm_params:
      model: "openai/$HAIKU_MODEL"
      api_base: "$API_BASE"
      api_key: os.environ/NVIDIA_API_KEY

general_settings:
  master_key: os.environ/LITELLM_MASTER_KEY
  safeguards_classifier_model: "nvidia-classifier"
YAML
chmod 600 "$LITELLM_CONFIG"

python3 - "$AGENT_SETTINGS" "$HOST" "$PORT" <<'PY'
import json,os,sys,tempfile
p,host,port=sys.argv[1:]
data={"env":{
 "ANTHROPIC_BASE_URL":f"http://{host}:{port}",
 "ANTHROPIC_DEFAULT_HAIKU_MODEL":"claude-haiku-4-5",
 "ANTHROPIC_DEFAULT_SONNET_MODEL":"claude-sonnet-5",
 "ANTHROPIC_DEFAULT_OPUS_MODEL":"claude-opus-5",
 "ANTHROPIC_DEFAULT_FABLE_MODEL":"claude-fable-5",
 "ANTHROPIC_DEFAULT_HAIKU_MODEL_NAME":"Nemotron 3.5 Super VL (NVIDIA)",
 "ANTHROPIC_DEFAULT_HAIKU_MODEL_DESCRIPTION":"NVIDIA-hosted Nemotron",
 "ANTHROPIC_DEFAULT_SONNET_MODEL_NAME":"Nemotron 3.5 Super VL (NVIDIA)",
 "ANTHROPIC_DEFAULT_SONNET_MODEL_DESCRIPTION":"NVIDIA-hosted Nemotron",
 "ANTHROPIC_DEFAULT_OPUS_MODEL_NAME":"Nemotron 3.5 Super VL (NVIDIA)",
 "ANTHROPIC_DEFAULT_OPUS_MODEL_DESCRIPTION":"NVIDIA-hosted Nemotron",
 "ANTHROPIC_DEFAULT_FABLE_MODEL_NAME":"Nemotron 3.5 Super VL (NVIDIA)",
 "ANTHROPIC_DEFAULT_FABLE_MODEL_DESCRIPTION":"NVIDIA-hosted Nemotron"
}}
fd,tmp=tempfile.mkstemp(prefix=".agent-settings.",dir=os.path.dirname(p))
try:
 os.fchmod(fd,0o600)
 with os.fdopen(fd,"w") as f: json.dump(data,f,indent=2); f.write("\n")
 os.replace(tmp,p); os.chmod(p,0o600)
finally:
 if os.path.exists(tmp): os.unlink(tmp)
PY

install -m 700 "$ROOT/bin/claude-nvidia" "$BIN_DIR/claude-nvidia"
chmod 700 "$BIN_DIR/claude-nvidia"
ZSHRC="$HOME/.zshrc"; touch "$ZSHRC"
grep -Fq 'export PATH="$HOME/.local/bin:$PATH"' "$ZSHRC" || printf '\n# Claude Code NVIDIA launcher\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$ZSHRC"

if [[ -f "$PID_FILE" ]]; then
  OLD_PID="$(cat "$PID_FILE" 2>/dev/null || true)"
  if [[ "$OLD_PID" =~ ^[0-9]+$ ]] && kill -0 "$OLD_PID" 2>/dev/null; then
    OLD_CMD="$(ps -p "$OLD_PID" -o command= 2>/dev/null || true)"
    if [[ "$OLD_CMD" == *litellm* && "$OLD_CMD" == *"$LITELLM_CONFIG"* ]]; then kill "$OLD_PID" 2>/dev/null || true; sleep 2; fi
  fi
  rm -f "$PID_FILE"
fi
"$BIN_DIR/claude-nvidia" restart

ok "Installation complete."
printf "\nModel routing:\n  Haiku  -> %s\n  Sonnet -> %s\n  Opus   -> %s\n  Fable  -> %s\n  Classifier -> %s\n" "$HAIKU_MODEL" "$SONNET_MODEL" "$OPUS_MODEL" "$FABLE_MODEL" "$CLASSIFIER_MODEL"
printf "\nCommands:\n  claude-nvidia [Claude args...]\n  claude-nvidia --model opus\n  claude-nvidia --model haiku\n  claude-nvidia --model fable\n  claude-nvidia doctor\n  claude-nvidia models\n  claude-nvidia doctor --api-test\n  claude-nvidia logs\n  claude-nvidia stop\n"
printf "\nSettings: %s\nLiteLLM YAML: %s\nSecrets: %s\n" "$AGENT_SETTINGS" "$LITELLM_CONFIG" "$SECRET_FILE"
printf "Open a new terminal or run: source ~/.zshrc\n"
