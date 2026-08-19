<#
.SYNOPSIS
    WSL Docker Dynamic IP Synchronization and Port Proxy Service.
.DESCRIPTION
    Starts the Docker systemd service in the selected WSL distribution, reads
    its current IPv4 address, and updates the localhost-only Windows Netsh
    PortProxy mapping for TCP port 2375.
#>

# Parametrize distro name (default: Debian)
param (
    [string]$Distro = "Debian"
)

$ErrorActionPreference = "Stop"

try {
    if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
        throw "wsl.exe was not found in PATH. Install or update WSL first."
    }

    # Start the distribution and Docker before reading its address.
    & wsl.exe -d $Distro -u root systemctl start docker
    if ($LASTEXITCODE -ne 0) {
        throw "Could not start Docker in WSL distribution '$Distro'."
    }

    # Allow the virtual network interface to finish initializing.
    Start-Sleep -Seconds 2

    $rawIp = (& wsl.exe -d $Distro hostname -I).Trim()
    if ($LASTEXITCODE -ne 0) {
        throw "Could not query the IP address of WSL distribution '$Distro'."
    }

    $wslIp = ($rawIp -split '\s+')[0]
    $parsedIp = $null

    if ([string]::IsNullOrWhiteSpace($wslIp) -or
        -not [System.Net.IPAddress]::TryParse($wslIp, [ref]$parsedIp) -or
        $parsedIp.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) {
        throw "Could not resolve a valid IPv4 address for WSL distribution '$Distro'."
    }

    # Replace the stale rule. The listen address intentionally remains loopback.
    & netsh.exe interface portproxy delete v4tov4 listenport=2375 listenaddress=127.0.0.1 2>$null
    & netsh.exe interface portproxy add v4tov4 listenport=2375 listenaddress=127.0.0.1 connectport=2375 connectaddress=$wslIp protocol=tcp
    if ($LASTEXITCODE -ne 0) {
        throw "Could not create the Windows portproxy rule. Run this script elevated."
    }

    Write-Output "[SUCCESS] Docker endpoint bound: 127.0.0.1:2375 -> ${wslIp}:2375"
} catch {
    Write-Error "[FATAL] Failed to synchronize WSL Docker daemon: $($_.Exception.Message)"
    exit 1
}