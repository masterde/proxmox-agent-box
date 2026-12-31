#!/bin/sh
# Sets up a Debian 12 machine for coding agents: Tailscale, Claude Code, herdr, the GitHub
# CLI, git-identity, nvm with Node.js, and Cloudflare Wrangler. Nothing is logged in.
# On a Proxmox VE host it creates a new Debian 12 container and sets that up instead.
# Run as root:
#
#   curl -fsSL https://machine.xyz.dev/install.sh | sh
#
# Settings go before "sh", for example:
#   curl -fsSL https://machine.xyz.dev/install.sh | INSTALL_WRANGLER=0 sh
set -eu

# ----- settings (override from the environment) -----
INSTALL_TAILSCALE="${INSTALL_TAILSCALE:-1}"
INSTALL_CLAUDE="${INSTALL_CLAUDE:-1}"
INSTALL_HERDR="${INSTALL_HERDR:-1}"
INSTALL_GH="${INSTALL_GH:-1}"
INSTALL_GIT_IDENTITY="${INSTALL_GIT_IDENTITY:-1}"
INSTALL_NODE="${INSTALL_NODE:-1}" # nvm and Node.js
INSTALL_WRANGLER="${INSTALL_WRANGLER:-1}"
NVM_VERSION="${NVM_VERSION:-v0.42.0}"
NODE_VERSION="${NODE_VERSION:-lts/*}" # anything "nvm install" accepts, such as 24
# Address of your fleettop hub, such as http://my-hub:9300. If set, the command that adds this
# machine to it is printed at the end. Not run here, because the hub is usually only
# reachable once the machine is logged in to Tailscale.
FLEETTOP_HUB="${FLEETTOP_HUB:-}"
# 1 also upgrades every installed package. proxmox.sh does this for new containers.
UPGRADE="${UPGRADE:-0}"
BASE_URL="${BASE_URL:-https://machine.xyz.dev}"

say() { echo "==> $*"; }
die() {
  echo "Error: $*" >&2
  exit 1
}

# link <name> <target>: puts a tool on the PATH of every shell, SSH commands and services
# included. A real file that is already there is left alone.
link() {
  if [ -e "/usr/local/bin/$1" ] && [ ! -L "/usr/local/bin/$1" ]; then
    echo "Left /usr/local/bin/$1 as it is. The new one is $2" >&2
  else
    ln -sf "$2" "/usr/local/bin/$1"
  fi
}

