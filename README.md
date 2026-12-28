# Proxmox agent box

Standalone scripts that create ready-to-use LXC containers on Proxmox VE. Run them as root on the Proxmox host.

## Debian 12 base

Creates an unprivileged Debian 12 container with SSH key login, [Tailscale](https://tailscale.com), [Claude Code](https://code.claude.com/docs), [herdr](https://herdr.dev), the [GitHub CLI](https://cli.github.com), [nvm](https://github.com/nvm-sh/nvm) with the latest long-term Node.js, git and [Cloudflare Wrangler](https://developers.cloudflare.com/workers/wrangler/). Nothing is logged in.

```bash
curl -fsSL https://raw.githubusercontent.com/masterde/proxmox-agent-box/main/install.sh | sh
```

It asks for your SSH public key, takes a few minutes and prints the container's address at the end.

Put any settings before `sh`:

```bash
curl -fsSL https://raw.githubusercontent.com/masterde/proxmox-agent-box/main/install.sh | CT_NAME=my-agent CORES=2 sh
```

| Setting | Default | |
|---|---|---|
| `SSH_PUBLIC_KEY` | asked for | This key can log in as root. Set it to skip the question. |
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
| `INSTALL_TAILSCALE`, `INSTALL_CLAUDE`, `INSTALL_HERDR`, `INSTALL_GH`, `INSTALL_NODE`, `INSTALL_WRANGLER` | `1` | `0` skips that tool. Wrangler needs Node.js. |
| `NODE_VERSION` | `lts/*` | Any version `nvm install` accepts, such as `24` |
| `NVM_VERSION` | `v0.42.0` | |

If something fails, the container is left in place so you can look inside, and the script prints how to remove it.

The script downloads and runs the official Claude Code, herdr and nvm installers inside the container.
