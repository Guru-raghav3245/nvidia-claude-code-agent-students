# Claude Code NVIDIA Gateway

Run Claude Code CLI through NVIDIA API Catalog models using a local LiteLLM gateway on macOS and Windows. The installer maps Claude Code's Haiku, Sonnet, Opus, and Fable roles to four separate NVIDIA model aliases.

> Community project; not an official Anthropic or NVIDIA integration. NVIDIA Free Endpoint availability, quotas, and model availability can change.

> The four default model endpoints were checked in NVIDIA's official catalog on December 15, 2026. Free-endpoint status and limits may change.


## Default model routing

| Claude Code role | LiteLLM alias | NVIDIA model ID | Intended profile |
|---|---|---|---|
| Haiku | `nvidia-haiku` | `nvidia/nemotron-3.5-bolt-e4b` | Fast/light tasks |
| Sonnet | `nvidia-sonnet` | `z-ai/glm-5.3-flash` | Everyday coding and tool use |
| Opus | `nvidia-opus` | `stepfun-ai/step-5-preview` | Heavier reasoning and complex tasks |
| Fable | `nvidia-fable` | `moonshotai/kimi-k3.1-pro` | Long-running agentic coding |
| Classifier | `nvidia-classifier` | `nvidia/nemotron-3.5-bolt-e4b` | LiteLLM Auto Mode classifier |

These are practical workload mappings, not claims of quality equivalence to Claude Haiku/Sonnet/Opus/Fable. Step 5 is a preview model. Model IDs can be changed during installation.

## Features

- Installs/updates `uv` and `litellm[proxy]`.
- Secure prompts for NVIDIA API key and local gateway key.
- Separate configurable NVIDIA model IDs for all four roles, plus classifier/fallback.
- Generates LiteLLM YAML and Claude Code agent settings.
- Configures LiteLLM to route Anthropic Messages requests through NVIDIA Chat Completions.
- macOS and Windows launchers.
- Gateway health check and optional live API test.
- Does not rewrite the normal `claude` command, `~/.claude/settings.json`, project `.claude` files, MCP servers, skills, or subagent configuration.

## Requirements

- macOS or Windows 10/11 (PowerShell 5.1+).
- Claude Code CLI 2.1.321 or later available as `claude` (required for the Fable role).
- NVIDIA API key from NVIDIA API Catalog.
- Internet access.

## Install

### macOS

```bash
git clone https://gitlab.com/ertiz/nvdia-claude-code-agent.git
cd nvdia-claude-code-agent
chmod +x install.sh
./install.sh
```

### Windows PowerShell

```powershell
git clone https://gitlab.com/ertiz/nvdia-claude-code-agent.git
cd nvdia-claude-code-agent
Set-ExecutionPolicy -Scope Process Bypass
.\install.ps1
```

The installer prompts for:

1. Local LiteLLM gateway key: enter your own value, or press Enter to generate a cryptographically secure random 32-byte key. On an existing install, Enter rotates the key; type `KEEP` to retain the current one.
2. NVIDIA API key (must be a real, valid NVIDIA key).
3. NVIDIA model IDs for Haiku, Sonnet, Opus, and Fable (press Enter to accept defaults).
4. Classifier/fallback model ID.
5. NVIDIA API base URL (default `https://integrate.api.nvidia.com/v1`).

Key input is hidden. On reinstall, pressing Enter at the key prompts retains existing keys. Model IDs default to the values above and can be overridden.

## Usage

The default launch uses the Sonnet role:

```bash
claude-nvidia
claude-nvidia --continue
claude-nvidia --resume
```

Choose a role:

```bash
claude-nvidia --model haiku
claude-nvidia --model sonnet
claude-nvidia --model opus
claude-nvidia --model fable
```

### Subagent model selection and inheritance

Each role is mapped independently. The main session model does not lock subagents to that model:

- Start the main session with `claude-nvidia --model fable`; the main agent uses `nvidia-fable`.
- If the main agent invokes a subagent with `model: opus`, that subagent uses `nvidia-opus`.
- `model: sonnet` and `model: haiku` route to `nvidia-sonnet` and `nvidia-haiku`.
- `model: inherit`, or an omitted model field, inherits the parent agent's model. This also applies to nested subagents.

