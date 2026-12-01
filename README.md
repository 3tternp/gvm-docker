# 🛡️ OpenVAS Installer

Install Greenbone Community Edition (OpenVAS/GVM) using official Docker containers on Debian-based Linux.

## Requirements

- amd64 Linux with APT and systemd (physical machine or VM)
- Debian, Ubuntu or compatible derivative such as Owl OS, Kali or Linux Mint
- 2 CPU cores, 4 GB RAM, 20 GB free storage minimum; 4 cores, 8 GB RAM and 60 GB storage recommended
- Internet access and sudo privileges

Compatibility depends on the underlying Docker-supported release. Unknown derivatives require an explicit base codename; ARM, WSL without systemd and restricted containers are not supported by this installer.

## 🚀 Installation

```bash
chmod +x install-openvas.sh
sudo ./install-openvas.sh
```

For Owl OS based on Debian 12, or another confirmed Bookworm derivative:

```bash
sudo env DOCKER_DISTRO=debian DOCKER_CODENAME=bookworm bash install-openvas.sh
```

For a custom installation directory:

```bash
sudo env INSTALL_DIR=/opt/greenbone bash install-openvas.sh
```

The installer prompts for a strong admin password, preserves existing Compose files and volumes, and refuses non-loopback published ports. It does not remove conflicting Docker packages. An existing installation without the password marker will prompt to reset its admin password.

## 🌐 Access

Open https://127.0.0.1 using username `admin` and the password you selected. Consult the published ports printed by the script if needed. A self-signed TLS certificate may be present. Wait for Administration → Feed Status to show initialized feeds before scanning.

For a remote server, use SSH forwarding (adjust port to match the published port):

```bash
ssh -L 8443:127.0.0.1:443 user@server
```

Then open https://127.0.0.1:8443.

## ⚙️ Management

```bash
cd /opt/openvas
sudo docker compose -p greenbone-community-edition ps -a
sudo docker compose -p greenbone-community-edition logs -f gvmd
sudo docker compose -p greenbone-community-edition logs -f ospd-openvas
sudo docker compose -p greenbone-community-edition stop
sudo docker compose -p greenbone-community-edition up -d
```

Update images and feeds:

```bash
sudo docker compose -p greenbone-community-edition pull
sudo docker compose -p greenbone-community-edition up -d
```

Review upstream Compose changes separately and back up persistent volumes before upgrades. Never use `down -v` unless you intend to delete stored data. The password is not saved by the installer, but may briefly be visible to privileged local process inspection during the password-change command.

## 🔍 Troubleshooting

Check `sudo docker info`, `sudo ss -tlnp`, `sudo docker system df`, and Compose logs. If initial password setup times out, inspect gvmd logs and rerun. Container startup does not mean vulnerability feeds are ready.

## Validation and scope

Bash syntax and help invocation checked; full Docker deployment has not been tested on a live host. The upstream Compose file and images are retrieved at installation time and are not pinned. This is a community/lab deployment, not a production hardening baseline. Scan only authorized systems.

## References

- https://greenbone.github.io/docs/latest/22.4/container/
- https://docs.docker.com/engine/install/debian/
- https://docs.docker.com/engine/install/ubuntu/