# In a function, so a download that is cut short runs nothing.
main() {
  [ "$(id -u)" -eq 0 ] || die "run this as root."
  if command -v pct >/dev/null 2>&1; then
    # Never on the host itself. proxmox.sh creates a container and runs this script in it.
    say "This is a Proxmox host, so the tools go in a new container"
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    trap 'exit 130' INT TERM
    curl -fsSL "$BASE_URL/proxmox.sh" -o "$tmp/proxmox.sh"
    sh "$tmp/proxmox.sh"
    return
  fi
  [ -r /etc/os-release ] || die "this needs Debian 12."
  # shellcheck source=/dev/null
  . /etc/os-release
  [ "${ID:-} ${VERSION_ID:-}" = "debian 12" ] || die "this needs Debian 12, and this is ${PRETTY_NAME:-something else}."
  if [ "$INSTALL_WRANGLER" = 1 ] && [ "$INSTALL_NODE" != 1 ]; then
    die "Wrangler needs Node.js. Set INSTALL_WRANGLER=0 as well, or leave INSTALL_NODE on."
  fi
  FLEETTOP_HUB="${FLEETTOP_HUB%/}"
  if [ -n "$FLEETTOP_HUB" ]; then
    printf '%s' "$FLEETTOP_HUB" | grep -Eqx 'https?://[a-zA-Z0-9.-]+(:[0-9]+)?' ||
      die "FLEETTOP_HUB must look like http://my-hub:9300."
  fi

  export HOME=/root DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8
  export PATH=/root/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
  cd /root
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  trap 'exit 130' INT TERM

  say "Installing software (a few minutes)"
  apt-get -qq update </dev/null
  if [ "$UPGRADE" = 1 ]; then apt-get -qq -y upgrade </dev/null >/dev/null; fi
  apt-get -qq -y install ca-certificates curl git openssh-client </dev/null >/dev/null

  if [ "$INSTALL_TAILSCALE" = 1 ]; then
    base="https://pkgs.tailscale.com/stable/debian/${VERSION_CODENAME}"
    curl -fsSL "$base.noarmor.gpg" -o /usr/share/keyrings/tailscale-archive-keyring.gpg
    curl -fsSL "$base.tailscale-keyring.list" -o /etc/apt/sources.list.d/tailscale.list
    apt-get -qq update </dev/null
    apt-get -qq -y install tailscale </dev/null >/dev/null
    systemctl enable -q --now tailscaled ||
      echo "Tailscale is installed but did not start. A container needs /dev/net/tun for it." >&2
  fi

  if [ "$INSTALL_CLAUDE" = 1 ]; then
    curl -fsSL https://claude.ai/install.sh -o "$tmp/claude.sh"
    bash "$tmp/claude.sh" </dev/null
    link claude /root/.local/bin/claude
    claude --version </dev/null
  fi

  if [ "$INSTALL_HERDR" = 1 ]; then
    curl -fsSL https://herdr.dev/install.sh -o "$tmp/herdr.sh"
    sh "$tmp/herdr.sh" </dev/null
    link herdr /root/.local/bin/herdr
  fi

  if [ "$INSTALL_GH" = 1 ]; then
    apt-get -qq -y install gh </dev/null >/dev/null
  fi

  if [ "$INSTALL_GIT_IDENTITY" = 1 ]; then
    curl -fsSL https://raw.githubusercontent.com/masterde/git-identity/main/install.sh -o "$tmp/git-identity.sh"
    bash "$tmp/git-identity.sh" </dev/null
    # Also lets git find it as "git identity" and as a credential helper in every shell.
    link git-identity /root/.local/bin/git-identity
  fi

  if [ "$INSTALL_NODE" = 1 ]; then
    # Node.js 26 needs libatomic, which the Debian image does not include.
    apt-get -qq -y install libatomic1 xz-utils </dev/null >/dev/null
    curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh" -o "$tmp/nvm.sh"
    # Without NODE_VERSION, which would make the nvm installer install Node.js itself.
    env -u NODE_VERSION -u NVM_DIR PROFILE=/root/.bashrc bash "$tmp/nvm.sh" </dev/null >/dev/null
    # In its own shell, because nvm needs Bash and does not support "set -u".
    # shellcheck disable=SC2016
    env -u NVM_DIR NODE_VERSION="$NODE_VERSION" INSTALL_WRANGLER="$INSTALL_WRANGLER" BIN_FILE="$tmp/nvm-bin" bash -ec '
      . /root/.nvm/nvm.sh --no-use
      nvm install --no-progress "$NODE_VERSION"
      nvm alias default "$NODE_VERSION"
      nvm use default
      if [ "$INSTALL_WRANGLER" = 1 ]; then npm install --global --no-fund --no-audit wrangler; fi
      echo "$NVM_BIN" >"$BIN_FILE"
    ' </dev/null
    # nvm only sets up Bash shells. These links cover services, cron and pct exec.
    nvm_bin="$(cat "$tmp/nvm-bin")"
    for tool in node npm npx wrangler; do
      if [ -e "$nvm_bin/$tool" ]; then link "$tool" "$nvm_bin/$tool"; fi
    done
    echo "Node.js $(node --version)"
    if [ "$INSTALL_WRANGLER" = 1 ]; then echo "Wrangler $(wrangler --version </dev/null)"; fi
  fi

  if [ "$UPGRADE" = 1 ]; then
    apt-get -qq -y autoremove </dev/null >/dev/null
    apt-get clean
  fi

  say "Tools installed. Next, on this machine:"
  if [ "$INSTALL_TAILSCALE" = 1 ]; then echo "    Tailscale:  run 'tailscale up'"; fi
  if [ "$INSTALL_CLAUDE" = 1 ]; then echo "    Claude:     run 'claude' and sign in"; fi
  if [ "$INSTALL_GIT_IDENTITY" = 1 ]; then
    echo "    GitHub:     run 'git identity --agent --email <your email>' inside each clone"
  elif [ "$INSTALL_GH" = 1 ]; then
    echo "    GitHub:     run 'gh auth login'"
  fi
  if [ "$INSTALL_WRANGLER" = 1 ]; then echo "    Cloudflare: run 'wrangler login'"; fi
  if [ -n "$FLEETTOP_HUB" ]; then
    echo "    fleettop:   after 'tailscale up', run this, then click Add on the dashboard:"
    echo "                curl -fsSL $FLEETTOP_HUB/install.sh | sh"
  fi
}

main
