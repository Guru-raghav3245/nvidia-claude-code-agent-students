#requires -Version 5.1
$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$MinLiteLLM = [version]"1.107.0"
$DefaultApiBase = "https://integrate.api.nvidia.com/v1"
$Defaults = [ordered]@{
    Haiku = "nvidia/nemotron-3.5-bolt-e4b"
    Sonnet = "z-ai/glm-5.3-flash"
    Opus = "stepfun-ai/step-5-preview"
    Fable = "moonshotai/kimi-k3.1-pro"
    Classifier = "nvidia/nemotron-3.5-bolt-e4b"
}
$HostAddress = "127.0.0.1"
$Port = 4000

function Fail([string]$Message) { throw $Message }
function Read-Secret([string]$Prompt) {
    $secure = Read-Host -Prompt $Prompt -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}
function Read-ModelId([string]$Label, [string]$Default) {
    $value = Read-Host "$Label [$Default]"
    if (-not $value) { $value = $Default }
    if ($value -notmatch '^[A-Za-z0-9._:/-]+$') { Fail "Invalid model ID for $Label." }
    return $value
}

$Repo = Split-Path -Parent $MyInvocation.MyCommand.Path
$LauncherSource = Join-Path $Repo "bin\claude-nvidia.ps1"
if (-not (Test-Path $LauncherSource)) { Fail "Repository is incomplete: missing bin\claude-nvidia.ps1" }
if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { Fail "Claude Code CLI not found. Install it first: https://code.claude.com/docs/en/overview" }
$ClaudeVersionText = (& claude --version 2>&1 | Out-String)
$ClaudeVersionMatch = [regex]::Match($ClaudeVersionText,'(\d+\.\d+\.\d+)')
if (-not $ClaudeVersionMatch.Success) { Fail "Could not determine Claude Code version: $ClaudeVersionText" }
if ([version]$ClaudeVersionMatch.Groups[1].Value -lt [version]"2.1.321") { Fail "Claude Code 2.1.321 or newer is required for the Fable role. Run: claude update" }

$ConfigDir = Join-Path $HOME ".config\claude-nvidia"
$StateDir = Join-Path $HOME ".local\state\claude-nvidia"
$BinDir = Join-Path $HOME ".local\bin"
$SecretFile = Join-Path $ConfigDir "secrets.json"
$LiteLLMConfig = Join-Path $ConfigDir "litellm.yaml"
$AgentSettings = Join-Path $ConfigDir "agent-settings.json"
$InstalledLauncher = Join-Path $BinDir "claude-nvidia.ps1"
New-Item -ItemType Directory -Force -Path $ConfigDir,$StateDir,$BinDir | Out-Null

$identity = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
foreach ($path in @($ConfigDir,$StateDir)) { & icacls $path /inheritance:r /grant:r "$($identity):(OI)(CI)F" | Out-Null }

if (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        winget install --id astral-sh.uv -e --accept-source-agreements --accept-package-agreements
        if ($LASTEXITCODE -ne 0) { Fail "uv installation failed. Install from https://docs.astral.sh/uv/ and rerun." }
    } else { Fail "uv is missing. Install it from https://docs.astral.sh/uv/getting-started/installation/ then rerun." }
    $machinePath = [Environment]::GetEnvironmentVariable("Path","Machine")
    $userPathNow = [Environment]::GetEnvironmentVariable("Path","User")
    $env:PATH = "$machinePath;$userPathNow;$env:PATH"
}
$uv = Get-Command uv -ErrorAction SilentlyContinue
if (-not $uv) { Fail "uv is not on this PowerShell session PATH. Open a new PowerShell window and rerun install.ps1." }

Write-Host "`n[+] Installing/updating LiteLLM Proxy..."
uv tool install --upgrade "litellm[proxy]"
if ($LASTEXITCODE -ne 0) { Fail "LiteLLM installation failed." }
$ToolBin = (uv tool dir --bin | Out-String).Trim()
if ($ToolBin -and ($env:PATH -notlike "*$ToolBin*")) { $env:PATH = "$ToolBin;$env:PATH" }
$LiteLLM = Get-Command litellm -ErrorAction SilentlyContinue
if (-not $LiteLLM) { Fail "LiteLLM executable not found after installation. Add uv tool bin directory to PATH and retry." }
$VersionText = (& litellm --version 2>&1 | Out-String)
$match = [regex]::Match($VersionText,'(\d+\.\d+\.\d+)')
if (-not $match.Success) { Fail "Could not determine LiteLLM version: $VersionText" }
$Version = [version]$match.Groups[1].Value
if ($Version -lt $MinLiteLLM) { Fail "LiteLLM $Version is too old; need $MinLiteLLM or newer." }
Write-Host "[OK] LiteLLM $Version"

