#!/usr/bin/env bash
# Debian 12 base container: standalone Proxmox LXC installer.
# Run as root on a Proxmox VE host. Creates an unprivileged container with SSH key
# login, Tailscale, Claude Code, herdr, the GitHub CLI, git-identity, nvm with Node.js, and
# Cloudflare Wrangler installed. Nothing is logged in.
#
#   SSH_PUBLIC_KEY="ssh-ed25519 AAAA... you" bash debian-12-base.sh
#
# Add CT_NAME, CT_IP and the other settings below the same way.
set -Eeuo pipefail

# ----- settings (override from the environment) -----
CTID="${CTID:-}"                     # empty = next free ID
CT_NAME="${CT_NAME:-debian-12-base}" # not HOSTNAME: Bash already sets that to the host's name
CORES="${CORES:-4}"
RAM_MB="${RAM_MB:-8192}"
SWAP_MB="${SWAP_MB:-8192}"
DISK_GB="${DISK_GB:-20}"
STORAGE="${STORAGE:-local-lvm}"
TEMPLATE_STORAGE="${TEMPLATE_STORAGE:-local}"
OS_TEMPLATE="${OS_TEMPLATE:-debian-12-standard}"
BRIDGE="${BRIDGE:-vmbr0}"
CT_IP="${CT_IP:-dhcp}" # or an address such as 192.168.1.50/24, with CT_GW
CT_GW="${CT_GW:-}"
# Set explicitly: a host that uses Tailscale DNS would otherwise pass on an
# address the container cannot reach.
CT_DNS="${CT_DNS:-8.8.8.8 8.8.4.4}"
ONBOOT="${ONBOOT:-0}"
INSTALL_TAILSCALE="${INSTALL_TAILSCALE:-1}"
INSTALL_CLAUDE="${INSTALL_CLAUDE:-1}"
INSTALL_HERDR="${INSTALL_HERDR:-1}"
INSTALL_GH="${INSTALL_GH:-1}"
INSTALL_GIT_IDENTITY="${INSTALL_GIT_IDENTITY:-1}"
INSTALL_NODE="${INSTALL_NODE:-1}" # nvm and Node.js
INSTALL_WRANGLER="${INSTALL_WRANGLER:-1}"
NVM_VERSION="${NVM_VERSION:-v0.42.0}"
NODE_VERSION="${NODE_VERSION:-lts/*}" # anything "nvm install" accepts, such as 24
# Address of your fleettop hub, such as http://my-hub:9300. If set, the command that adds the
# container to it is printed at the end. Not run here, because the hub is usually only
# reachable once the container is logged in to Tailscale.
FLEETTOP_HUB="${FLEETTOP_HUB:-}"
# Your public key, which can then log in as root. Asked for if empty.
SSH_PUBLIC_KEY="${SSH_PUBLIC_KEY:-}"

say() { echo "==> $*"; }
die() {
  echo "Error: $*" >&2
  exit 1
}

# ----- checks -----
[[ $EUID -eq 0 ]] || die "run this as root on the Proxmox host."
for cmd in pct pveam pvesm pvesh; do
  command -v "$cmd" >/dev/null || die "$cmd not found. Run this on a Proxmox VE host."
done
CTID="${CTID:-$(pvesh get /cluster/nextid)}"
[[ $CTID =~ ^[0-9]+$ ]] || die "CTID must be a number."
[[ $CT_NAME =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?$ ]] || die "CT_NAME may only use letters, numbers and hyphens."
# Asks the whole cluster, not just this node.
pvesh get /cluster/nextid --vmid "$CTID" >/dev/null 2>&1 || die "ID $CTID is already used. Set CTID to a free one."
pvesm status --content rootdir | awk 'NR>1 && $3=="active"{print $1}' | grep -qxF -- "$STORAGE" ||
  die "storage '$STORAGE' is not available for containers here. Set STORAGE (see: pvesm status --content rootdir)."
if [[ -z $SSH_PUBLIC_KEY && -t 0 ]]; then
  echo "Paste the public key that may log in as root (for example the contents of ~/.ssh/id_ed25519.pub):"
  read -r SSH_PUBLIC_KEY
fi
[[ -n $SSH_PUBLIC_KEY ]] || die "set SSH_PUBLIC_KEY to your public key, for example the contents of ~/.ssh/id_ed25519.pub."
ssh-keygen -lf - <<<"$SSH_PUBLIC_KEY" >/dev/null 2>&1 || die "SSH_PUBLIC_KEY is not a valid public key."
if [[ $INSTALL_WRANGLER == 1 && $INSTALL_NODE != 1 ]]; then
  die "Wrangler needs Node.js. Set INSTALL_WRANGLER=0 as well, or leave INSTALL_NODE on."
