# Headless Docker Engine on WSL 2 for Windows

[![WSL 2](https://img.shields.io/badge/WSL-2-4D4D4D?logo=linux&logoColor=white)](https://learn.microsoft.com/windows/wsl/)
[![Docker Engine](https://img.shields.io/badge/Docker-Engine-2496ED?logo=docker&logoColor=white)](https://docs.docker.com/engine/)
[![Docker Compose](https://img.shields.io/badge/Docker-Compose-2496ED?logo=docker&logoColor=white)](https://docs.docker.com/compose/)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?logo=powershell&logoColor=white)](https://learn.microsoft.com/powershell/)

[English guide](docs/en/README.en.md) | [Panduan Bahasa Indonesia](docs/id/README.id.md)

Run Docker Engine inside a Debian WSL 2 distribution while using the Docker CLI and Docker Compose from Windows. This repository provides the boot-time synchronization scripts needed because a NAT-mode WSL 2 IPv4 address can change when WSL restarts.

Repository: [HTTPS](https://github.com/bugkey24/docker-engine-wsl2-windows) | [SSH](git@github.com:bugkey24/docker-engine-wsl2-windows.git)

Clone with either transport:

```powershell
git clone https://github.com/bugkey24/docker-engine-wsl2-windows.git
# or, when an SSH key is configured:
git clone git@github.com:bugkey24/docker-engine-wsl2-windows.git
```

## What This Provides

- A Linux Docker daemon managed by systemd inside Debian WSL 2.
- A Windows Docker CLI that reaches the daemon through `DOCKER_HOST`.
- A Windows `netsh interface portproxy` rule listening only on `127.0.0.1:2375`.
- A Task Scheduler task that starts Docker and refreshes the proxy at user logon.

This is a development-oriented alternative to Docker Desktop. It does not provide Docker Desktop features such as its GUI, integrated Kubernetes, or automatic credential and networking integration.

## Architecture

```mermaid
flowchart LR
    cli[Windows Docker CLI and Compose] -->|DOCKER_HOST tcp://127.0.0.1:2375| proxy[Windows loopback portproxy]
    proxy -->|dynamic WSL IPv4:2375| daemon[Debian WSL 2 dockerd]
    daemon --> socket[Unix socket /var/run/docker.sock]
    daemon --> workloads[Containers, networks, images, volumes]
    scheduler[Task Scheduler at logon] --> sync[scripts/wsl-docker-sync.ps1]
    sync --> proxy
    sync --> daemon
```

## Security Boundary

The daemon listener in this setup is unauthenticated TCP. Anyone who can reach it has root-equivalent control of the Docker host. The Windows proxy is intentionally bound to loopback and the setup is intended for a trusted development machine only. Do not bind the proxy to `0.0.0.0`, expose port 2375 to a network, or use this design for an untrusted or production environment. Use Docker over SSH or mutually authenticated TLS for remote access.

## Quick Start

1. Install or update WSL, install Debian, and enable systemd. Follow the [English implementation guide](docs/en/README.en.md#prerequisites-and-installation).
2. Install Docker Engine in Debian from Docker's official Debian apt repository.
3. Install the Windows Docker CLI and Compose plugin, then set `DOCKER_HOST` to `tcp://127.0.0.1:2375`.
4. From an elevated PowerShell in a clone of this repository, register the logon task:

   ```powershell
   Set-ExecutionPolicy -Scope Process Bypass
   .\scripts\register-task.ps1
   ```

5. Verify the connection:

   ```powershell
   docker version
   docker run --rm hello-world
   ```

For the full procedure, resource settings, security notes, and troubleshooting, read the [English guide](docs/en/README.en.md) or [Indonesian guide](docs/id/README.id.md).

## Scripts

| Script | Purpose | Usage |
| --- | --- | --- |
| [register-task.ps1](scripts/register-task.ps1) | Registers or replaces the elevated logon task and points it at the adjacent sync script. | Run as Administrator from the repository. |
| [wsl-docker-sync.ps1](scripts/wsl-docker-sync.ps1) | Starts Docker, discovers the current Debian IPv4 address, and replaces the localhost-only portproxy rule. | `powershell -ExecutionPolicy Bypass -File .\scripts\wsl-docker-sync.ps1` |

Both scripts default to the `Debian` distribution. To use another installed distribution, pass `-Distro` to the sync script and update the task action if registering a permanent task for that distribution:

```powershell
.\scripts\wsl-docker-sync.ps1 -Distro Ubuntu
```

## Useful Commands

```powershell
wsl --list --verbose
wsl --status
netsh interface portproxy show all
Get-ScheduledTask -TaskName WSL-Docker-AutoSync
docker context ls
```

## Official References

- [Install WSL](https://learn.microsoft.com/windows/wsl/install)
- [Use systemd with WSL](https://learn.microsoft.com/windows/wsl/systemd)
- [Install Docker Engine on Debian](https://docs.docker.com/engine/install/debian/)
- [Protect the Docker daemon socket](https://docs.docker.com/engine/security/protect-access/)
- [Advanced WSL configuration](https://learn.microsoft.com/windows/wsl/wsl-config)
- [Windows portproxy reference](https://learn.microsoft.com/windows-server/networking/technologies/netsh/netsh-interface)
