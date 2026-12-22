<#
.SYNOPSIS
    One-click Vanitas Kernel build runner on Windows (supports WSL2 or Docker with Linux ext4 volume).
.EXAMPLE
    .\scripts\run-build.ps1
    .\scripts\run-build.ps1 -Backend Docker
    .\scripts\run-build.ps1 -KernelRef latest -SukiSuRef latest -SusfsEnableLog
#>
param(
    [ValidateSet("WSL", "Docker")]
    [string]$Backend = "WSL",
    [string]$WslDistro = "openSUSE-Tumbleweed",
    [string]$KernelRef = "pinned",
    [string]$SukiSuRef = "pinned",
    [string]$LocalVersion = "-Vanitas",
    [switch]$SusfsEnableLog,
    [switch]$KsuDebug,
    [switch]$CleanReset = $true
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$ResetFlag = if ($CleanReset) { "1" } else { "0" }
$SusfsLogFlag = if ($SusfsEnableLog) { "true" } else { "false" }
$KsuDebugFlag = if ($KsuDebug) { "true" } else { "false" }

if ($Backend -eq "WSL") {
    $WslProjectPath = ($ProjectRoot -replace '^([A-Za-z]):', { "/mnt/$($_.Groups[1].Value.ToLower())" }) -replace '\\', '/'
    Write-Host "[*] Running build inside WSL2 ($WslDistro) -> $WslProjectPath/scripts/build.sh" -ForegroundColor Cyan
    $cmd = "CLEAN_RESET='$ResetFlag' KERNEL_REF='$KernelRef' SUKISU_REF='$SukiSuRef' KERNEL_LOCALVERSION='$LocalVersion' SUSFS_ENABLE_LOG='$SusfsLogFlag' KSU_DEBUG='$KsuDebugFlag' bash '$WslProjectPath/scripts/build.sh'"
    wsl -d $WslDistro -- bash -lc $cmd
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} else {
    Write-Host "[*] Building Docker image vanitas-kernel-builder..." -ForegroundColor Cyan
    docker build -t vanitas-kernel-builder "$ProjectRoot\docker"
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    Write-Host "[*] Running kernel build inside Docker (Linux ext4 named volume vanitas-kernel-work)..." -ForegroundColor Cyan
    docker run --rm -it `
        -v "${ProjectRoot}:/project" `
        -v "vanitas-kernel-work:/work" `
        -e WORK_DIR=/work `
        -e TOOLS_DIR=/opt/tools `
        -e DELIVER_DIR=/project/out `
        -e CLEAN_RESET=$ResetFlag `
        -e KERNEL_REF=$KernelRef `
        -e SUKISU_REF=$SukiSuRef `
        -e KERNEL_LOCALVERSION=$LocalVersion `
        -e SUSFS_ENABLE_LOG=$SusfsLogFlag `
        -e KSU_DEBUG=$KsuDebugFlag `
        vanitas-kernel-builder `
        bash -lc "bash /project/scripts/build.sh"
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

Write-Host "`n[+] Build completed! Deliverables:" -ForegroundColor Green
Get-ChildItem "$ProjectRoot\out" | Where-Object { $_.Name -ne "build-info.env" } | Format-Table Name, Length, LastWriteTime
