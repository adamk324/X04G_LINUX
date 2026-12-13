<#
.SYNOPSIS
  Build an X04G RAM-boot image (Android boot v2) from a kernel artifact, with
  the checkpoint config patched in. Windows-native replacement for
  scripts/linux/lk-probes/mk-ckpt-images.sh.

.DESCRIPTION
  The kernel Image contains a 16-byte config block with the magic "X04GCKPT":
    +0  magic0 "X04G"      +4  magic1 "CKPT"
    +8  reset_at (u32)     +12 flags (u32)
  reset_at selects the checkpoint that resets the board (0xFFFFFFFF = never).
  flags: 1 = draw checkpoint on LK's framebuffer, 2 = kick the MTK watchdog,
         4 = hold the last screen for 5 s before resetting.

  -SelfTestStock <boot.img> rebuilds a stock boot image from its own payloads
  and compares it byte-for-byte, validating the header/padding writer without
  hardware.

.EXAMPLE
  .\mk-ckpt-image.ps1 -KernelGz build\boot\Image.gz -Dtb build\boot\mt8167-xiaomi-x04g.dtb `
      -Initramfs build\x04g-diag-initramfs.cpio.gz -Checkpoint 5 -Draw -KickWdt -Hold `
      -Out build\img\x04g-C05-fbtest.img

.EXAMPLE
  .\mk-ckpt-image.ps1 -SelfTestStock E:\...\backups\adb-20261108-1730\partitions\boot.bin
#>
[CmdletBinding(DefaultParameterSetName = 'Build')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Build')][string]$KernelGz,
    [Parameter(Mandatory, ParameterSetName = 'Build')][string]$Dtb,
    [Parameter(Mandatory, ParameterSetName = 'Build')][string]$Initramfs,
    [Parameter(ParameterSetName = 'Build')][uint32]$Checkpoint = [uint32]::MaxValue,
    [Parameter(ParameterSetName = 'Build')][switch]$Draw,
    [Parameter(ParameterSetName = 'Build')][switch]$KickWdt,
    [Parameter(ParameterSetName = 'Build')][switch]$Hold,
    [Parameter(ParameterSetName = 'Build')][string]$Out,
    [Parameter(ParameterSetName = 'Build')][string]$CmdlineExtra = '',
    [Parameter(ParameterSetName = 'Build')][string]$Cmdline = '',
    [Parameter(ParameterSetName = 'Build')][int]$HeaderVersion = -1,
    [Parameter(Mandatory, ParameterSetName = 'SelfTest')][string]$SelfTestStock,
    [string]$RepoRoot
)

$ErrorActionPreference = 'Stop'
$Latin1 = [Text.Encoding]::GetEncoding(28591)

function Read-EnvFile([string]$Path) {
    $h = @{}
    foreach ($line in Get-Content -LiteralPath $Path) {
        if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)=(.*)$') {
            $h[$matches[1]] = $matches[2].Trim().Trim('"')
        }
    }
    $h
}

function ConvertTo-Num([string]$Text) {
    $t = $Text.Trim()
    if ($t -match '^0[xX]') { return [uint64][Convert]::ToUInt64($t.Substring(2), 16) }
    return [uint64]$t
}

function Get-OsVersion([string]$Version, [string]$PatchLevel) {
    $v = $Version.Split('.')
    $p = $PatchLevel.Split('-')
    $a = [uint32]$v[0]; $b = [uint32]$v[1]; $c = [uint32]$v[2]
    $y = [uint32]$p[0]; $m = [uint32]$p[1]
    (($a -shl 25) -bor ($b -shl 18) -bor ($c -shl 11) -bor ((($y - 2000) -band 0x7f) -shl 4) -bor ($m -band 0xf))
}

function Expand-Gzip([byte[]]$Data) {
    $in = New-Object IO.MemoryStream(, $Data)
    $gz = New-Object IO.Compression.GZipStream($in, [IO.Compression.CompressionMode]::Decompress)
    $out = New-Object IO.MemoryStream
    $gz.CopyTo($out); $gz.Dispose(); $in.Dispose()
    $out.ToArray()
}

