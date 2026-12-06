<#
  WelcomeHome.ps1 - Alexa says "Welcome home" when a family phone joins the Wi-Fi.

  How it works:
    - Polls the local UniFi console for connected clients every PollSeconds.
    - Someone counts as "away" once their phone has been gone for AwayMinutes
      (this filters out iPhones briefly dropping Wi-Fi while asleep).
    - When an "away" phone reconnects, Voice Monkey (v3 API) makes the Echo speak.
    - People already home when the script starts are NOT greeted.

  Usage (from PowerShell, in this folder):
    .\WelcomeHome.ps1 -Test     # check UniFi + who is home, and make the Echo say a test line
    .\WelcomeHome.ps1           # run the watcher (Ctrl+C to stop)
#>
param(
    [switch]$Test,
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'config.json')
)

$ErrorActionPreference = 'Stop'

# --- Load config -------------------------------------------------------------
if (-not (Test-Path $ConfigPath)) { throw "Config not found: $ConfigPath" }
$cfg = Get-Content $ConfigPath -Raw | ConvertFrom-Json
foreach ($k in 'UnifiHost','UnifiApiKey','VoiceMonkeyToken','VoiceMonkeyDevice','People') {
    if (-not $cfg.$k -or "$($cfg.$k)" -like 'PASTE*') { throw "Fill in '$k' in $ConfigPath" }
}
$pollSeconds = if ($cfg.PollSeconds) { [int]$cfg.PollSeconds } else { 30 }
$awayMinutes = if ($cfg.AwayMinutes) { [int]$cfg.AwayMinutes } else { 10 }
$logPath     = Join-Path $PSScriptRoot 'welcomehome.log'

# --- TLS: UniFi console uses a self-signed cert (PowerShell 5.1 workaround) ---
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
if (-not ('WH.TrustAllCerts' -as [type])) {
    Add-Type @"
namespace WH {
  using System.Net; using System.Security.Cryptography.X509Certificates;
  public class TrustAllCerts : ICertificatePolicy {
    public bool CheckValidationResult(ServicePoint sp, X509Certificate c, WebRequest r, int p) { return true; }
  }
}
"@
}
[Net.ServicePointManager]::CertificatePolicy = New-Object WH.TrustAllCerts

function Write-Log([string]$msg) {
    $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $msg
    Write-Host $line
    Add-Content -Path $logPath -Value $line -Encoding utf8
}

# Returns a hashtable of lowercase MAC -> client record for currently connected clients.
function Get-ConnectedClients {
    $uri = "https://$($cfg.UnifiHost)/proxy/network/api/s/default/stat/sta"
    $r = Invoke-RestMethod -Uri $uri -Headers @{ 'X-API-KEY' = $cfg.UnifiApiKey } -TimeoutSec 15
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $map = @{}
    foreach ($c in $r.data) {
        # Only count clients the console has heard from in the last 3 minutes.
        if ($c.last_seen -and ($now - [long]$c.last_seen) -gt 180) { continue }
        $map[$c.mac.ToLower()] = $c
    }
    return $map
}

function Send-Announcement([string]$speech) {
    $body = @{
        token  = $cfg.VoiceMonkeyToken
        device = $cfg.VoiceMonkeyDevice
        speech = $speech
    }
    if ($cfg.Voice) { $body.voice = $cfg.Voice }
    if ($cfg.Chime) { $body.chime = $cfg.Chime }
    Invoke-RestMethod -Uri 'https://api-v3.voicemonkey.io/announce' -Method Post `
        -ContentType 'application/json' -Body ($body | ConvertTo-Json) -TimeoutSec 15 | Out-Null
}

function Test-QuietHours {
    if (-not $cfg.QuietStart -or -not $cfg.QuietEnd) { return $false }
    $now = (Get-Date).TimeOfDay
    $s = [TimeSpan]::Parse($cfg.QuietStart); $e = [TimeSpan]::Parse($cfg.QuietEnd)
    if ($s -lt $e) { return ($now -ge $s -and $now -lt $e) }
    return ($now -ge $s -or $now -lt $e)   # window crosses midnight
}

# --- Test mode ---------------------------------------------------------------
if ($Test) {
    $clients = Get-ConnectedClients
    Write-Host "UniFi OK - $($clients.Count) clients connected."
    foreach ($p in $cfg.People) {
        $isHome = $clients.ContainsKey($p.Mac.ToLower())
        Write-Host ("  {0,-10} {1}  -> {2}" -f $p.Name, $p.Mac, $(if ($isHome) { 'HOME' } else { 'not seen' }))
    }
    Write-Host 'Sending test announcement to Alexa...'
    Send-Announcement 'This is a test of the welcome home system.'
    Write-Host 'Sent. If the Echo did not speak, check the Voice Monkey token and device ID.'
    return
}

# --- Watch loop --------------------------------------------------------------
# State per person: Home (bool), LastSeen (DateTime), Away (bool = gone long enough to greet)
$state = @{}
$initial = Get-ConnectedClients
foreach ($p in $cfg.People) {
    $isHome = $initial.ContainsKey($p.Mac.ToLower())
    $state[$p.Mac.ToLower()] = @{ LastSeen = $(if ($isHome) { Get-Date } else { [DateTime]::MinValue }); Away = -not $isHome }
    Write-Log ("Start: {0} is {1}" -f $p.Name, $(if ($isHome) { 'home' } else { 'away' }))
}
Write-Log "Watching every $pollSeconds s; someone is 'away' after $awayMinutes min gone. Ctrl+C to stop."

while ($true) {
    Start-Sleep -Seconds $pollSeconds
    try { $clients = Get-ConnectedClients }
    catch { Write-Log "UniFi poll failed: $($_.Exception.Message)"; continue }

    foreach ($p in $cfg.People) {
        $mac = $p.Mac.ToLower(); $s = $state[$mac]
        if ($clients.ContainsKey($mac)) {
            if ($s.Away) {
                $s.Away = $false
                if (Test-QuietHours) {
                    Write-Log "$($p.Name) arrived (quiet hours - no announcement)"
                } else {
                    $msg = if ($p.Message) { $p.Message } else { "Welcome home, $($p.Name)!" }
                    try { Send-Announcement $msg; Write-Log "$($p.Name) arrived -> announced: $msg" }
                    catch { Write-Log "$($p.Name) arrived but announcement failed: $($_.Exception.Message)" }
                }
            }
            $s.LastSeen = Get-Date
        }
        elseif (-not $s.Away -and ((Get-Date) - $s.LastSeen).TotalMinutes -ge $awayMinutes) {
            $s.Away = $true
            Write-Log "$($p.Name) is now away"
        }
    }
}
