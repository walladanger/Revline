<#
Revline - make the permanent Android signing key (run once, on your PC)

Double-click make-signing-key.cmd, or run:
    powershell -NoProfile -ExecutionPolicy Bypass -File make-signing-key.ps1

What it does:
  1. Makes one release key (RSA 4096, PKCS12, valid 30 years) in C:\Users\<you>\Revline-signing
     (a local folder, not Documents, so OneDrive never syncs it).
     If that key already exists it is reused. It never overwrites an existing key.
  2. Writes key.properties next to the key, and into D:\GitHub\Revline\app\android when that
     folder exists (git-ignored there), so builds made on this PC use the same key.
  3. Copies the key folder to a second place you choose (NAS share, USB stick) and checks the copy.
  4. Puts the key into the GitHub secrets of walladanger/Revline. The Builds workflow signs every
     APK with it and checks the result against the key's certificate fingerprint.
  5. Optionally starts the Builds workflow, waits for it and downloads the APK to Downloads\Revline.

Why: Android only installs an update over an app signed with the same key. Keep this key forever.
If it is lost, no later Revline can install over the old one without wiping the app's data.

Your password stays on this PC and in GitHub's encrypted secrets. Nothing is sent anywhere else.
#>

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$Repo        = 'walladanger/Revline'
$Alias       = 'revline'
$Workflow    = 'builds.yml'
$KeyDir      = Join-Path $env:USERPROFILE 'Revline-signing'
$Jks         = Join-Path $KeyDir 'revline-release.jks'
$KeyProps    = Join-Path $KeyDir 'key.properties'
$RepoAndroid = 'D:\GitHub\Revline\app\android'
$JreDir      = Join-Path $env:LOCALAPPDATA 'Revline\jre'

