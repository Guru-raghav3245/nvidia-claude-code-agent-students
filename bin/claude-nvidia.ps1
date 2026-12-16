param(
    [Parameter(ValueFromRemainingArguments=$true)]
    [string[]]$ClaudeArgs
)
$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest
# With no arguments this is $null, and .Count on $null fails in strict mode.
if ($null -eq $ClaudeArgs) { $ClaudeArgs = @() }

# claude, uv and litellm live here. This changes PATH for this process only, which needs no permission.
$env:PATH = "$HOME\.local\bin;$env:PATH"

$ConfigDir = Join-Path $HOME ".config\claude-nvidia"
$StateDir = Join-Path $HOME ".local\state\claude-nvidia"
$SecretFile = Join-Path $ConfigDir "secrets.json"
$ConfigFile = Join-Path $ConfigDir "litellm.yaml"
$AgentSettings = Join-Path $ConfigDir "agent-settings.json"
$LogFile = Join-Path $StateDir "litellm.log"
$PidFile = Join-Path $StateDir "litellm.pid"
$HostAddress = "127.0.0.1"
$Port = 4000
$BaseUrl = "http://${HostAddress}:$Port"

function Fail([string]$Message) { throw $Message }
function Get-Secrets {
    if (-not (Test-Path $SecretFile)) { Fail "Secrets missing. Run install.ps1 again." }
    $s = Get-Content $SecretFile -Raw | ConvertFrom-Json
    if (-not $s.NVIDIA_API_KEY -or -not $s.LITELLM_MASTER_KEY) { Fail "Secrets file is incomplete." }
    return $s
}
function Test-Gateway {
    try {
        $headers = @{ Authorization = "Bearer $($script:Secrets.LITELLM_MASTER_KEY)" }
        Invoke-RestMethod -Uri "$BaseUrl/v1/models" -Headers $headers -TimeoutSec 5 | Out-Null
        return $true
    } catch { return $false }
}
function Start-Gateway {
    if (Test-Gateway) { Write-Host "LiteLLM already running."; return }
    $listener = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
    if ($listener) { Fail "Port $Port is occupied by another process. Refusing to stop it." }
    $litellm = Get-Command litellm -ErrorAction SilentlyContinue
    if (-not $litellm) { Fail "LiteLLM not found. Re-run install.ps1 or add uv tool bin to PATH." }
    $env:NVIDIA_API_KEY = $script:Secrets.NVIDIA_API_KEY
    $env:LITELLM_MASTER_KEY = $script:Secrets.LITELLM_MASTER_KEY
    $proc = Start-Process -FilePath $litellm.Source `
        -ArgumentList @("--config", "`"$ConfigFile`"", "--host", $HostAddress, "--port", "$Port") `
        -WorkingDirectory $HOME -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $LogFile -RedirectStandardError ($LogFile + ".err")
    Set-Content -Path $PidFile -Value $proc.Id
    for ($i=0; $i -lt 60; $i++) {
        Start-Sleep -Seconds 1
        if (Test-Gateway) { Write-Host "LiteLLM gateway ready."; return }
        if ($proc.HasExited) { break }
    }
    Remove-Item $PidFile -ErrorAction SilentlyContinue
    Fail "LiteLLM failed to start. Inspect $LogFile and $($LogFile).err"
}
function Stop-Gateway {
    $ids = @()
    if (Test-Path $PidFile) {
        $raw = (Get-Content $PidFile -Raw).Trim()
        $parsed = 0
        if ([int]::TryParse($raw,[ref]$parsed)) { $ids = @($parsed) }
    } else {
        $ids = @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -ExpandProperty OwningProcess -Unique)
    }
    if (-not $ids -or $ids.Count -eq 0) { Remove-Item $PidFile -Force -ErrorAction SilentlyContinue; Write-Host "No running gateway found."; return }
    $stopped = $false
    foreach ($id in $ids) {
        $proc = Get-CimInstance Win32_Process -Filter "ProcessId = $id" -ErrorAction SilentlyContinue
        if (-not $proc) { continue }
        if ($proc.CommandLine -notlike "*litellm*" -or $proc.CommandLine -notlike "*$ConfigFile*") {
            Fail "Port $Port is used by an unmanaged process (PID $id). Refusing to stop it. Inspect with: Get-NetTCPConnection -LocalPort $Port -State Listen"
        }
        Stop-Process -Id $id -Force
        $stopped = $true
    }
    Remove-Item $PidFile -Force -ErrorAction SilentlyContinue
    if ($stopped) { Start-Sleep -Seconds 2; Write-Host "Stopped managed LiteLLM gateway." } else { Write-Host "No matching managed LiteLLM process found." }
}
function Show-Models {
    $headers = @{ Authorization = "Bearer $($script:Secrets.LITELLM_MASTER_KEY)" }
    $r = Invoke-RestMethod -Uri "$BaseUrl/v1/models" -Headers $headers -TimeoutSec 5
    $ids = @($r.data | ForEach-Object { $_.id })
    $wanted = @("nvidia-haiku","nvidia-sonnet","nvidia-opus","nvidia-fable","nvidia-classifier","claude-fable-5","claude-opus-5","claude-sonnet-5","claude-haiku-4-5","claude-fable-5-2","claude-opus-5-5","claude-sonnet-5-5","claude-haiku-5-5")
    Write-Host "Gateway model IDs:"
    foreach ($id in $wanted) { if ($ids -contains $id) { Write-Host "[OK] $id" } else { Write-Host "[MISSING] $id" } }
}
function Doctor([bool]$ApiTest) {
    $litellm = Get-Command litellm -ErrorAction SilentlyContinue
    if (-not $litellm) { Fail "LiteLLM command not found." }
    Write-Host "LiteLLM: $(& litellm --version | Select-Object -First 1)"
    $claude = Get-Command claude -ErrorAction SilentlyContinue
    if (-not $claude) { Fail "Claude Code CLI not found." }
    Write-Host "Claude Code: $(& claude --version | Select-Object -First 1)"
    Write-Host "Config: $ConfigFile"
    Write-Host "Agent settings: $AgentSettings"
    if (-not (Test-Gateway)) { Fail "Gateway is not healthy." }
    Write-Host "Authenticated gateway: OK"
    if ($ApiTest) {
        Write-Host "Sending Sonnet-route inference request (uses NVIDIA API quota)..."
        $headers = @{ Authorization = "Bearer $($script:Secrets.LITELLM_MASTER_KEY)"; "anthropic-version" = "2023-06-01" }
        $body = @{ model="nvidia-sonnet"; max_tokens=32; messages=@(@{role="user";content="Reply exactly NVIDIA_GATEWAY_OK"}) } | ConvertTo-Json -Depth 10
        $r = Invoke-RestMethod -Method Post -Uri "$BaseUrl/v1/messages" -Headers $headers -ContentType "application/json" -Body $body
        ($r.content | Where-Object type -eq "text" | ForEach-Object text) -join " "
    }
}