fi
FLEETTOP_HUB="${FLEETTOP_HUB%/}"
[[ -z $FLEETTOP_HUB || $FLEETTOP_HUB =~ ^https?://[a-zA-Z0-9.-]+(:[0-9]+)?$ ]] ||
  die "FLEETTOP_HUB must look like http://my-hub:9300."
NET="name=eth0,bridge=${BRIDGE},firewall=1,ip=${CT_IP}"
if [[ $CT_IP != dhcp ]]; then
  [[ $CT_IP == */* ]] || die "CT_IP needs a prefix length, for example 192.168.1.50/24."
  [[ -n $CT_GW ]] || die "set CT_GW when CT_IP is a fixed address."
  NET+=",gw=${CT_GW}"
fi
# "auto", not "dhcp": with no DHCPv6 server, dhcp holds SSH back for 5 minutes at every boot.
NET+=",ip6=auto"

KEY_FILE="$(mktemp)"
CREATED=0
trap 'rm -f "$KEY_FILE"' EXIT
on_error() {
  echo "Failed on line $1." >&2
  if ((CREATED)); then
    echo "Container $CTID was left in place. Look inside: pct enter $CTID" >&2
    echo "Remove it: pct stop $CTID; pct destroy $CTID" >&2
  fi
}
trap 'on_error $LINENO' ERR
printf '%s\n' "$SSH_PUBLIC_KEY" >"$KEY_FILE"

# ----- container -----
say "Checking the $OS_TEMPLATE template"
pveam update >/dev/null || echo "Could not refresh the template list; using the current one." >&2
TEMPLATE="$(pveam available --section system | awk -v t="$OS_TEMPLATE" 'index($2, t) == 1 {print $2}' | sort -V | tail -n1)"
[[ -n $TEMPLATE ]] || die "no template matches $OS_TEMPLATE."
if ! pveam list "$TEMPLATE_STORAGE" | grep -qF -- "$TEMPLATE"; then
  pveam download "$TEMPLATE_STORAGE" "$TEMPLATE"
fi

say "Creating container $CTID ($CT_NAME)"
pct create "$CTID" "${TEMPLATE_STORAGE}:vztmpl/${TEMPLATE}" \
  --hostname "$CT_NAME" --ostype debian --unprivileged 1 --features nesting=1 \
  --cores "$CORES" --memory "$RAM_MB" --swap "$SWAP_MB" \
  --rootfs "${STORAGE}:${DISK_GB}" --net0 "$NET" --nameserver "$CT_DNS" \
  --dev0 /dev/net/tun --onboot "$ONBOOT" --ssh-public-keys "$KEY_FILE"
CREATED=1
pct start "$CTID"

say "Waiting for the network"
ONLINE=0
for _ in {1..30}; do
  if pct exec "$CTID" -- getent hosts deb.debian.org >/dev/null 2>&1; then
    ONLINE=1
    break
  fi
  sleep 2
done
((ONLINE)) || {
  echo "Container $CTID has no working network or DNS after a minute." >&2
  false
}

# ----- software -----
say "Installing software (a few minutes)"
pct exec "$CTID" -- env INSTALL_TAILSCALE="$INSTALL_TAILSCALE" INSTALL_CLAUDE="$INSTALL_CLAUDE" \
  INSTALL_HERDR="$INSTALL_HERDR" INSTALL_GH="$INSTALL_GH" INSTALL_GIT_IDENTITY="$INSTALL_GIT_IDENTITY" \
  INSTALL_NODE="$INSTALL_NODE" INSTALL_WRANGLER="$INSTALL_WRANGLER" \
  NVM_VERSION="$NVM_VERSION" NODE_VERSION="$NODE_VERSION" bash -s <<'INSTALL'
set -euo pipefail
# pct exec leaves /usr/local out of PATH.
export PATH=/root/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export HOME=/root DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8
apt-get -qq update
apt-get -qq -y upgrade >/dev/null
apt-get -qq -y install ca-certificates curl git >/dev/null

if [[ $INSTALL_TAILSCALE == 1 ]]; then
  . /etc/os-release
  base="https://pkgs.tailscale.com/stable/debian/${VERSION_CODENAME}"
  curl -fsSL "$base.noarmor.gpg" -o /usr/share/keyrings/tailscale-archive-keyring.gpg
  curl -fsSL "$base.tailscale-keyring.list" -o /etc/apt/sources.list.d/tailscale.list
  apt-get -qq update
  apt-get -qq -y install tailscale >/dev/null
  systemctl enable -q --now tailscaled
fi

if [[ $INSTALL_CLAUDE == 1 ]]; then
  curl -fsSL https://claude.ai/install.sh -o /tmp/claude-install.sh
  bash /tmp/claude-install.sh </dev/null
  rm -f /tmp/claude-install.sh
  # Puts claude on the PATH of every shell, SSH commands included.
  ln -sf /root/.local/bin/claude /usr/local/bin/claude
  claude --version
fi

if [[ $INSTALL_HERDR == 1 ]]; then
  curl -fsSL https://herdr.dev/install.sh -o /tmp/herdr-install.sh
  sh /tmp/herdr-install.sh </dev/null
  rm -f /tmp/herdr-install.sh
  ln -sf /root/.local/bin/herdr /usr/local/bin/herdr
fi

if [[ $INSTALL_GH == 1 ]]; then
  apt-get -qq -y install gh >/dev/null
fi

if [[ $INSTALL_GIT_IDENTITY == 1 ]]; then
  curl -fsSL https://raw.githubusercontent.com/masterde/git-identity/main/install.sh -o /tmp/git-identity-install.sh
  bash /tmp/git-identity-install.sh </dev/null
  rm -f /tmp/git-identity-install.sh
  # Also lets git find it as "git identity" and as a credential helper in every shell.
  ln -sf /root/.local/bin/git-identity /usr/local/bin/git-identity
fi

if [[ $INSTALL_NODE == 1 ]]; then
  # Node.js 26 needs libatomic, which the Debian image does not include.
  apt-get -qq -y install libatomic1 >/dev/null
  curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh" -o /tmp/nvm-install.sh
  # Without NODE_VERSION, which would make the nvm installer install Node.js itself.
  env -u NODE_VERSION PROFILE=/root/.bashrc bash /tmp/nvm-install.sh </dev/null >/dev/null
  rm -f /tmp/nvm-install.sh
  # In its own shell, because nvm does not support "set -u".
  bash -ec '
    . /root/.nvm/nvm.sh --no-use
    nvm install --no-progress "$NODE_VERSION"
    nvm alias default "$NODE_VERSION"
    nvm use default
    if [ "$INSTALL_WRANGLER" = 1 ]; then npm install --global --no-fund --no-audit wrangler; fi
    # nvm only sets up Bash shells. These links cover services, cron and pct exec.
    for tool in node npm npx wrangler; do
      if [ -e "$NVM_BIN/$tool" ]; then ln -sf "$NVM_BIN/$tool" "/usr/local/bin/$tool"; fi
    done
  ' </dev/null
  echo "Node.js $(node --version)"
  if [[ $INSTALL_WRANGLER == 1 ]]; then echo "Wrangler $(wrangler --version </dev/null)"; fi
fi

apt-get -qq -y autoremove >/dev/null
apt-get clean
INSTALL

# ----- report -----
IP="$(pct exec "$CTID" -- ip -4 -o addr show dev eth0 scope global | awk '{sub("/.*", "", $4); print $4; exit}')"
say "Done: container $CTID ($CT_NAME) at ${IP:-unknown address}"
echo "    Log in:     ssh root@${IP:-<address>}"
echo "    Host key:   $(pct exec "$CTID" -- ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub | awk '{print $2}')"
if [[ $INSTALL_TAILSCALE == 1 ]]; then echo "    Tailscale:  run 'tailscale up' in the container"; fi
if [[ $INSTALL_CLAUDE == 1 ]]; then echo "    Claude:     run 'claude' in the container and sign in"; fi
if [[ $INSTALL_GIT_IDENTITY == 1 ]]; then
  echo "    GitHub:     run 'git identity --agent --email <your email>' inside each clone"
elif [[ $INSTALL_GH == 1 ]]; then
  echo "    GitHub:     run 'gh auth login' in the container"
fi
if [[ $INSTALL_WRANGLER == 1 ]]; then echo "    Cloudflare: run 'wrangler login' in the container"; fi
if [[ -n $FLEETTOP_HUB ]]; then
  echo "    fleettop:   after 'tailscale up', run this in the container, then click Add on the dashboard:"
  echo "                curl -fsSL $FLEETTOP_HUB/install.sh | sh"
fi
