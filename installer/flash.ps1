# Safe installer: Nothing Phone (3a) SukiSU + SUSFS kernel.
# 1) detects the firmware over adb and picks the matching boot image,
# 2) boots it ONCE without writing anything (fastboot boot),
# 3) flashes it only if Android fully booted on it with all modules loaded.
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot

function Fail([string]$msg) {
    Write-Host ""
    Write-Host "ERROR: $msg" -ForegroundColor Red
    exit 1
}

function Find-Tool([string]$name) {
    $local = Join-Path $PSScriptRoot "$name.exe"
    if (Test-Path -LiteralPath $local) { return $local }
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($null -ne $cmd) { return $cmd.Source }
    Fail "$name.exe not found. Put Android platform-tools (adb.exe, fastboot.exe) next to this script or in PATH."
}

function Invoke-Tool([string]$exe, [string[]]$argList) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = ($argList | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $out = $p.StandardOutput.ReadToEnd()
    $p.WaitForExit()
    return [pscustomobject]@{ Code = $p.ExitCode; Out = ($out + $errTask.Result) }
}

$adb = Find-Tool 'adb'
$fastboot = Find-Tool 'fastboot'
function Adb([string[]]$a) { (Invoke-Tool $adb $a).Out.Trim() }
function Fb([string[]]$a) { Invoke-Tool $fastboot $a }
function Get-FbVar([string]$name) {
    $o = (Fb @('getvar', $name)).Out
    if ($o -match "(?m)^${name}:\s*(\S+)") { return $Matches[1] }
    return ''
}

function Wait-Adb([int]$seconds) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) {
        if ((Adb @('get-state')) -eq 'device') { return $true }
        Start-Sleep -Seconds 2
    }
    return $false
}
function Wait-Booted([int]$seconds) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) {
        if ((Adb @('shell', 'getprop', 'sys.boot_completed')) -eq '1') { return $true }
        Start-Sleep -Seconds 3
    }
    return $false
}
function Wait-Fastboot([int]$seconds) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) {
        if ((Fb @('devices')).Out -match '\sfastboot') { return $true }
        Start-Sleep -Seconds 2
    }
    return $false
}

Write-Host "== Nothing Phone (3a) SukiSU + SUSFS safe installer =="
Write-Host "Connect the phone with USB debugging enabled and Android fully booted."

$devices = @((Adb @('devices')) -split "`n" | Where-Object { $_ -match "`tdevice\s*$" })
if ($devices.Count -ne 1) { Fail "Expected exactly one authorized adb device, found $($devices.Count)." }

$product = Adb @('shell', 'getprop', 'ro.product.device')
if ($product -ne 'Asteroids') { Fail "This is not a Nothing Phone (3a) (ro.product.device=$product)." }
$fw = Adb @('shell', 'getprop', 'ro.build.display.id')
$img = "boot-A059-$fw-SukiSU-SUSFS.img"
Write-Host "Firmware: $fw"
if (-not (Test-Path -LiteralPath $img)) {
    $have = (Get-ChildItem -Filter 'boot-A059-*-SukiSU-SUSFS.img' | ForEach-Object { $_.Name }) -join ', '
    Fail "No image for firmware $fw in this folder. Download $img from the release page. Images here: $have"
}

if (Test-Path -LiteralPath 'SHA256SUMS') {
    $line = Get-Content -LiteralPath 'SHA256SUMS' | Where-Object { $_ -match [regex]::Escape($img) + '$' } | Select-Object -First 1
    if (-not $line) { Fail "$img is not listed in SHA256SUMS." }
    $want = ($line -split '\s+')[0].ToLower()
    $got = (Get-FileHash -Algorithm SHA256 -LiteralPath $img).Hash.ToLower()
    if ($want -ne $got) { Fail "$img is corrupted (SHA-256 mismatch). Download it again." }
    Write-Host "Checksum OK."
} else {
    Fail "SHA256SUMS not found next to the image."
}

$oldMods = @((Adb @('shell', 'cat', '/proc/modules')) -split "`n" | Where-Object { $_.Trim() }).Count
Write-Host "Modules loaded on the current kernel: $oldMods"

Write-Host ""
Write-Host "Step 1/2: TEST boot (nothing is written to the phone)..."
Adb @('reboot', 'bootloader') | Out-Null
if (-not (Wait-Fastboot 90)) { Fail "Phone did not enter fastboot mode. Check the fastboot USB driver." }
if ((Get-FbVar 'unlocked') -ne 'yes') { Fail "Bootloader is locked. Unlock it first."; }
$slot = Get-FbVar 'current-slot'
if ($slot -notin @('a', 'b')) { Fail "Could not read the active slot." }
$r = Fb @('boot', $img)
if ($r.Code -ne 0) {
    Fb @('reboot') | Out-Null
    Fail "fastboot boot failed. Nothing was written; the phone reboots to its current kernel.`n$($r.Out)"
}

$ok = (Wait-Adb 300) -and (Wait-Booted 300)
$problem = ''
if (-not $ok) {
    $problem = 'Android did not finish booting on the new kernel.'
} else {
    Start-Sleep -Seconds 10
    $klog = Adb @('logcat', '-b', 'kernel', '-d')
    $newMods = @((Adb @('shell', 'cat', '/proc/modules')) -split "`n" | Where-Object { $_.Trim() }).Count
    if ($klog -notmatch 'susfs is initialized') { $problem = 'The test boot did not run the SukiSU/SUSFS kernel.' }
    elseif ($klog -match 'exports protected symbol|disagrees about version') { $problem = 'Some stock modules were rejected by the new kernel.' }
    elseif ($newMods -lt $oldMods) { $problem = "Only $newMods modules loaded (current kernel: $oldMods)." }
    else { Write-Host "Test boot OK: Android booted, $newMods modules loaded, SukiSU + SUSFS running." -ForegroundColor Green }
}
if ($problem) {
    Adb @('reboot') | Out-Null
    Fail "$problem`nNOTHING WAS WRITTEN. After this reboot the phone starts its old kernel. If it is stuck, hold Power+Vol Down to restart it."
}

Write-Host ""
$answer = Read-Host "Step 2/2: flash it permanently to boot_$slot? Type YES"
if ($answer -ne 'YES') {
    Adb @('reboot') | Out-Null
    Write-Host "Cancelled. Nothing was written; the phone reboots to its old kernel."
    exit 0
}
Adb @('reboot', 'bootloader') | Out-Null
if (-not (Wait-Fastboot 90)) { Fail "Phone did not enter fastboot mode. Nothing was written." }
$r = Fb @('flash', "boot_$slot", $img)
if ($r.Code -ne 0) { Fail "Flash failed:`n$($r.Out)" }
Fb @('reboot') | Out-Null
if ((Wait-Adb 300) -and (Wait-Booted 300)) {
    Write-Host "DONE. Kernel installed to boot_$slot. Install the SukiSU Nova manager app." -ForegroundColor Green
} else {
    Write-Host "Flashed, but Android has not reported boot completion yet. To roll back, flash the stock boot.img of $fw to boot_$slot." -ForegroundColor Yellow
}