New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
if (-not (Test-Path $ConfigFile) -or -not (Test-Path $AgentSettings)) { Fail "Configuration missing. Run install.ps1." }
$script:Secrets = Get-Secrets
$env:NVIDIA_API_KEY = $script:Secrets.NVIDIA_API_KEY
$env:LITELLM_MASTER_KEY = $script:Secrets.LITELLM_MASTER_KEY
$env:ANTHROPIC_AUTH_TOKEN = $script:Secrets.LITELLM_MASTER_KEY
Remove-Item Env:ANTHROPIC_API_KEY -ErrorAction SilentlyContinue

if ($ClaudeArgs.Count -gt 0 -and $ClaudeArgs[0] -eq "start") { Start-Gateway; exit 0 }
if ($ClaudeArgs.Count -gt 0 -and $ClaudeArgs[0] -eq "stop") { Stop-Gateway; exit 0 }
if ($ClaudeArgs.Count -gt 0 -and $ClaudeArgs[0] -eq "restart") { Stop-Gateway; Start-Gateway; exit 0 }
if ($ClaudeArgs.Count -gt 0 -and $ClaudeArgs[0] -eq "models") { Show-Models; exit 0 }
if ($ClaudeArgs.Count -gt 0 -and $ClaudeArgs[0] -eq "logs") {
    if (Test-Path $LogFile) { Get-Content $LogFile -Tail 80 }
    if (Test-Path ($LogFile + ".err")) { Get-Content ($LogFile + ".err") -Tail 40 }
    exit 0
}
if ($ClaudeArgs.Count -gt 0 -and $ClaudeArgs[0] -eq "doctor") {
    $api = $ClaudeArgs -contains "--api-test"
    Doctor $api
    exit 0
}
if ($ClaudeArgs.Count -gt 0 -and $ClaudeArgs[0] -in @("--help","-h")) {
    Write-Host "Usage: claude-nvidia [Claude args...] | start | stop | restart | models | doctor [--api-test] | logs"
    exit 0
}

Start-Gateway
$claude = Get-Command claude -ErrorAction SilentlyContinue
if (-not $claude) { Fail "Claude Code CLI not found." }
$hasModel = $false
foreach ($arg in $ClaudeArgs) { if ($arg -eq "--model" -or $arg -eq "-m" -or $arg -like "--model=*") { $hasModel = $true } }
Write-Host "Starting Claude Code through NVIDIA model routing."
if ($hasModel) { & $claude.Source --settings $AgentSettings @ClaudeArgs }
else { & $claude.Source --settings $AgentSettings --model sonnet @ClaudeArgs }
exit $LASTEXITCODE