Example custom agent (`.claude/agents/architecture-reviewer.md`):

```yaml
---
name: architecture-reviewer
description: Reviews complex architecture decisions and design risks.
model: opus
---
Inspect the codebase and report architectural risks and actionable recommendations.
```

The `model` parameter on an Agent invocation takes precedence over the agent file's `model` field. Claude Code then checks the agent definition, `CLAUDE_CODE_SUBAGENT_MODEL`, and finally the parent model. The installer deliberately does **not** set `CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1`, because that would prevent per-agent model selection.

The built-in Explore agent has a special gateway behavior: when the parent session uses Fable, Explore can resolve to the `opus` alias through `ANTHROPIC_BASE_URL`. With this gateway, that alias maps to `nvidia-opus`. Verify active subagent models in `/tasks`.

Official behavior: [Claude Code subagents](https://code.claude.com/docs/en/sub-agents) and [model configuration](https://code.claude.com/docs/en/model-config).

The regular `claude` command is unchanged; use the NVIDIA gateway only through `claude-nvidia`.

## Management

```bash
claude-nvidia start
claude-nvidia doctor
claude-nvidia doctor --api-test
claude-nvidia logs
claude-nvidia stop
```

`doctor --api-test` sends a real inference request to the Sonnet route and consumes NVIDIA API quota.

## Generated files

`~/.config/claude-nvidia/`

- `secrets.json`: NVIDIA API key and local LiteLLM key.
- `litellm.yaml`: five LiteLLM model aliases and gateway settings. Its `use_chat_completions_url_for_anthropic_messages: true` setting routes Claude Code `/v1/messages` requests to NVIDIA's supported `/v1/chat/completions` endpoint.
- `agent-settings.json`: local gateway URL and Claude Code's four role mappings.

The launcher passes the dedicated settings file using `claude --settings` for that session only. It does not write to user or project settings. Existing MCP configuration is not deleted or regenerated by this project.

## Auto Mode caveat

The LiteLLM config sets `safeguards_classifier_model: nvidia-classifier`. This alone does not prove Auto Mode works. Verify that the chosen classifier returns the format LiteLLM expects and that Claude Code `/status` reports the Auto Mode server as enabled. Classifier calls may consume additional NVIDIA quota. If it has not been validated, use Manual permission mode.

## Security

- Secrets are stored outside the repository.
- On macOS, config/state directories use `700`; secret/config files use `600`.
- On Windows, the current user ACL is applied to config/state directories and the secret file.
- Gateway binds only to `127.0.0.1:4000`.
- An unknown process on port 4000 is never killed automatically.
- Do not commit or share `secrets.json`.
- Review logs for sensitive data before sharing them.

## Uninstall

First:

```bash
claude-nvidia stop
```

macOS:

```bash
rm -f ~/.local/bin/claude-nvidia
rm -rf ~/.config/claude-nvidia ~/.local/state/claude-nvidia
```

Windows PowerShell:

```powershell
Remove-Item "$HOME\.local\bin\claude-nvidia.ps1","$HOME\.local\bin\claude-nvidia.cmd" -ErrorAction SilentlyContinue
Remove-Item "$HOME\.config\claude-nvidia","$HOME\.local\state\claude-nvidia" -Recurse -Force
```

`uv` and LiteLLM are not automatically removed because other projects may use them.

## References

- [NVIDIA API Catalog](https://build.nvidia.com/models)
- [Nemotron 3.5 Bolt E4B](https://build.nvidia.com/nvidia/nemotron-3.5-bolt-e4b)
- [GLM 5.3 Flash](https://build.nvidia.com/z-ai/glm-5-3-flash/build)
- [Step 5 Preview](https://build.nvidia.com/stepfun-ai/step-5-preview)
- [Kimi K3.1 Pro](https://build.nvidia.com/moonshotai/kimi-k3_1-pro/build)
- [Claude Code model configuration](https://support.claude.com/en/articles/11940350-claude-code-model-configuration)
- [LiteLLM Claude Code Auto Mode](https://docs.litellm.ai/docs/claude_code_auto_mode)
- [LiteLLM Claude Code integration](https://docs.litellm.ai/docs/integrations/coding_tools/claude_code)