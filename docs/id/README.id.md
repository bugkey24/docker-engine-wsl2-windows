# Headless Docker Engine di WSL 2 untuk Windows

Panduan ini memasang Docker Engine di distro Debian WSL 2 dan menggunakan Docker CLI melalui Windows dengan proxy TCP yang hanya mendengarkan pada loopback. Gunakan desain ini hanya pada komputer pengembangan yang tepercaya.

Repository: [HTTPS](https://github.com/bugkey24/docker-engine-wsl2-windows) | [SSH](git@github.com:bugkey24/docker-engine-wsl2-windows.git)

Clone repository dari PowerShell sebelum menjalankan script:

```powershell
git clone https://github.com/bugkey24/docker-engine-wsl2-windows.git
Set-Location .\docker-engine-wsl2-windows
# Atau gunakan SSH jika SSH key sudah dikonfigurasi:
# git clone git@github.com:bugkey24/docker-engine-wsl2-windows.git
```

## Isi

- [Prasyarat dan instalasi](#prasyarat-dan-instalasi)
- [Cara kerja komponen](#cara-kerja-komponen)
- [Konfigurasi WSL dan systemd](#konfigurasi-wsl-dan-systemd)
- [Instal Docker Engine](#instal-docker-engine)
- [Konfigurasi client Windows](#konfigurasi-client-windows)
- [Aktifkan sinkronisasi otomatis](#aktifkan-sinkronisasi-otomatis)
- [Konfigurasi resource](#konfigurasi-resource)
- [Verifikasi](#verifikasi)
- [Troubleshooting](#troubleshooting)
- [Keamanan dan penggunaan produksi](#keamanan-dan-penggunaan-produksi)

## Prasyarat dan instalasi

- Windows 10 versi 2004 (build 19041) atau lebih baru, atau Windows 11.
- Virtualisasi hardware aktif di firmware.
- Hak Administrator untuk instalasi WSL, Task Scheduler, dan `netsh`.
- Debian terpasang sebagai WSL 2.
- Docker CLI Windows dan plugin Docker Compose tersedia di `PATH`.
- PowerShell 5.1 atau lebih baru.

Dari PowerShell sebagai Administrator:

```powershell
wsl --update
wsl --set-default-version 2
wsl --list --online
wsl --install --distribution Debian
wsl --set-version Debian 2
wsl --list --verbose
```

Jika Debian sudah ada, periksa dulu dengan `wsl --list --verbose`. Instal Docker CLI dan plugin Compose dari sumber paket tepercaya atau binary CLI resmi Docker; Docker Desktop tidak diperlukan.

```powershell
docker --version
docker compose version
```

## Cara kerja komponen

Client Windows mengirim Docker API ke loopback. Script sinkronisasi menyalakan Docker di WSL, membaca IPv4 WSL terbaru, lalu mengganti tujuan portproxy yang lama.

```mermaid
flowchart LR
    cli[Docker CLI dan Compose Windows] -->|DOCKER_HOST tcp://127.0.0.1:2375| proxy[Windows loopback portproxy]
    proxy -->|IPv4 WSL dinamis:2375| daemon[Debian WSL 2 dockerd]
    daemon --> workload[Container, network, image, volume]
    task[Task Scheduler saat logon] --> sync[scripts/wsl-docker-sync.ps1]
    sync --> proxy
    sync --> daemon
```

Daemon membuka Unix socket normal dan listener TCP tanpa autentikasi agar client Windows dapat terhubung. Listener TCP tidak boleh dapat dijangkau jaringan yang tidak tepercaya.

## Konfigurasi WSL dan systemd

Masuk ke Debian dan pasang paket systemd bila diperlukan:

```powershell
wsl --distribution Debian
```

```bash
wsl.exe --version
sudo apt-get update
sudo apt-get install -y systemd systemd-sysv
```

Buat atau perbarui `/etc/wsl.conf` di dalam Debian:

```bash
sudo tee /etc/wsl.conf >/dev/null <<'EOF'
[boot]
systemd=true
EOF
exit
```

Restart WSL dari PowerShell sebagai Administrator. Perintah ini menghentikan semua distro WSL yang sedang berjalan:

```powershell
wsl --shutdown
wsl --distribution Debian
systemctl is-system-running
```

## Instal Docker Engine

Di Debian, hapus paket Docker tidak resmi yang bentrok lalu tambahkan repository resmi Docker dengan format `docker.sources` terbaru:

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
sudo usermod -aG docker "$USER"
```

Buat override systemd untuk listener TCP pengembangan:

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

`0.0.0.0` diperlukan karena proxy Windows terhubung melalui adapter virtual WSL. Ini bukan mekanisme keamanan; listener tidak memiliki autentikasi. Jangan mengekspos proxy di luar `127.0.0.1`.

Buka sesi Debian baru setelah perubahan group:

```bash
exit
wsl --distribution Debian
id -nG
docker run --rm hello-world
```

## Konfigurasi client Windows

Atur endpoint Docker pada level user. Buka terminal baru setelah mengubah variable permanen:

```powershell
[Environment]::SetEnvironmentVariable('DOCKER_HOST', 'tcp://127.0.0.1:2375', 'User')
$env:DOCKER_HOST = 'tcp://127.0.0.1:2375'
```

Dari PowerShell sebagai Administrator di root repository, jalankan sinkronisasi awal:

```powershell
.\scripts\wsl-docker-sync.ps1
netsh interface portproxy show all
docker version
```

Proxy hanya mendengarkan loopback, sehingga rule firewall inbound tidak diperlukan untuk pemakaian lokal biasa. Jangan mengganti `127.0.0.1` menjadi `0.0.0.0`.

## Aktifkan sinkronisasi otomatis

`register-task.ps1` mendaftarkan task `WSL-Docker-AutoSync` pada Task Scheduler. Task berjalan saat logon dengan hak tertinggi karena perubahan `netsh interface portproxy` memerlukan elevasi.

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\register-task.ps1
Get-ScheduledTask -TaskName WSL-Docker-AutoSync
Start-ScheduledTask -TaskName WSL-Docker-AutoSync
```

Script [wsl-docker-sync.ps1](../../scripts/wsl-docker-sync.ps1) menjalankan Docker, menunggu jaringan, memvalidasi IPv4 pertama, menghapus rule v4-to-v4 lama, lalu membuat rule baru.

Kedua script memakai distro `Debian` sebagai default. Untuk pengujian distro lain:

```powershell
.\scripts\wsl-docker-sync.ps1 -Distro Ubuntu
```

Jika distro lain dipakai permanen, ubah action task agar parameter `-Distro` ikut digunakan. Script tidak memasang WSL, Docker, atau CLI Windows; semuanya adalah prasyarat yang disengaja.

## Konfigurasi resource

Konfigurasi global WSL 2 berada di `%UserProfile%\.wslconfig`, bukan `/etc/wsl.conf`. Nilai berikut adalah contoh, bukan rekomendasi universal:

```ini
[wsl2]
memory=4GB
processors=2
swap=4GB
localhostForwarding=true

[experimental]
autoMemoryReclaim=gradual
```

`autoMemoryReclaim` bersifat eksperimental. Hapus entry tersebut jika versi WSL melaporkan key tidak dikenal. Terapkan perubahan dengan:

```powershell
wsl --shutdown
```

## Verifikasi

Gunakan sesi PowerShell baru:

```powershell
$env:DOCKER_HOST
docker version
docker info
docker run --rm hello-world
netsh interface portproxy show v4tov4
```

Dari folder yang berisi file Compose:

```powershell
docker compose config
docker compose up -d
docker compose ps
docker compose down
```

## Troubleshooting

### `127.0.0.1:2375` menolak koneksi

Periksa service, proxy, lalu alamat IP:

```powershell
wsl --distribution Debian --user root -- systemctl is-active docker
.\scripts\wsl-docker-sync.ps1
netsh interface portproxy show all
Test-NetConnection 127.0.0.1 -Port 2375
```

Jalankan script dengan elevasi. Restart WSL pada mode NAT dapat mengganti IPv4 tujuan.

### Docker berfungsi di Debian tetapi tidak dari Windows

```powershell
Get-Command docker
docker context show
$env:DOCKER_HOST
```

Context Docker atau variable `DOCKER_HOST` pada sesi dapat mengesampingkan endpoint yang diharapkan. Terminal yang sudah terbuka tidak otomatis membaca variable user yang baru.

### Task Scheduler gagal

```powershell
Get-ScheduledTaskInfo -TaskName WSL-Docker-AutoSync
.\scripts\wsl-docker-sync.ps1 -Distro Debian
```

### Bind mount Compose lambat

Simpan source code di Windows bila perlu diedit langsung dengan tool Windows, tetapi gunakan named volume untuk data database. Hindari menyimpan dependency tree yang sering berubah dan data database di bawah `/mnt/c` atau `/mnt/e` jika performa penting.

## Keamanan dan penggunaan produksi

Docker memperingatkan bahwa TCP socket tanpa autentikasi adalah risiko serius. Repository ini sengaja memakai bridge loopback untuk pengembangan. Untuk sistem bersama atau produksi, hapus override port 2375 dan gunakan Docker context melalui SSH atau TLS dengan sertifikat client. Private key Docker harus diperlakukan seperti kredensial root.

## Referensi resmi

- [Instal WSL](https://learn.microsoft.com/windows/wsl/install)
- [Perintah dasar WSL](https://learn.microsoft.com/windows/wsl/basic-commands)
- [Systemd di WSL](https://learn.microsoft.com/windows/wsl/systemd)
- [Konfigurasi lanjutan WSL](https://learn.microsoft.com/windows/wsl/wsl-config)
- [Instal Docker Engine di Debian](https://docs.docker.com/engine/install/debian/)
- [Lindungi socket Docker daemon](https://docs.docker.com/engine/security/protect-access/)
- [Referensi Windows portproxy](https://learn.microsoft.com/windows-server/networking/technologies/netsh/netsh-interface)
- [Register-ScheduledTask](https://learn.microsoft.com/powershell/module/scheduledtasks/register-scheduledtask)