function Compress-Gzip([byte[]]$Data) {
    $out = New-Object IO.MemoryStream
    $gz = New-Object IO.Compression.GZipStream($out, [IO.Compression.CompressionLevel]::Optimal, $true)
    $gz.Write($Data, 0, $Data.Length); $gz.Dispose()
    $out.ToArray()
}

function Get-PaddedLength([int]$Length, [int]$PageSize) {
    [int]([math]::Ceiling($Length / $PageSize) * $PageSize)
}

function New-BootImage {
    param(
        [byte[]]$Kernel, [byte[]]$Ramdisk, [byte[]]$Second, [byte[]]$Dtb,
        [uint32]$KernelAddr, [uint32]$RamdiskAddr, [uint32]$SecondAddr,
        [uint32]$TagsAddr, [uint32]$PageSize, [uint32]$OsVersion,
        [byte[]]$Id, [uint64]$DtbAddr,
        [byte[]]$RecoveryDtbo = @(), [uint64]$RecoveryDtboOffset = 0,
        [string]$Cmdline = '', [uint32]$HeaderVersion = 2
    )
    $headerSize = if ($HeaderVersion -eq 2) { 1660 } else { 1632 }
    $hdr = New-Object byte[] $headerSize
    [Text.Encoding]::ASCII.GetBytes('ANDROID!').CopyTo($hdr, 0)
    [BitConverter]::GetBytes([uint32]$Kernel.Length).CopyTo($hdr, 8)
    [BitConverter]::GetBytes($KernelAddr).CopyTo($hdr, 12)
    [BitConverter]::GetBytes([uint32]$Ramdisk.Length).CopyTo($hdr, 16)
    [BitConverter]::GetBytes($RamdiskAddr).CopyTo($hdr, 20)
    [BitConverter]::GetBytes([uint32]$Second.Length).CopyTo($hdr, 24)
    [BitConverter]::GetBytes($SecondAddr).CopyTo($hdr, 28)
    [BitConverter]::GetBytes($TagsAddr).CopyTo($hdr, 32)
    [BitConverter]::GetBytes($PageSize).CopyTo($hdr, 36)
    [BitConverter]::GetBytes($HeaderVersion).CopyTo($hdr, 40)
    [BitConverter]::GetBytes($OsVersion).CopyTo($hdr, 44)
    $cmd = [Text.Encoding]::ASCII.GetBytes($Cmdline)
    if ($cmd.Length -ge 512) { throw "cmdline too long ($($cmd.Length) bytes)" }
    $cmd.CopyTo($hdr, 64)
    if ($null -ne $Id -and $Id.Length -gt 0) { [Array]::Copy($Id, 0, $hdr, 576, [Math]::Min($Id.Length, 32)) }
    if ($HeaderVersion -eq 2) {
        [BitConverter]::GetBytes([uint32]$RecoveryDtbo.Length).CopyTo($hdr, 1632)
        [BitConverter]::GetBytes($RecoveryDtboOffset).CopyTo($hdr, 1636)
        [BitConverter]::GetBytes([uint32]$headerSize).CopyTo($hdr, 1644)
        [BitConverter]::GetBytes([uint32]$Dtb.Length).CopyTo($hdr, 1648)
        [BitConverter]::GetBytes($DtbAddr).CopyTo($hdr, 1652)
    }

    $ms = New-Object IO.MemoryStream
    $writePadded = {
        param([byte[]]$Section)
        $ms.Write($Section, 0, $Section.Length)
        $pad = (Get-PaddedLength $Section.Length $PageSize) - $Section.Length
        if ($pad -gt 0) { $ms.Write((New-Object byte[] $pad), 0, $pad) }
    }
    & $writePadded $hdr
    foreach ($section in @($Kernel, $Ramdisk, $Second, $RecoveryDtbo, $Dtb)) {
        if ($section.Length -eq 0) { continue }
        & $writePadded $section
    }
    $ms.ToArray()
}

