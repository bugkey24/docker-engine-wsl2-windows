# Headless Docker Engine on WSL 2 for Windows

This guide installs Docker Engine in a Debian WSL 2 distribution and uses the Windows Docker CLI through a localhost-only TCP proxy. It is intended for trusted development machines.

Repository: [HTTPS](https://github.com/bugkey24/docker-engine-wsl2-windows) | [SSH](git@github.com:bugkey24/docker-engine-wsl2-windows.git)

Clone the repository from PowerShell before running its scripts:

```powershell
git clone https://github.com/bugkey24/docker-engine-wsl2-windows.git
Set-Location .\docker-engine-wsl2-windows
# Or use SSH if an SSH key is configured:
# git clone git@github.com:bugkey24/docker-engine-wsl2-windows.git
```

## Contents

- [Prerequisites and installation](#prerequisites-and-installation)
- [How the pieces fit](#how-the-pieces-fit)
- [Configure WSL and systemd](#configure-wsl-and-systemd)
- [Install Docker Engine](#install-docker-engine)
- [Configure the Windows client](#configure-the-windows-client)
- [Enable automatic synchronization](#enable-automatic-synchronization)
- [Resource configuration](#resource-configuration)
- [Verification](#verification)
- [Troubleshooting](#troubleshooting)
- [Security and production use](#security-and-production-use)

## Prerequisites and installation

- Windows 10 version 2004 (build 19041) or later, or Windows 11.
- Hardware virtualization enabled in firmware.
- Administrator access for WSL installation, Task Scheduler, and `netsh`.
- A Debian distribution installed as WSL 2.
- The Windows Docker CLI and Docker Compose plugin available on `PATH`.
- PowerShell 5.1 or later.

From elevated PowerShell, update WSL and install Debian. If Debian is already installed, the install command is harmless only when the distribution is not present, so check first with `wsl --list --verbose`.

```powershell
wsl --update
wsl --set-default-version 2
wsl --list --online
wsl --install --distribution Debian
wsl --set-version Debian 2
wsl --list --verbose
```

Install the Windows CLI from a trusted package source or Docker's official CLI binaries. Docker Desktop is not required. Confirm the client is available before continuing:

```powershell
docker --version
docker compose version
```

## How the pieces fit

The Windows client sends Docker API requests to loopback. The synchronization script starts Docker in WSL, discovers the current WSL IPv4 address, and replaces the stale portproxy destination.

```mermaid
sequenceDiagram
    participant C as Windows Docker CLI
    participant P as 127.0.0.1:2375 portproxy
    participant W as Debian WSL 2
    participant D as dockerd
    C->>P: Docker API request
    P->>W: Forward to current WSL IPv4:2375
    W->>D: TCP request
    D-->>C: API response through proxy
```

The daemon exposes both the normal Unix socket and an unauthenticated TCP listener so the Windows client can connect. The TCP listener must not be reachable from an untrusted network.

## Configure WSL and systemd

Open Debian:

```powershell
wsl --distribution Debian
```

Check the WSL version and install systemd packages if needed:

```bash
wsl.exe --version
sudo apt-get update
sudo apt-get install -y systemd systemd-sysv
```

Inside Debian, create or update `/etc/wsl.conf`:

```bash
sudo tee /etc/wsl.conf >/dev/null <<'EOF'
[boot]
systemd=true
EOF
exit
```

Restart WSL from elevated PowerShell. This stops every running WSL distribution:

```powershell
wsl --shutdown
wsl --distribution Debian
systemctl is-system-running
```

A degraded result during early startup can be normal; confirm systemd is PID 1 with `ps -p 1 -o comm=` if necessary.

## Install Docker Engine

Inside Debian, remove conflicting unofficial packages if they exist, then configure Docker's official repository. The deb822 source format follows Docker's current Debian instructions.

```bash
sudo apt-get remove -y docker.io docker-compose docker-doc docker-buildx podman-docker containerd runc || true
sudo apt-get update
sudo apt-get install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
sudo tee /etc/apt/sources.list.d/docker.sources >/dev/null <<EOF
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: $(. /etc/os-release && echo "$VERSION_CODENAME")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

Allow the Linux user to use the Unix socket. Group membership takes effect in a new login session:

```bash
sudo usermod -aG docker "$USER"
```

Create the systemd drop-in that adds the development-only TCP listener:

```bash
sudo mkdir -p /etc/systemd/system/docker.service.d
sudo tee /etc/systemd/system/docker.service.d/override.conf >/dev/null <<'EOF'
[Service]
ExecStart=
ExecStart=/usr/bin/dockerd -H fd:// -H tcp://0.0.0.0:2375
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now docker
sudo systemctl restart docker
sudo systemctl is-active docker
sudo ss -ltnp | grep ':2375'
```

The `0.0.0.0` listener is required because the Windows proxy connects to the WSL virtual adapter. It is not a security control; the listener has no authentication. Keep the WSL firewall and Windows host trusted, and do not publish the proxy beyond `127.0.0.1`.

Start a new Debian session after changing group membership, then test the local Linux socket:

```bash
exit
wsl --distribution Debian
id -nG
docker run --rm hello-world
```

## Configure the Windows client

Set the user-level Docker endpoint in PowerShell. Open a new terminal after changing the persistent variable:

```powershell
[Environment]::SetEnvironmentVariable('DOCKER_HOST', 'tcp://127.0.0.1:2375', 'User')
$env:DOCKER_HOST = 'tcp://127.0.0.1:2375'
```

Run the initial proxy synchronization from an elevated PowerShell in the repository root:

```powershell
.\scripts\wsl-docker-sync.ps1
netsh interface portproxy show all
docker version
```

The proxy listens on loopback, so a local firewall allow rule is not required for normal local use. Do not replace `127.0.0.1` with `0.0.0.0`.

## Enable automatic synchronization

The repository script registers a Task Scheduler task named `WSL-Docker-AutoSync`. The task runs at interactive logon with highest privileges because `netsh interface portproxy` changes require elevation.

From elevated PowerShell in the repository root:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\register-task.ps1
Get-ScheduledTask -TaskName WSL-Docker-AutoSync
Start-ScheduledTask -TaskName WSL-Docker-AutoSync
```

The task calls [wsl-docker-sync.ps1](../../scripts/wsl-docker-sync.ps1). To test a different distribution manually:

```powershell
.\scripts\wsl-docker-sync.ps1 -Distro Ubuntu
```

`register-task.ps1` is configured for `Debian` by default. Change the task action or the script parameter before using another distribution permanently.

### Script concepts

- `register-task.ps1` validates elevation and the adjacent script path, then creates or replaces the logon task.
- `wsl-docker-sync.ps1` starts `docker`, waits for networking, validates the first WSL IPv4 address, deletes the old v4-to-v4 rule, and adds the new rule.
- Both scripts return a nonzero exit code when a required command fails.
- The scripts do not install WSL, Docker, or the Windows CLI; those are deliberate prerequisites.

## Resource configuration

Global WSL 2 settings belong in `%UserProfile%\.wslconfig`, not `/etc/wsl.conf`. Use conservative values appropriate for the host; `swap=0` can cause memory pressure and is not universally recommended.

```ini
[wsl2]
memory=4GB
processors=2
swap=4GB
localhostForwarding=true

[experimental]
autoMemoryReclaim=gradual
```

`autoMemoryReclaim` is experimental and may not be available on every WSL version. Remove that entry if WSL reports an unknown key. After changing `.wslconfig`, apply it with:

```powershell
wsl --shutdown
```

## Verification

Use a new PowerShell session:

```powershell
$env:DOCKER_HOST
docker version
docker info
docker run --rm hello-world
netsh interface portproxy show v4tov4
```

For a Compose project, run from the directory containing its compose file:

```powershell
docker compose config
docker compose up -d
docker compose ps
docker compose down
```

## Troubleshooting

### Connection refused on `127.0.0.1:2375`

Check the service, proxy, and address in that order:

```powershell
wsl --distribution Debian --user root -- systemctl is-active docker
.\scripts\wsl-docker-sync.ps1
netsh interface portproxy show all
Test-NetConnection 127.0.0.1 -Port 2375
```

Run the synchronization script elevated. A WSL restart changes the destination IPv4 address in NAT mode.

### Docker works in Debian but not from Windows

Confirm the Windows variable and client:

```powershell
Get-Command docker
docker context show
$env:DOCKER_HOST
```

A Docker context or a session-level `DOCKER_HOST` can override the expected endpoint. The persistent user variable does not update already-open terminals.

### The scheduled task fails

Inspect the task and run the script directly in elevated PowerShell:

```powershell
Get-ScheduledTaskInfo -TaskName WSL-Docker-AutoSync
.\scripts\wsl-docker-sync.ps1 -Distro Debian
```

### Compose bind mounts are slow

Keep source code on Windows when Windows tools need direct access, but keep database state in named Docker volumes. Avoid storing high-churn dependency trees and database data under `/mnt/c` or `/mnt/e` when performance matters.

## Security and production use

Docker documents the unauthenticated TCP socket as a serious security risk. This repository intentionally chooses a localhost-only development bridge for convenience. For a multi-user, shared, or production system, remove the port 2375 override and use a Docker SSH context or TLS with client certificates. Treat Docker client private keys as root credentials.

## Official references

- [Install WSL](https://learn.microsoft.com/windows/wsl/install)
- [Basic WSL commands](https://learn.microsoft.com/windows/wsl/basic-commands)
- [Use systemd with WSL](https://learn.microsoft.com/windows/wsl/systemd)
- [Advanced WSL configuration](https://learn.microsoft.com/windows/wsl/wsl-config)
- [Install Docker Engine on Debian](https://docs.docker.com/engine/install/debian/)
- [Protect the Docker daemon socket](https://docs.docker.com/engine/security/protect-access/)
- [Windows portproxy reference](https://learn.microsoft.com/windows-server/networking/technologies/netsh/netsh-interface)
- [Register-ScheduledTask](https://learn.microsoft.com/powershell/module/scheduledtasks/register-scheduledtask)
