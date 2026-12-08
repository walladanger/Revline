param(
    [Parameter(Mandatory)][string]$Bundle,
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][string]$TestDirectory
)

$ErrorActionPreference = 'Stop'

function Assert-RevlineWindow {
    param(
        [Diagnostics.Process]$Process,
        [string]$Package,
        [string]$ExpectedExecutable
    )

    if ($null -eq $Process) {
        throw "$Package did not start a trackable process."
    }

    try {
        $startup = [Diagnostics.Stopwatch]::StartNew()
        $responsive = $null
        while ($startup.Elapsed.TotalSeconds -lt 45 -or $null -ne $responsive) {
            $Process.Refresh()
            if ($Process.HasExited) {
                throw "$Package exited during startup verification (exit code $($Process.ExitCode))."
            }

            $hasWindow = $Process.MainWindowHandle -ne [IntPtr]::Zero -and
                $Process.MainWindowTitle -eq 'Revline'
            if ($null -eq $responsive -and $hasWindow -and $Process.Responding) {
                if ($Process.Path -ne $ExpectedExecutable) {
                    throw "$Package launched '$($Process.Path)' instead of '$ExpectedExecutable'."
                }
                $responsive = [Diagnostics.Stopwatch]::StartNew()
            }

            if ($null -ne $responsive) {
                if (-not $hasWindow -or -not $Process.Responding) {
                    throw "$Package lost its window or stopped responding during startup verification."
                }
                if ($responsive.Elapsed.TotalSeconds -ge 5) {
                    Write-Host "$Package opened Revline and stayed responsive for 5 seconds."
                    return
                }
            }
            Start-Sleep -Milliseconds 250
        }
        throw "$Package did not open a responsive Revline window within 45 seconds."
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
$TestDirectory = (Resolve-Path -LiteralPath $TestDirectory).Path
$portable = Join-Path $TestDirectory 'Portable Revline'
Copy-Item -LiteralPath $Bundle -Destination $portable -Recurse
$portableExecutable = Join-Path $portable 'revline.exe'
# Launch outside the bundle directory to exercise startup from an unrelated working directory.
$process = Start-Process -FilePath $portableExecutable -WorkingDirectory $TestDirectory -PassThru
Assert-RevlineWindow -Process $process -Package 'Portable build' -ExpectedExecutable $portableExecutable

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
$programs = [Environment]::GetFolderPath([Environment+SpecialFolder]::Programs)
$shortcut = Join-Path $programs 'Revline\Revline.lnk'
if (-not (Test-Path -LiteralPath $shortcut -PathType Leaf)) {
    throw "Setup did not create the per-user Start menu shortcut at '$shortcut'."
}
$process = Start-Process -FilePath $shortcut -PassThru
Assert-RevlineWindow -Process $process -Package 'Start menu shortcut' `
    -ExpectedExecutable (Join-Path $installed 'revline.exe')
