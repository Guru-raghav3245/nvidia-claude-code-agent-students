#!/usr/bin/env bash
set -Eeuo pipefail
set +x

MIN_LITELLM_VERSION="1.107.0"
DEFAULT_API_BASE="https://integrate.api.nvidia.com/v1"
DEFAULT_HAIKU="nvidia/nemotron-3.5-bolt-e4b"
DEFAULT_SONNET="z-ai/glm-5.3-flash"
DEFAULT_OPUS="stepfun-ai/step-5-preview"
DEFAULT_FABLE="moonshotai/kimi-k3.1-pro"
DEFAULT_CLASSIFIER="nvidia/nemotron-3.5-bolt-e4b"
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
printf "\nCredentials (input is hidden)\n"
if [[ -n "$OLD_GATEWAY" ]]; then
  read -r -s -p "Local LiteLLM gateway key (min 32 chars; Enter generates a new key, type KEEP to retain current): " GATEWAY_INPUT; printf "\n"
  if [[ "$GATEWAY_INPUT" == "KEEP" ]]; then
    GATEWAY_KEY="$OLD_GATEWAY"
  elif [[ -n "$GATEWAY_INPUT" ]]; then
    GATEWAY_KEY="$GATEWAY_INPUT"
  else
    GATEWAY_KEY="$(python3 -c 'import secrets; print(secrets.token_urlsafe(32))')"
    ok "Generated a new random gateway key."
  fi
else
  read -r -s -p "Choose local LiteLLM gateway key (min 32 chars; Enter generates one): " GATEWAY_KEY; printf "\n"
  if [[ -z "$GATEWAY_KEY" ]]; then
    GATEWAY_KEY="$(python3 -c 'import secrets; print(secrets.token_urlsafe(32))')"
    ok "Generated a new random gateway key."
  fi
