# Proxmox agent box

Standalone scripts that create ready-to-use LXC containers on Proxmox VE. Run them as root on the Proxmox host.

## Debian 12 base

Creates an unprivileged Debian 12 container with SSH key login, [Tailscale](https://tailscale.com), [Claude Code](https://code.claude.com/docs), [herdr](https://herdr.dev) and the [GitHub CLI](https://cli.github.com). Nothing is logged in.

```bash
export SSH_PUBLIC_KEY="ssh-ed25519 AAAA... you"
bash -c "$(curl -fsSL https://raw.githubusercontent.com/masterde/proxmox-agent-box/main/debian-12-base.sh)"
```

It takes about 3 minutes and prints the container's address at the end.

Change a setting by exporting it first:

| Setting | Default | |
|---|---|---|
| `SSH_PUBLIC_KEY` | none | Required. This key can log in as root. |
| `CTID` | next free ID | |
| `CT_NAME` | `debian-12-base` | |
| `CORES` | `4` | |
| `RAM_MB`, `SWAP_MB` | `8192` | |
| `DISK_GB` | `20` | |
| `STORAGE` | `local-lvm` | Where the container's disk goes |
| `TEMPLATE_STORAGE` | `local` | Where the Debian image is downloaded |
| `OS_TEMPLATE` | `debian-12-standard` | |
| `BRIDGE` | `vmbr0` | |
| `CT_IP`, `CT_GW` | `dhcp` | For a fixed address: `CT_IP=192.168.1.50/24` and `CT_GW=192.168.1.1` |
| `CT_DNS` | `8.8.8.8 8.8.4.4` | |
| `ONBOOT` | `0` | `1` starts the container with the host |
| `INSTALL_TAILSCALE`, `INSTALL_CLAUDE`, `INSTALL_HERDR`, `INSTALL_GH` | `1` | `0` skips that tool |

If something fails, the container is left in place so you can look inside, and the script prints how to remove it.

The script downloads and runs the official Claude Code and herdr installers inside the container.