function Say($text, $color = 'Gray') { Write-Host $text -ForegroundColor $color }
function Step($text) { Write-Host ''; Write-Host "== $text" -ForegroundColor Cyan }
function Fail($text) {
    Write-Host ''
    Write-Host "STOPPED: $text" -ForegroundColor Red
    Remove-Item Env:REVLINE_KS_PW -ErrorAction SilentlyContinue
    exit 1
}
function YesNo($question, [bool]$default = $true) {
    $hint = if ($default) { 'Y/n' } else { 'y/N' }
    $a = Read-Host "$question ($hint)"
    if ([string]::IsNullOrWhiteSpace($a)) { return $default }
    return $a.Trim().ToLower().StartsWith('y')
}
function Plain([Security.SecureString]$s) {
    $p = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($p) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($p) }
}
function New-Password([int]$length = 32) {
    # No look-alike characters (0/O, 1/l/I) so it can be read off a screen if ever needed.
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'
    $limit = 256 - (256 % $chars.Length)
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    $b = New-Object byte[] 1
    $sb = New-Object System.Text.StringBuilder
    while ($sb.Length -lt $length) {
        $rng.GetBytes($b)
        if ($b[0] -lt $limit) { [void]$sb.Append($chars[$b[0] % $chars.Length]) }
    }
    return $sb.ToString()
}
function Test-PasswordText([string]$pw) {
    if ($pw.Length -lt 12) { return 'Use 12 or more characters.' }
    if ($pw -ne $pw.Trim()) { return 'No spaces at the start or end.' }
    foreach ($ch in $pw.ToCharArray()) {
        if ([int]$ch -lt 33 -or [int]$ch -gt 126) { return 'Use plain keyboard characters only (no spaces, no accents).' }
    }
    return $null
}
function Escape-Prop([string]$v) { return $v.Replace('\', '\\') }
function Read-Props([string]$path) {
    $map = @{}
    foreach ($line in Get-Content -LiteralPath $path) {
        if ($line -match '^\s*([A-Za-z]+)\s*=\s*(.*)$') { $map[$Matches[1]] = $Matches[2].Replace('\\', '\') }
    }
    return $map
}

function Find-Keytool {
    $c = New-Object System.Collections.Generic.List[string]
    if ($env:JAVA_HOME) { $c.Add((Join-Path $env:JAVA_HOME 'bin\keytool.exe')) }
    $cmd = Get-Command keytool.exe -ErrorAction SilentlyContinue
    if ($cmd) { $c.Add($cmd.Source) }
    $c.Add("$env:ProgramFiles\Android\Android Studio\jbr\bin\keytool.exe")
    $c.Add("$env:LOCALAPPDATA\Programs\Android Studio\jbr\bin\keytool.exe")
    $c.Add("$env:ProgramFiles\Android\Android Studio\jre\bin\keytool.exe")
    $roots = @("$env:ProgramFiles\Java", "$env:ProgramFiles\Eclipse Adoptium", "$env:ProgramFiles\Microsoft",
               "$env:ProgramFiles\Zulu", "$env:ProgramFiles\BellSoft", "$env:ProgramFiles\Amazon Corretto",
               "$env:LOCALAPPDATA\Programs\Eclipse Adoptium", "$env:LOCALAPPDATA\JetBrains\Toolbox\apps", $JreDir)
    foreach ($r in $roots) {
        if (Test-Path -LiteralPath $r) {
            Get-ChildItem -LiteralPath $r -Recurse -Depth 5 -Filter keytool.exe -ErrorAction SilentlyContinue |
                ForEach-Object { $c.Add($_.FullName) }
        }
    }
    foreach ($p in $c) { if ($p -and (Test-Path -LiteralPath $p)) { return $p } }
    return $null
}

function Find-Gh {
    $g = Get-Command gh.exe -ErrorAction SilentlyContinue
    if ($g) { return $g.Source }
    foreach ($p in @("$env:ProgramFiles\GitHub CLI\gh.exe", "$env:LOCALAPPDATA\Programs\GitHub CLI\gh.exe")) {
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}

Say ''
Say 'Revline: permanent Android signing key' 'White'
Say "Key folder: $KeyDir"

# ---------------------------------------------------------------- keytool
Step 'Finding keytool (comes with Java / Android Studio)'
$kt = Find-Keytool
if (-not $kt) {
    Say 'No Java found on this PC.' 'Yellow'
    if (-not (YesNo 'Download a portable Java 21 runtime (about 45 MB, Eclipse Temurin) just for this?')) {
        Fail 'keytool is needed. Install Android Studio or a JDK, then run this again.'
    }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $zip = Join-Path $env:TEMP 'revline-temurin-jre21.zip'
    try {
        Invoke-WebRequest -UseBasicParsing -OutFile $zip -ErrorAction Stop `
            -Uri 'https://api.adoptium.net/v3/binary/latest/21/ga/windows/x64/jre/hotspot/normal/eclipse?project=jdk'
        New-Item -ItemType Directory -Force -Path $JreDir -ErrorAction Stop | Out-Null
        Expand-Archive -LiteralPath $zip -DestinationPath $JreDir -Force -ErrorAction Stop
    } catch { Fail "Could not download Java: $($_.Exception.Message)" }
    finally { Remove-Item -LiteralPath $zip -ErrorAction SilentlyContinue }
    $kt = Find-Keytool
    if (-not $kt) { Fail 'Java downloaded but keytool.exe was not found inside it.' }
}
Say "Using $kt" 'Green'

# ---------------------------------------------------------------- key
New-Item -ItemType Directory -Force -Path $KeyDir | Out-Null
$pw = $null
if (Test-Path -LiteralPath $Jks) {
    Step 'Key already exists - reusing it (never overwritten)'
    if (Test-Path -LiteralPath $KeyProps) {
        $pw = (Read-Props $KeyProps)['storePassword']
    }
    if (-not $pw) { $pw = Plain (Read-Host 'Password of the existing key' -AsSecureString) }
    $env:REVLINE_KS_PW = $pw
    & $kt -list -keystore $Jks -storetype PKCS12 '-storepass:env' 'REVLINE_KS_PW' -alias $Alias *> $null
    if ($LASTEXITCODE -ne 0) { Fail "The password does not open $Jks (or alias '$Alias' is missing)." }
    Say 'Existing key opens with that password.' 'Green'
} else {
    Step 'Making the key'
    Say 'Type a password for the key (12+ plain characters),'
    Say 'or just press Enter to have a strong one made. Either way it is saved in key.properties'
    Say 'in the key folder and its backup, so you will not need to remember it.'
    while (-not $pw) {
        $first = Plain (Read-Host 'Password (Enter = make one)' -AsSecureString)
        if ($first.Length -eq 0) { $pw = New-Password; Say 'A 32-character password was made.' 'Green'; break }
        $problem = Test-PasswordText $first
        if ($problem) { Say $problem 'Yellow'; continue }
        $again = Plain (Read-Host 'Same password again' -AsSecureString)
        if ($first -ne $again) { Say 'They do not match - try again.' 'Yellow'; continue }
        $pw = $first
    }
    $env:REVLINE_KS_PW = $pw
    & $kt -genkeypair -keystore $Jks -storetype PKCS12 -alias $Alias `
        '-storepass:env' 'REVLINE_KS_PW' '-keypass:env' 'REVLINE_KS_PW' `
        -keyalg RSA -keysize 4096 -sigalg SHA256withRSA -validity 10950 `
        -dname 'CN=Revline, OU=EFI2000, O=walladanger' *> $null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $Jks)) { Fail 'keytool could not make the key.' }
    Say "Key made: $Jks" 'Green'
}

# Certificate fingerprint = SHA-256 of the certificate (DER). apksigner reports the same number,
# and the Builds workflow compares the two so a wrong key can never ship.
$der = Join-Path $env:TEMP 'revline-release-cert.der'
& $kt -exportcert -keystore $Jks -storetype PKCS12 -alias $Alias '-storepass:env' 'REVLINE_KS_PW' -file $der *> $null
if ($LASTEXITCODE -ne 0) { Fail 'Could not read the certificate from the key.' }
$certSha = (Get-FileHash -LiteralPath $der -Algorithm SHA256).Hash.ToLower()
Remove-Item -LiteralPath $der -ErrorAction SilentlyContinue
Say "Certificate SHA-256: $certSha"

# ---------------------------------------------------------------- key.properties + README
$storeFile = $Jks.Replace('\', '/')
$props = @(
    '# Revline release signing. Keep private. Read by app/android/app/build.gradle.kts.',
    "storeFile=$storeFile",
    "storePassword=$(Escape-Prop $pw)",
    "keyAlias=$Alias",
    "keyPassword=$(Escape-Prop $pw)",
    "# certificate SHA-256: $certSha"
)
Set-Content -LiteralPath $KeyProps -Value $props -Encoding ASCII
$readme = @(
    'Revline release signing key',
    '===========================',
    "Made: $(Get-Date -Format 'yyyy-MM-dd HH:mm')   Alias: $Alias   Certificate SHA-256: $certSha",
    '',
    'revline-release.jks  - the key. Every Revline APK must be signed with it, or Android',
    '                       refuses to update the installed app without wiping its data.',
    'key.properties       - its password and alias. Copy into Revline\app\android\ (git-ignored)',
    '                       and fix storeFile if the folder moves.',
    '',
    'GitHub secrets used by the Builds workflow: REVLINE_KEYSTORE_BASE64, REVLINE_KEYSTORE_PASSWORD,',
    'REVLINE_KEY_ALIAS, REVLINE_KEY_PASSWORD, REVLINE_CERT_SHA256. Run make-signing-key.cmd again to',
    'put them back: it reuses this key and never makes a new one while revline-release.jks is here.',
    '',
    'Keep at least two copies (this folder plus NAS or USB). Never commit or share them.'
)
Set-Content -LiteralPath (Join-Path $KeyDir 'README.txt') -Value $readme -Encoding ASCII

if (Test-Path -LiteralPath $RepoAndroid) {
    Set-Content -LiteralPath (Join-Path $RepoAndroid 'key.properties') -Value $props -Encoding ASCII
    Say "PC builds: wrote $RepoAndroid\key.properties (git-ignored)" 'Green'
}

# ---------------------------------------------------------------- second copy
Step 'Second copy of the key folder'
Say 'Give a folder on your NAS or a USB stick (e.g. \\truenas\backup or E:\). Enter = skip.'
$backup = Read-Host 'Backup folder'
if (-not [string]::IsNullOrWhiteSpace($backup)) {
    $dest = Join-Path $backup.Trim() 'Revline-signing'
    try {
        New-Item -ItemType Directory -Force -Path $dest -ErrorAction Stop | Out-Null
        Copy-Item -Path (Join-Path $KeyDir '*') -Destination $dest -Force -ErrorAction Stop
        $a = (Get-FileHash -LiteralPath $Jks -Algorithm SHA256).Hash
        $b = (Get-FileHash -LiteralPath (Join-Path $dest 'revline-release.jks') -Algorithm SHA256).Hash
        if ($a -ne $b) { throw 'the copy does not match the original' }
        Say "Copied and checked: $dest" 'Green'
    } catch {
        Say "Backup failed: $($_.Exception.Message)" 'Red'
        Say "Copy $KeyDir somewhere safe by hand." 'Yellow'
    }
} else {
    Say "No second copy made. Copy $KeyDir to your NAS or a USB stick soon." 'Yellow'
}

# ---------------------------------------------------------------- GitHub secrets
Step "GitHub secrets for $Repo"
$secrets = [ordered]@{
    'REVLINE_KEYSTORE_BASE64'   = [Convert]::ToBase64String([IO.File]::ReadAllBytes($Jks))
    'REVLINE_KEYSTORE_PASSWORD' = $pw
    'REVLINE_KEY_ALIAS'         = $Alias
    'REVLINE_KEY_PASSWORD'      = $pw
    'REVLINE_CERT_SHA256'       = $certSha
}

$gh = Find-Gh
if (-not $gh -and (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
    if (YesNo 'GitHub CLI (gh) is not installed. Install it with winget? (No = paste the secrets by hand)') {
        winget install --id GitHub.cli -e --source winget --accept-package-agreements --accept-source-agreements
        $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
        $gh = Find-Gh
    }
}

$setOk = $false
if ($gh) {
    & $gh auth status --hostname github.com *> $null
    if ($LASTEXITCODE -ne 0) {
        Say 'Signing in to GitHub - a browser window opens; approve it there.' 'Yellow'
        & $gh auth login --hostname github.com --git-protocol https --web
    }
    $setOk = $true
    foreach ($name in $secrets.Keys) {
        # Sent on stdin, so the value never appears on a command line. gh trims the trailing newline.
        $secrets[$name] | & $gh secret set $name --repo $Repo
        if ($LASTEXITCODE -ne 0) { Say "  $name - FAILED" 'Red'; $setOk = $false } else { Say "  $name - set" 'Green' }
    }
}

if (-not $setOk) {
    Say 'Paste them by hand: a GitHub page opens; each value goes onto the clipboard in turn.' 'Yellow'
    Say '(If Windows clipboard history is on, clear it afterwards: Win+V, Clear all.)'
    Start-Process "https://github.com/$Repo/settings/secrets/actions/new"
    foreach ($name in $secrets.Keys) {
        Set-Clipboard -Value $secrets[$name]
        Say ''
        Say "Name:  $name" 'White'
        Read-Host 'Value is on the clipboard. Paste it, click "Add secret", open "New repository secret" again, then press Enter'
    }
    Set-Clipboard -Value ' '
    Say 'Clipboard cleared.' 'Green'
}

Remove-Item Env:REVLINE_KS_PW -ErrorAction SilentlyContinue
$secrets = $null
$pw = $null

# ---------------------------------------------------------------- build
if ($gh -and $setOk) {
    Step 'Android build'
    if (YesNo 'Start the Builds workflow on main now?') {
        & $gh workflow run $Workflow --repo $Repo --ref main
        if ($LASTEXITCODE -ne 0) {
            Say "Could not start it. Open https://github.com/$Repo/actions and run Builds by hand." 'Red'
        } else {
            Start-Sleep -Seconds 8
            $runId = (& $gh run list --repo $Repo --workflow $Workflow --event workflow_dispatch --limit 1 --json databaseId --jq '.[0].databaseId')
            Say "Started: https://github.com/$Repo/actions/runs/$runId" 'Green'
            if ($runId -and (YesNo 'Wait for it and download the APK to Downloads\Revline? (about 10-15 minutes)')) {
                & $gh run watch $runId --repo $Repo --exit-status
                if ($LASTEXITCODE -eq 0) {
                    $dl = Join-Path $env:USERPROFILE 'Downloads\Revline'
                    New-Item -ItemType Directory -Force -Path $dl | Out-Null
                    & $gh run download $runId --repo $Repo -n Revline-android -D $dl
                    Say "APK saved in $dl" 'Green'
                    Start-Process explorer.exe $dl
                } else {
                    Say "The build failed. Open https://github.com/$Repo/actions/runs/$runId for the log." 'Red'
                }
            }
        }
    }
}

Step 'Done'
Say "Key folder:   $KeyDir"
Say "Fingerprint:  $certSha"
Say 'Every APK from the Builds workflow is now signed with this key and checked against it.'
if (-not ($gh -and $setOk)) {
    Say "Start the build: https://github.com/$Repo/actions -> Builds -> Run workflow (branch main)." 'Yellow'
}
