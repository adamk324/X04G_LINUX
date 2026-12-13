<#
.SYNOPSIS
  Adaptive checkpoint bisection on the X04G: find the exact hanging initcall
  with the fewest RAM boots, unattended.

.DESCRIPTION
  Uses reset_at checkpoint images (patches/kernel/0002). A reached checkpoint
  resets the board in a few seconds; a not-reached one hits LK's ~62 s watchdog.
  Invariant: Lo is reached, Hi is not; the hanging initcall is Lo at the end.

  Requires the clock in fastboot (or Android with authorized ADB so the script
  can reboot it). Nothing is written to the device: fastboot boot only.

.EXAMPLE
  .\x04g-bisect.ps1 -BootDir artifacts-min -Level 6
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BootDir,       # has boot\Image.gz, boot\*.dtb, x04g-diag-initramfs.cpio.gz
    [Parameter(Mandatory)][int]$Level,
    [string]$MapJson,
    [string]$PlatformTools = 'F:\platform-tools-latest-windows\platform-tools',
    [string]$WorkDir = (Join-Path (Get-Location) 'build\hw'),
    [int]$Timeout = 100,
    [string]$LogDir = (Join-Path (Get-Location) 'logs')
)
$ErrorActionPreference = 'Stop'
$here = if ($PSScriptRoot) { $PSScriptRoot }
        elseif ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path }
        else { (Get-Location).Path }
$gen = Join-Path $here 'mk-ckpt-image.ps1'
$fastboot = Join-Path $PlatformTools 'fastboot.exe'
$adb = Join-Path $PlatformTools 'adb.exe'
$imageGz = Join-Path $BootDir 'boot\Image.gz'
$dtb = (Get-ChildItem (Join-Path $BootDir 'boot\*.dtb') | Select-Object -First 1).FullName
$initrd = Join-Path $BootDir 'x04g-diag-initramfs.cpio.gz'
if (-not $MapJson) { $MapJson = Join-Path $BootDir 'initcall-map.json' }
New-Item -ItemType Directory -Force -Path $WorkDir, $LogDir | Out-Null
$csv = Join-Path $LogDir ("bisect-L{0}-{1}.csv" -f $Level, (Get-Date -Format 'yyyyMMdd-HHmmss'))
"checkpoint,index,reset_s,reached" | Set-Content $csv

function Invoke-Fastboot {
    param([string[]]$Arguments, [int]$TimeoutSec = 30)
    $argLine = ($Arguments | ForEach-Object { if ($_ -match '\s') { '"{0}"' -f $_ } else { $_ } }) -join ' '
    $psi = New-Object Diagnostics.ProcessStartInfo $fastboot, $argLine
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutSec * 1000)) { try { $p.Kill() } catch {} ; return [pscustomobject]@{ Timeout = $true; Output = '' } }
    [pscustomobject]@{ Timeout = $false; Output = ($o.Result + $e.Result) }
}

function Test-Adb {
    $out = & $adb devices 2>$null
    [bool]($out -match "`tdevice$")
}

function Wait-Fastboot([int]$Seconds = 150) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $Seconds) {
        if (Test-Adb) {
            Write-Host '   clock is in Android/adb -> reboot bootloader'
            & $adb reboot bootloader 2>$null | Out-Null
            Start-Sleep -Seconds 5
            continue
        }
        $r = Invoke-Fastboot -Arguments @('devices') -TimeoutSec 3
        if (-not $r.Timeout -and $r.Output -match 'fastboot') { return $true }
        Start-Sleep -Milliseconds 500
    }
    $false
}

function Test-Preloader {
    [bool](Get-CimInstance Win32_PnPEntity -Filter "PNPDeviceID LIKE 'USB%'" -ErrorAction SilentlyContinue |
        Where-Object { $_.PNPDeviceID -match 'VID_0E8D&PID_2000' })
}

function Invoke-Checkpoint([uint32]$Checkpoint) {
    $img = Join-Path $WorkDir ("x04g-bisect-{0}.img" -f $Checkpoint)
    & powershell -ExecutionPolicy Bypass -File $gen -KernelGz $imageGz -Dtb $dtb -Initramfs $initrd `
        -Checkpoint $Checkpoint -KickWdt -Out $img | Out-Host
    if (-not (Wait-Fastboot)) { throw 'clock not in fastboot' }
    $r = Invoke-Fastboot -Arguments @('boot', $img) -TimeoutSec 90
    $ok = $r.Output -match 'Booting\s+OKAY'
    if (-not $ok) { throw ("fastboot boot failed: " + $r.Output.Trim()) }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $Timeout) {
        if (Test-Preloader) { return [math]::Round($sw.Elapsed.TotalSeconds, 1) }
        Start-Sleep -Milliseconds 250
    }
    $null
}

$map = Get-Content $MapJson -Raw | ConvertFrom-Json
$count = $map."$Level".Count
Write-Host "level $Level has $count initcalls"

$startCp = [uint32](16 + $Level)
$r = Invoke-Checkpoint $startCp
if ($null -eq $r -or $r -ge 15) { throw "level $Level start (C$startCp) not reached (reset $r s) - hang is earlier; bisect the stage checkpoints" }
Write-Host "C$startCp reached in $r s"

$nextCp = [uint32](16 + $Level + 1)
if ($Level -lt 7) {
    $r = Invoke-Checkpoint $nextCp
    if ($null -ne $r -and $r -lt 15) { throw "next level (C$nextCp) reached - hang is later, not in level $Level" }
    Write-Host "C$nextCp not reached (reset $r s) - hang is inside level $Level"
}

$r = Invoke-Checkpoint ([uint32](10000 * $Level))
if ($null -eq $r -or $r -ge 15) { throw "first initcall checkpoint (10000*$Level) not reached - hang is in level setup/parse_args, not in an initcall" }
Write-Host "first initcall checkpoint reached in $r s"

$lo = 0; $hi = $count
while ($hi - $lo -gt 1) {
    $mid = [int](($lo + $hi) / 2)
    $cp = [uint32](10000 * $Level + $mid)
    Write-Host "== bisect [$lo,$hi): testing checkpoint $cp (index $mid)"
    $r = Invoke-Checkpoint $cp
    $reached = ($null -ne $r -and $r -lt 15)
    "$cp,$mid,$r,$reached" | Add-Content $csv
    if ($reached) { $lo = $mid } else { $hi = $mid }
    Write-Host ("   reset {0} s -> {1}" -f $r, $(if ($reached) { 'reached' } else { 'not reached' }))
}

$name = $map."$Level"[$lo]
Write-Host ''
Write-Host ("HANGING INITCALL: level {0} index {1}: {2}" -f $Level, $lo, $name) -ForegroundColor Green
Write-Host ("checkpoint {0} is reached, {1} is not" -f (10000 * $Level + $lo), (10000 * $Level + $lo + 1))
Write-Host "log: $csv"
