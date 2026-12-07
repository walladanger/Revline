param(
    [Parameter(Mandatory)][string]$Bundle,
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][string]$TestDirectory
)

$ErrorActionPreference = 'Stop'

function Assert-RevlineWindow {
    param([string]$Directory, [string]$Package)

    # Launch outside the build directory, as a shortcut or Explorer can do.
    $process = Start-Process -FilePath (Join-Path $Directory 'revline.exe') `
        -WorkingDirectory $TestDirectory -PassThru
    try {
        $timeout = [Diagnostics.Stopwatch]::StartNew()
        while ($timeout.Elapsed.TotalSeconds -lt 45) {
            $process.Refresh()
            if ($process.HasExited) {
                throw "$Package exited before opening a window (exit code $($process.ExitCode))."
            }
            if ($process.MainWindowHandle -ne [IntPtr]::Zero -and $process.MainWindowTitle -eq 'Revline') {
                Write-Host "$Package opened the Revline window."
                return
            }
            Start-Sleep -Milliseconds 250
        }
        throw "$Package did not open a Revline window within 45 seconds."
    }
    finally {
        if (-not $process.HasExited) {
            if (-not $process.CloseMainWindow() -or -not $process.WaitForExit(5000)) {
                $process.Kill()
                $process.WaitForExit()
            }
        }
        $process.Dispose()
    }
}

New-Item -ItemType Directory -Path $TestDirectory | Out-Null
$portable = Join-Path $TestDirectory 'Portable Revline'
Copy-Item -LiteralPath $Bundle -Destination $portable -Recurse
Assert-RevlineWindow -Directory $portable -Package 'Portable build'

$installed = Join-Path $TestDirectory 'Installed Revline'
$log = Join-Path $TestDirectory 'setup.log'
$setup = Start-Process -FilePath $Installer -PassThru -ArgumentList @(
    '/CURRENTUSER', '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART',
    "/DIR=`"$installed`"", "/LOG=`"$log`""
)
try {
    if (-not $setup.WaitForExit(120000)) {
        $setup.Kill($true)
        $setup.WaitForExit()
        throw 'Setup did not finish within 120 seconds.'
    }
    if ($setup.ExitCode -ne 0) {
        throw "Setup failed with exit code $($setup.ExitCode)."
    }
}
finally {
    $setup.Dispose()
}
Assert-RevlineWindow -Directory $installed -Package 'Installed build'