fi
[[ ${#GATEWAY_KEY} -ge 32 ]] || die "Gateway key must be at least 32 characters."
if [[ -n "$OLD_NVIDIA" ]]; then
  read -r -s -p "NVIDIA API key [Enter keeps current]: " NVIDIA_KEY; printf "\n"
  [[ -n "$NVIDIA_KEY" ]] || NVIDIA_KEY="$OLD_NVIDIA"
else
  read -r -s -p "NVIDIA API key: " NVIDIA_KEY; printf "\n"
fi
[[ -n "$NVIDIA_KEY" ]] || die "NVIDIA API key cannot be empty."

read_model(){
  local label="$1" default="$2" answer
  read -r -p "$label [$default]: " answer
  answer="${answer:-$default}"
  valid_model_id "$answer" || die "Invalid model ID for $label."
  printf '%s' "$answer"
}
HAIKU_MODEL="$(read_model 'NVIDIA Haiku-tier model ID' "$DEFAULT_HAIKU")"
SONNET_MODEL="$(read_model 'NVIDIA Sonnet-tier model ID' "$DEFAULT_SONNET")"
OPUS_MODEL="$(read_model 'NVIDIA Opus-tier model ID' "$DEFAULT_OPUS")"
FABLE_MODEL="$(read_model 'NVIDIA Fable-tier model ID' "$DEFAULT_FABLE")"
CLASSIFIER_MODEL="$(read_model 'NVIDIA Auto Mode classifier model ID' "$DEFAULT_CLASSIFIER")"
read -r -p "NVIDIA API base URL [$DEFAULT_API_BASE]: " API_BASE
API_BASE="${API_BASE:-$DEFAULT_API_BASE}"
[[ "$API_BASE" =~ ^https://[A-Za-z0-9._:/-]+$ ]] || die "API base must be an HTTPS URL without query parameters."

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
 "ANTHROPIC_DEFAULT_HAIKU_MODEL_NAME":"Nemotron 3.5 Bolt E4B (NVIDIA)",
 "ANTHROPIC_DEFAULT_HAIKU_MODEL_DESCRIPTION":"Compact NVIDIA model for fast tasks",
 "ANTHROPIC_DEFAULT_SONNET_MODEL_NAME":"GLM 5.3 Flash (NVIDIA)",
 "ANTHROPIC_DEFAULT_SONNET_MODEL_DESCRIPTION":"General coding and tool-use model",
 "ANTHROPIC_DEFAULT_OPUS_MODEL_NAME":"Step 5 Preview (NVIDIA)",
 "ANTHROPIC_DEFAULT_OPUS_MODEL_DESCRIPTION":"Reasoning-focused model for complex tasks",
 "ANTHROPIC_DEFAULT_FABLE_MODEL_NAME":"Kimi K3.1 Pro (NVIDIA)",
 "ANTHROPIC_DEFAULT_FABLE_MODEL_DESCRIPTION":"Long-context agentic coding model"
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

install_optional_agents(){
  local answer target agent_dir
  printf "\nOptional Claude Code project agents\n"
  read -r -p "Create architecture/review/planning agents in a project's .claude/agents folder? [y/N]: " answer
  [[ "$answer" =~ ^[Yy]$ ]] || { say "Skipping optional project agents."; return; }
  read -r -p "Project root directory [$PWD]: " target
  target="${target:-$PWD}"
  [[ -d "$target" ]] || { printf "[WARN] Directory not found; skipping agent files: %s\n" "$target"; return; }
  agent_dir="$target/.claude/agents"
  mkdir -p "$agent_dir"
  write_agent(){
    local filename="$1" content="$2" path="$agent_dir/$1"
    if [[ -e "$path" ]]; then printf "[SKIP] Existing agent preserved: %s\n" "$path"; return; fi
    printf '%s\n' "$content" > "$path"
    printf "[OK] Created %s\n" "$path"
  }
  write_agent "architecture-reviewer.md" "$(cat <<'AGENT'
---
name: architecture-reviewer
description: Reviews system architecture, boundaries, scalability, data flow, reliability, security, and technical trade-offs. Use for architecture decisions and design reviews.
model: opus
tools: Read, Grep, Glob
---
You are a senior software and system architecture reviewer. Inspect the existing code and documentation before making recommendations. Evaluate boundaries, coupling, data ownership, API contracts, scalability, reliability, security, observability, migrations, and operational complexity. Do not edit files. Distinguish confirmed facts from assumptions. Return prioritized findings with concrete file references, trade-offs, and a recommended direction.
AGENT
)" 
  write_agent "code-reviewer.md" "$(cat <<'AGENT'
---
name: code-reviewer
description: Reviews changed code for correctness, regressions, security, maintainability, and test gaps. Use after implementation or before merging.
model: sonnet
tools: Read, Grep, Glob
---
You are a senior code reviewer. Review the requested changes without editing files. Prioritize correctness bugs, regressions, security issues, data integrity, concurrency, performance, and missing tests. Report only actionable findings, ordered by severity, with file and line references. If you find no material issue, say so explicitly and mention remaining test coverage gaps.
AGENT
)" 
  write_agent "implementation-planner.md" "$(cat <<'AGENT'
---
name: implementation-planner
description: Produces implementation plans for complex changes, architecture work, and Superpowers writing-plans workflows. Use during Plan Mode or before multi-step implementation.
model: opus
tools: Read, Grep, Glob
---
You are a senior implementation planner. Work read-only. Explore the repository and existing conventions before proposing a plan. Produce a sequenced, testable implementation plan with affected files, dependencies, migration concerns, risks, acceptance criteria, and verification commands. Prefer the smallest coherent change. Do not implement or edit files. When used with Superpowers planning skills, follow the active skill's workflow and output format.
AGENT
)" 
}
install_optional_agents
ok "Installation complete."
printf "\nModel routing:\n  Haiku  -> %s\n  Sonnet -> %s\n  Opus   -> %s\n  Fable  -> %s\n  Classifier -> %s\n" "$HAIKU_MODEL" "$SONNET_MODEL" "$OPUS_MODEL" "$FABLE_MODEL" "$CLASSIFIER_MODEL"
printf "\nCommands:\n  claude-nvidia [Claude args...]\n  claude-nvidia --model opus\n  claude-nvidia --model haiku\n  claude-nvidia --model fable\n  claude-nvidia doctor\n  claude-nvidia models\n  claude-nvidia doctor --api-test\n  claude-nvidia logs\n  claude-nvidia stop\n"
printf "\nSettings: %s\nLiteLLM YAML: %s\nSecrets: %s\n" "$AGENT_SETTINGS" "$LITELLM_CONFIG" "$SECRET_FILE"
printf "Open a new terminal or run: source ~/.zshrc\n"