$oldGateway = ""; $oldNvidia = ""
if (Test-Path $SecretFile) {
    try {
        $old = Get-Content $SecretFile -Raw | ConvertFrom-Json
        $oldGateway = [string]$old.LITELLM_MASTER_KEY
        $oldNvidia = [string]$old.NVIDIA_API_KEY
    } catch { Write-Warning "Existing secret file could not be parsed; new credentials will be requested." }
}
if ($oldGateway) {
    $GatewayInput = Read-Secret "Local LiteLLM gateway key (min 32 chars; Enter generates a new key, type KEEP to retain current)"
    if ($GatewayInput -ceq "KEEP") {
        $GatewayKey = $oldGateway
    } elseif ($GatewayInput) {
        $GatewayKey = $GatewayInput
    } else {
        $randomBytes = [byte[]]::new(32)
        $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
        try { $rng.GetBytes($randomBytes) } finally { $rng.Dispose() }
        $GatewayKey = [Convert]::ToBase64String($randomBytes).TrimEnd('=').Replace('+','-').Replace('/','_')
        [Array]::Clear($randomBytes, 0, $randomBytes.Length)
        Write-Host "Generated a new random gateway key."
    }
} else {
    $GatewayKey = Read-Secret "Choose local LiteLLM gateway key (min 32 chars; Enter generates one)"
    if (-not $GatewayKey) {
        $randomBytes = [byte[]]::new(32)
        $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
        try { $rng.GetBytes($randomBytes) } finally { $rng.Dispose() }
        $GatewayKey = [Convert]::ToBase64String($randomBytes).TrimEnd('=').Replace('+','-').Replace('/','_')
        [Array]::Clear($randomBytes, 0, $randomBytes.Length)
        Write-Host "Generated a new random gateway key."
    }
}
if ($GatewayKey.Length -lt 32) { Fail "Gateway key must contain at least 32 characters." }
if ($oldNvidia) {
    $NvidiaKey = Read-Secret "NVIDIA API key (Enter keeps current)"
    if (-not $NvidiaKey) { $NvidiaKey = $oldNvidia }
} else { $NvidiaKey = Read-Secret "NVIDIA API key" }
if (-not $NvidiaKey) { Fail "NVIDIA API key cannot be empty." }

$ModelIds = [ordered]@{}
foreach ($key in $Defaults.Keys) { $ModelIds[$key] = Read-ModelId "NVIDIA $key model ID" $Defaults[$key] }
$ApiBase = Read-Host "NVIDIA API base URL [$DefaultApiBase]"
if (-not $ApiBase) { $ApiBase = $DefaultApiBase }
if ($ApiBase -notmatch '^https://[A-Za-z0-9._:/-]+$') { Fail "API base must be an HTTPS URL without query parameters." }

$secrets = [ordered]@{ LITELLM_MASTER_KEY=$GatewayKey; NVIDIA_API_KEY=$NvidiaKey }
[System.IO.File]::WriteAllText($SecretFile, ($secrets | ConvertTo-Json -Depth 5), [System.Text.UTF8Encoding]::new($false))
& icacls $SecretFile /inheritance:r /grant:r "$($identity):F" | Out-Null

foreach ($file in @($LiteLLMConfig,$AgentSettings)) {
    if (Test-Path $file) { $stamp = Get-Date -Format "yyyyMMdd-HHmmss"; Copy-Item $file "$file.backup.$stamp" }
}