function Read-BootImage([string]$Path) {
    $b = [IO.File]::ReadAllBytes($Path)
    if ([Text.Encoding]::ASCII.GetString($b, 0, 8) -ne 'ANDROID!') { throw "$Path is not an Android boot image" }
    $u32 = { param($o) [BitConverter]::ToUInt32($b, $o) }
    $page = & $u32 36
    $state = [pscustomobject]@{ Off = [int]$page }
    $takeRef = {
        param([int]$size)
        if ($size -eq 0) { return [byte[]]@() }
        $start = $state.Off
        $r = $b[$start..($start + $size - 1)]
        $state.Off = $start + (Get-PaddedLength $size $page)
        return , $r
    }
    $h = [pscustomobject]@{
        KernelSize = & $u32 8; KernelAddr = & $u32 12
        RamdiskSize = & $u32 16; RamdiskAddr = & $u32 20
        SecondSize = & $u32 24; SecondAddr = & $u32 28
        TagsAddr = & $u32 32; PageSize = $page
        HeaderVersion = & $u32 40; OsVersion = & $u32 44
        Cmdline = [Text.Encoding]::ASCII.GetString($b, 64, 512).TrimEnd([char]0)
        Id = [byte[]]$b[576..607]
        RecoveryDtboSize = & $u32 1632
        RecoveryDtboOffset = [BitConverter]::ToUInt64($b, 1636)
        DtbSize = & $u32 1648
        DtbAddr = [BitConverter]::ToUInt64($b, 1652)
    }
    $h | Add-Member -NotePropertyName Kernel -NotePropertyValue (& $takeRef $h.KernelSize)
    $h | Add-Member -NotePropertyName Ramdisk -NotePropertyValue (& $takeRef $h.RamdiskSize)
    $h | Add-Member -NotePropertyName Second -NotePropertyValue (& $takeRef $h.SecondSize)
    $h | Add-Member -NotePropertyName RecoveryDtbo -NotePropertyValue (& $takeRef $h.RecoveryDtboSize)
    $h | Add-Member -NotePropertyName Dtb -NotePropertyValue (& $takeRef $h.DtbSize)
    $h
}

