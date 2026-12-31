# Machine

Sets up a Debian 12 machine for coding agents, with one command. It installs [Tailscale](https://tailscale.com), [Claude Code](https://code.claude.com/docs), [herdr](https://herdr.dev), the [GitHub CLI](https://cli.github.com), [git-identity](https://github.com/masterde/git-identity), git, [nvm](https://github.com/nvm-sh/nvm) with the latest long-term Node.js, and [Cloudflare Wrangler](https://developers.cloudflare.com/workers/wrangler/). Nothing is logged in.

| You want | Run it in |
|---|---|
| A new container with everything installed | The Proxmox host's shell |
| The tools on a Debian 12 machine you already have | That machine's shell, as root |

## New Proxmox container

In the Proxmox host's shell:

```bash
curl -fsSL https://machine.xyz.dev/proxmox.sh | sh
```

It asks for your SSH public key, creates an unprivileged Debian 12 container, installs the tools in it and prints its address. It takes a few minutes.

## Existing Debian 12 machine

As root on that machine:

```bash
curl -fsSL https://machine.xyz.dev/install.sh | sh
```

The tools are installed for root. On a Proxmox host this stops without changing anything, so that the tools don't end up on the host itself.

## Settings

Put any settings before `sh`:

```bash
curl -fsSL https://machine.xyz.dev/proxmox.sh | CT_NAME=my-agent CORES=2 sh
```

Both scripts:

| Setting | Default | |
|---|---|---|
| `INSTALL_TAILSCALE`, `INSTALL_CLAUDE`, `INSTALL_HERDR`, `INSTALL_GH`, `INSTALL_GIT_IDENTITY`, `INSTALL_NODE`, `INSTALL_WRANGLER` | `1` | `0` skips that tool. Wrangler needs Node.js. |
| `NODE_VERSION` | `lts/*` | Any version `nvm install` accepts, such as `24` |
| `NVM_VERSION` | `v0.42.0` | |
| `FLEETTOP_HUB` | empty | Address of your fleettop hub, such as `http://my-hub:9300`. See below. |

`proxmox.sh` only:

| Setting | Default | |
|---|---|---|
| `SSH_PUBLIC_KEY` | asked for | This key can log in as root. Set it to skip the question. |
| `CTID` | next free ID | |
| `CT_NAME` | `machine` | |
| `CORES` | `4` | |
| `RAM_MB`, `SWAP_MB` | `8192` | |
| `DISK_GB` | `20` | |
| `STORAGE` | `local-lvm` | Where the container's disk goes |
| `TEMPLATE_STORAGE` | `local` | Where the Debian image is downloaded |
| `BRIDGE` | `vmbr0` | |
| `CT_IP`, `CT_GW` | `dhcp` | For a fixed address: `CT_IP=192.168.1.50/24` and `CT_GW=192.168.1.1` |
| `CT_DNS` | `8.8.8.8 8.8.4.4` | |
| `ONBOOT` | `0` | `1` starts the container with the host |

## GitHub access

Inside each clone, run `git identity --agent --email you@example.com`. It gives that repository its own signing key and token. Both are stored as files that root on the machine can read, so limit each token to one repository and give it a short life.

## fleettop

If you run a fleettop hub to monitor your machines, set `FLEETTOP_HUB`. The installer then ends by printing the command that adds the machine to it. Run that command after `tailscale up`, so that the hub is reachable and the agent listens only on the Tailscale address.

## Notes

If `proxmox.sh` fails after creating the container, the container is left in place so you can look inside, and the script prints how to remove it.

The scripts download and run the official Claude Code, herdr, git-identity and nvm installers.