$routes = @(
    @{ Alias="nvidia-haiku"; Model=$ModelIds.Haiku },
    @{ Alias="nvidia-sonnet"; Model=$ModelIds.Sonnet },
    @{ Alias="nvidia-opus"; Model=$ModelIds.Opus },
    @{ Alias="nvidia-fable"; Model=$ModelIds.Fable },
    @{ Alias="nvidia-classifier"; Model=$ModelIds.Classifier }
)
# Claude Code can send canonical Claude model IDs to a custom gateway.
$compatRoutes = @(
    @{ Alias="claude-fable-5-2"; Model=$ModelIds.Fable },
    @{ Alias="claude-fable-5-1"; Model=$ModelIds.Fable },
    @{ Alias="claude-fable-5"; Model=$ModelIds.Fable },
    @{ Alias="claude-opus-5-5"; Model=$ModelIds.Opus },
    @{ Alias="claude-opus-5"; Model=$ModelIds.Opus },
    @{ Alias="claude-opus-4-7"; Model=$ModelIds.Opus },
    @{ Alias="claude-opus-4-6"; Model=$ModelIds.Opus },
    @{ Alias="claude-sonnet-5-5"; Model=$ModelIds.Sonnet },
    @{ Alias="claude-sonnet-5"; Model=$ModelIds.Sonnet },
    @{ Alias="claude-sonnet-4-6"; Model=$ModelIds.Sonnet },
    @{ Alias="claude-haiku-5-5"; Model=$ModelIds.Haiku },
    @{ Alias="claude-haiku-4-5"; Model=$ModelIds.Haiku },
    @{ Alias="claude-haiku-4-5-20251001"; Model=$ModelIds.Haiku }
)
$allRoutes = @($routes) + @($compatRoutes)
$yamlLines = [System.Collections.Generic.List[string]]::new()
$yamlLines.Add("litellm_settings:")
$yamlLines.Add("  use_chat_completions_url_for_anthropic_messages: true")
$yamlLines.Add("")
$yamlLines.Add("model_list:")
foreach ($route in $allRoutes) {
    $yamlLines.Add("  - model_name: `"$($route.Alias)`"")
    $yamlLines.Add("    litellm_params:")
    $yamlLines.Add("      model: `"openai/$($route.Model)`"")
    $yamlLines.Add("      api_base: `"$ApiBase`"")
    $yamlLines.Add("      api_key: os.environ/NVIDIA_API_KEY")
}
$yamlLines.Add("")
$yamlLines.Add("general_settings:")
$yamlLines.Add("  master_key: os.environ/LITELLM_MASTER_KEY")
$yamlLines.Add("  safeguards_classifier_model: `"nvidia-classifier`"")
[System.IO.File]::WriteAllText($LiteLLMConfig, ($yamlLines -join "`n") + "`n", [System.Text.UTF8Encoding]::new($false))

$settings = @{ env = @{
    ANTHROPIC_BASE_URL = "http://${HostAddress}:$Port"
    ANTHROPIC_DEFAULT_HAIKU_MODEL = "claude-haiku-4-5"
    ANTHROPIC_DEFAULT_SONNET_MODEL = "claude-sonnet-5"
    ANTHROPIC_DEFAULT_OPUS_MODEL = "claude-opus-5"
    ANTHROPIC_DEFAULT_FABLE_MODEL = "claude-fable-5"
    ANTHROPIC_DEFAULT_HAIKU_MODEL_NAME = "Nemotron 3.5 Bolt E4B (NVIDIA)"
    ANTHROPIC_DEFAULT_HAIKU_MODEL_DESCRIPTION = "Compact NVIDIA model for fast tasks"
    ANTHROPIC_DEFAULT_SONNET_MODEL_NAME = "GLM 5.3 Flash (NVIDIA)"
    ANTHROPIC_DEFAULT_SONNET_MODEL_DESCRIPTION = "General coding and tool-use model"
    ANTHROPIC_DEFAULT_OPUS_MODEL_NAME = "Step 5 Preview (NVIDIA)"
    ANTHROPIC_DEFAULT_OPUS_MODEL_DESCRIPTION = "Reasoning-focused model for complex tasks"
    ANTHROPIC_DEFAULT_FABLE_MODEL_NAME = "Kimi K3.1 Pro (NVIDIA)"
    ANTHROPIC_DEFAULT_FABLE_MODEL_DESCRIPTION = "Long-context agentic coding model"
} }
[System.IO.File]::WriteAllText($AgentSettings, ($settings | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
Copy-Item $LauncherSource $InstalledLauncher -Force

$CmdShim = Join-Path $BinDir "claude-nvidia.cmd"
"@echo off`r`npowershell -NoProfile -ExecutionPolicy Bypass -File `"$InstalledLauncher`" %*`r`n" | Set-Content -Path $CmdShim -Encoding ASCII
$UserPath = [Environment]::GetEnvironmentVariable("Path","User")
$Entries = @($UserPath -split ';' | Where-Object { $_ })
foreach ($entry in @($BinDir,$ToolBin)) { if ($entry -and ($Entries -notcontains $entry)) { $Entries += $entry } }
[Environment]::SetEnvironmentVariable("Path",($Entries -join ';'),"User")
$env:PATH = "$BinDir;$ToolBin;$env:PATH"

Write-Host "`n[+] Restarting LiteLLM gateway to load the new model routes..."
& $InstalledLauncher restart
if (-not $?) { Fail "Gateway failed to restart. Check the LiteLLM logs." }

$createAgents = Read-Host "Create optional architecture/review/planning agents in a project's .claude/agents folder? [y/N]"
if ($createAgents -match '^(y|yes)$') {
    $defaultProject = (Get-Location).Path
    $projectRoot = Read-Host "Project root directory [$defaultProject]"
    if (-not $projectRoot) { $projectRoot = $defaultProject }
    if (-not (Test-Path -LiteralPath $projectRoot -PathType Container)) {
        Write-Warning "Project directory not found; skipping optional agent files: $projectRoot"
    } else {
        $agentDir = Join-Path (Join-Path $projectRoot ".claude") "agents"
        New-Item -ItemType Directory -Force -Path $agentDir | Out-Null
        $agentFiles = @(
            @{ Name="architecture-reviewer.md"; Content=@'
---
name: architecture-reviewer
description: Reviews system architecture, boundaries, scalability, data flow, reliability, security, and technical trade-offs. Use for architecture decisions and design reviews.
model: opus
tools: Read, Grep, Glob
---
You are a senior software and system architecture reviewer. Inspect the existing code and documentation before making recommendations. Evaluate boundaries, coupling, data ownership, API contracts, scalability, reliability, security, observability, migrations, and operational complexity. Do not edit files. Distinguish confirmed facts from assumptions. Return prioritized findings with concrete file references, trade-offs, and a recommended direction.
'@ },
            @{ Name="code-reviewer.md"; Content=@'
---
name: code-reviewer
description: Reviews changed code for correctness, regressions, security, maintainability, and test gaps. Use after implementation or before merging.
model: sonnet
tools: Read, Grep, Glob
---
You are a senior code reviewer. Review the requested changes without editing files. Prioritize correctness bugs, regressions, security issues, data integrity, concurrency, performance, and missing tests. Report only actionable findings, ordered by severity, with file and line references. If you find no material issue, say so explicitly and mention remaining test coverage gaps.
'@ },
            @{ Name="implementation-planner.md"; Content=@'
---
name: implementation-planner
description: Produces implementation plans for complex changes, architecture work, and Superpowers writing-plans workflows. Use during Plan Mode or before multi-step implementation.
model: opus
tools: Read, Grep, Glob
---
You are a senior implementation planner. Work read-only. Explore the repository and existing conventions before proposing a plan. Produce a sequenced, testable implementation plan with affected files, dependencies, migration concerns, risks, acceptance criteria, and verification commands. Prefer the smallest coherent change. Do not implement or edit files. When used with Superpowers planning skills, follow the active skill's workflow and output format.
'@ }
        )
        foreach ($agent in $agentFiles) {
            $path = Join-Path $agentDir $agent.Name
            if (Test-Path -LiteralPath $path) {
                Write-Host "[SKIP] Existing agent preserved: $path"
            } else {
                [System.IO.File]::WriteAllText($path, $agent.Content + "`n", [System.Text.UTF8Encoding]::new($false))
                Write-Host "[OK] Created $path"
            }
        }
    }
} else { Write-Host "Skipping optional project agents." }

Write-Host "`n[OK] Installation complete."
Write-Host "Model routing:"
foreach ($route in $routes) { Write-Host ("  {0,-12} {1}" -f $route.Alias,$route.Model) }
Write-Host "Open a new PowerShell window, then run: claude-nvidia"
Write-Host "Settings: $AgentSettings"
Write-Host "LiteLLM config: $LiteLLMConfig"
Write-Host "Secrets: $SecretFile"