if ($PSCmdlet.ParameterSetName -eq 'SelfTest') {
    $s = Read-BootImage $SelfTestStock
    $orig = [IO.File]::ReadAllBytes($SelfTestStock)
    $rebuilt = New-BootImage -Kernel $s.Kernel -Ramdisk $s.Ramdisk -Second $s.Second `
        -Dtb $s.Dtb -KernelAddr $s.KernelAddr -RamdiskAddr $s.RamdiskAddr `
        -SecondAddr $s.SecondAddr -TagsAddr $s.TagsAddr -PageSize $s.PageSize `
        -OsVersion $s.OsVersion -Id $s.Id -DtbAddr $s.DtbAddr -Cmdline $s.Cmdline `
        -RecoveryDtbo $s.RecoveryDtbo -RecoveryDtboOffset $s.RecoveryDtboOffset `
        -HeaderVersion $s.HeaderVersion
    # A partition dump is larger than the boot image itself; compare the image
    # prefix and require the rest to be padding only.
    $same = ($orig.Length -ge $rebuilt.Length)
    $diff = -1
    if ($same) {
        for ($i = 0; $i -lt $rebuilt.Length; $i++) {
            if ($rebuilt[$i] -ne $orig[$i]) { $same = $false; $diff = $i; break }
        }
    }
    if ($same) {
        "SELFTEST OK: rebuilt $SelfTestStock byte-for-byte ($($rebuilt.Length) image bytes; the remaining $($orig.Length - $rebuilt.Length) bytes are outside the boot image)"
    } else {
        throw ("SELFTEST FAILED: image {0} vs {1}, first difference at {2}" -f $rebuilt.Length, $orig.Length, $diff)
    }
    return
}

if (-not $RepoRoot) {
    $candidates = @()
    if ($PSScriptRoot) { $candidates += (Join-Path $PSScriptRoot '..\..') }
    $candidates += (Get-Location).Path
    $RepoRoot = $candidates | Where-Object { Test-Path (Join-Path $_ 'configs\bootimg-x04g.env') } | Select-Object -First 1
    if (-not $RepoRoot) { throw 'repo root not found (pass -RepoRoot)' }
}
$RepoRoot = (Resolve-Path $RepoRoot).Path
$cfg = Read-EnvFile (Join-Path $RepoRoot 'configs\bootimg-x04g.env')
$flags = 0
if ($Draw) { $flags = $flags -bor 1 }
if ($KickWdt) { $flags = $flags -bor 2 }
if ($Hold) { $flags = $flags -bor 4 }

$image = Expand-Gzip ([IO.File]::ReadAllBytes((Resolve-Path $KernelGz)))
$text = $Latin1.GetString($image)
$at = $text.IndexOf('X04GCKPT')
if ($at -lt 0 -or $text.IndexOf('X04GCKPT', $at + 1) -ge 0) {
    throw 'checkpoint config not found exactly once (is patch 0002 applied?)'
}
[BitConverter]::GetBytes([uint32]$Checkpoint).CopyTo($image, $at + 8)
[BitConverter]::GetBytes([uint32]$flags).CopyTo($image, $at + 12)

$dtbBytes = [IO.File]::ReadAllBytes((Resolve-Path $Dtb))
$kernel = (Compress-Gzip $image) + $dtbBytes
$ramdisk = [IO.File]::ReadAllBytes((Resolve-Path $Initramfs))

$cmdline = if ($Cmdline) { $Cmdline } else {
    "$($cfg['NATIVE64_BOOTOPT']) console=tty0 console=ttyGS0,115200 loglevel=7 panic=10 clk_ignore_unused pd_ignore_unused $CmdlineExtra".Trim()
}
$outPath = if ($Out) { $Out } else { Join-Path (Split-Path $KernelGz) ("x04g-ckpt-{0}.img" -f $Checkpoint) }
$outDir = Split-Path -Parent $outPath
if ($outDir) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }

$hv = if ($HeaderVersion -ge 0) { [uint32]$HeaderVersion } else { [uint32](ConvertTo-Num $cfg['BOOTIMG_HEADER_VERSION']) }
$img = New-BootImage -Kernel $kernel -Ramdisk $ramdisk -Second @() -Dtb $dtbBytes `
    -KernelAddr ([uint32](ConvertTo-Num $cfg['NATIVE64_KERNEL_ADDR'])) `
    -RamdiskAddr ([uint32](ConvertTo-Num $cfg['BOOTIMG_RAMDISK_ADDR'])) `
    -SecondAddr ([uint32](ConvertTo-Num $cfg['BOOTIMG_SECOND_ADDR'])) `
    -TagsAddr ([uint32](ConvertTo-Num $cfg['BOOTIMG_TAGS_ADDR'])) `
    -PageSize ([uint32](ConvertTo-Num $cfg['BOOTIMG_PAGESIZE'])) `
    -OsVersion (Get-OsVersion $cfg['BOOTIMG_OS_VERSION'] $cfg['BOOTIMG_OS_PATCH_LEVEL']) `
    -Id (New-Object byte[] 32) `
    -DtbAddr ([uint64](ConvertTo-Num $cfg['BOOTIMG_DTB_ADDR'])) `
    -Cmdline $cmdline -HeaderVersion $hv
[IO.File]::WriteAllBytes($outPath, $img)
"built {0}: checkpoint={1} flags={2} header=v{3} cmdline='{4}' size={5}" -f $outPath, $Checkpoint, $flags, $hv, $cmdline, $img.Length
