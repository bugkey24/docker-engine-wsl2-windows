<#
.SYNOPSIS
    Automated Task Scheduler Installer for WSL Docker Engine Sync.
.DESCRIPTION
    Registers wsl-docker-sync.ps1 to run silently with highest privileges at
    user logon. The task updates the localhost-only portproxy after WSL starts.
#>

$ErrorActionPreference = "Stop"

# Require Administrator privileges
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Warning "This script requires Administrator privileges. Please run PowerShell as Administrator."
    Exit 1
}

$ScriptDir = $PSScriptRoot
$SyncScript = Join-Path $ScriptDir "wsl-docker-sync.ps1"

if (-not (Test-Path $SyncScript)) {
    Write-Error "Target script wsl-docker-sync.ps1 not found in: $ScriptDir"
    Exit 1
}

# Define scheduled task properties
$TaskName = "WSL-Docker-AutoSync"
$Action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$SyncScript`""
$Trigger = New-ScheduledTaskTrigger -AtLogOn
$Principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Highest
$Settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries

# Register or overwrite task
Register-ScheduledTask -TaskName $TaskName -Action $Action -Trigger $Trigger -Principal $Principal -Settings $Settings -Force

Write-Host "=====================================================" -ForegroundColor Green
Write-Host " [SUCCESS] Scheduled Task '$TaskName' Registered!" -ForegroundColor Green
Write-Host " Port 2375 proxy will now sync automatically on boot." -ForegroundColor Green
Write-Host " The Docker TCP listener is unauthenticated; use this only on a trusted machine." -ForegroundColor Yellow
Write-Host "=====================================================" -ForegroundColor Green