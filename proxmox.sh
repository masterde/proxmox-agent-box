#!/bin/sh
# Creates an unprivileged Debian 12 container on Proxmox VE and sets it up with install.sh.
# install.sh runs this by itself on a Proxmox host, so there is no need to run it directly:
#
#   curl -fsSL https://machine.xyz.dev/install.sh | sh
#
# Settings go before "sh", for example:
#   curl -fsSL https://machine.xyz.dev/install.sh | CT_NAME=my-agent CORES=2 sh
#
# The INSTALL_*, NODE_VERSION, NVM_VERSION and FLEETTOP_HUB settings of install.sh work too.
set -eu

# ----- settings (override from the environment) -----
CTID="${CTID:-}" # empty = next free ID
CT_NAME="${CT_NAME:-machine}"
CORES="${CORES:-4}"
RAM_MB="${RAM_MB:-8192}"
SWAP_MB="${SWAP_MB:-8192}"
DISK_GB="${DISK_GB:-20}"
STORAGE="${STORAGE:-}"                   # container disk; empty = local-lvm, or what this host has
TEMPLATE_STORAGE="${TEMPLATE_STORAGE:-}" # Debian image; empty = local, or what this host has
BRIDGE="${BRIDGE:-vmbr0}"
CT_IP="${CT_IP:-dhcp}" # or an address such as 192.168.1.50/24, with CT_GW
CT_GW="${CT_GW:-}"
# Set explicitly: a host that uses Tailscale DNS would otherwise pass on an
# address the container cannot reach.
CT_DNS="${CT_DNS:-8.8.8.8 8.8.4.4}"
ONBOOT="${ONBOOT:-0}"
# Your public key, which can then log in as root. Asked for if empty.
SSH_PUBLIC_KEY="${SSH_PUBLIC_KEY:-}"
BASE_URL="${BASE_URL:-https://machine.xyz.dev}"

say() { echo "==> $*"; }
die() {
  echo "Error: $*" >&2
  exit 1
}

# pick_storage <content> <preferred> <GB needed>: prints the preferred storage if it is active
# and has room, otherwise the one with the most free space, network storage last.
pick_storage() {
  pvesm status --content "$1" | awk -v want="$2" -v need="$3" '
    NR > 1 && $3 == "active" && $6 >= need * 1048576 {
      rank = 2
      if ($2 ~ /^(nfs|cifs|cephfs|rbd|glusterfs|iscsi|iscsidirect|zfs)$/) rank = 1
      if ($1 == want) rank = 3
      if (rank > best || (rank == best && $6 > room)) { best = rank; room = $6; name = $1 }
    }
    END { print name }'
}

# has_storage <content> <name>
has_storage() {
  pvesm status --content "$1" | awk 'NR>1 && $3=="active"{print $1}' | grep -qxF -- "$2"
}

tmp=""
created=0
finish() {
  status=$?
  if [ -n "$tmp" ]; then rm -rf "$tmp"; fi
  if [ "$status" -ne 0 ] && [ "$created" = 1 ]; then
    echo "Setup failed. Container $CTID was left in place. Look inside: pct enter $CTID" >&2
    echo "Remove it: pct stop $CTID; pct destroy $CTID" >&2
  fi
}

# In a function, so a download that is cut short runs nothing.
main() {
  # ----- checks -----
  [ "$(id -u)" -eq 0 ] || die "run this as root on the Proxmox host."
  for cmd in pct pveam pvesm pvesh; do
    command -v "$cmd" >/dev/null 2>&1 || die "$cmd not found. This is for a Proxmox VE host. Anywhere else, use install.sh."
  done
  CTID="${CTID:-$(pvesh get /cluster/nextid)}"
  printf '%s' "$CTID" | grep -Eqx '[0-9]+' || die "CTID must be a number."
  printf '%s' "$CT_NAME" | grep -Eqx '[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?' || die "CT_NAME may only use letters, numbers and hyphens."
  # Asks the whole cluster, not just this node.
  pvesh get /cluster/nextid --vmid "$CTID" >/dev/null 2>&1 || die "ID $CTID is already used. Set CTID to a free one."
  printf '%s' "$DISK_GB" | grep -Eqx '[0-9]+' || die "DISK_GB must be a whole number."
  STORAGE="${STORAGE:-$(pick_storage rootdir local-lvm "$DISK_GB")}"
  [ -n "$STORAGE" ] || die "no storage here can hold a $DISK_GB GB container. Set a smaller DISK_GB, or allow containers on a storage (see: pvesm status --content rootdir)."
  has_storage rootdir "$STORAGE" ||
    die "storage '$STORAGE' is not available for containers here. Set STORAGE to another one, or leave it empty (see: pvesm status --content rootdir)."
  TEMPLATE_STORAGE="${TEMPLATE_STORAGE:-$(pick_storage vztmpl local 1)}"
  [ -n "$TEMPLATE_STORAGE" ] || die "no storage here can hold the Debian image. Allow container templates on one (see: pvesm status --content vztmpl)."
  has_storage vztmpl "$TEMPLATE_STORAGE" ||
    die "storage '$TEMPLATE_STORAGE' cannot hold container templates here. Set TEMPLATE_STORAGE to another one, or leave it empty (see: pvesm status --content vztmpl)."
  if [ "${INSTALL_WRANGLER:-1}" = 1 ] && [ "${INSTALL_NODE:-1}" != 1 ]; then
    die "Wrangler needs Node.js. Set INSTALL_WRANGLER=0 as well, or leave INSTALL_NODE on."
  fi
  if [ -n "${FLEETTOP_HUB:-}" ]; then
    printf '%s' "${FLEETTOP_HUB%/}" | grep -Eqx 'https?://[a-zA-Z0-9.-]+(:[0-9]+)?' ||
      die "FLEETTOP_HUB must look like http://my-hub:9300."
  fi
  net="name=eth0,bridge=${BRIDGE},firewall=1,ip=${CT_IP}"
  if [ "$CT_IP" != dhcp ]; then
    case "$CT_IP" in */*) ;; *) die "CT_IP needs a prefix length, for example 192.168.1.50/24." ;; esac
    [ -n "$CT_GW" ] || die "set CT_GW when CT_IP is a fixed address."
    net="$net,gw=${CT_GW}"
  fi
  # "auto", not "dhcp": with no DHCPv6 server, dhcp holds SSH back for 5 minutes at every boot.
  net="$net,ip6=auto"

  # Standard input is this script, so the question is read from the terminal instead.
  if [ -z "$SSH_PUBLIC_KEY" ] && (: </dev/tty) 2>/dev/null; then
    echo "Paste the public key that may log in as root (for example the contents of ~/.ssh/id_ed25519.pub):"
    read -r SSH_PUBLIC_KEY </dev/tty
  fi
  [ -n "$SSH_PUBLIC_KEY" ] || die "set SSH_PUBLIC_KEY to your public key, for example the contents of ~/.ssh/id_ed25519.pub."

  trap finish EXIT
  trap 'exit 130' INT TERM
  tmp="$(mktemp -d)"
  printf '%s\n' "$SSH_PUBLIC_KEY" >"$tmp/key"
  ssh-keygen -lf "$tmp/key" >/dev/null 2>&1 || die "SSH_PUBLIC_KEY is not a valid public key."
  # Before the container is created, so a failed download leaves nothing behind.
  curl -fsSL "$BASE_URL/install.sh" -o "$tmp/install.sh"

  # ----- container -----
  say "Checking the Debian 12 image"
  pveam update >/dev/null || echo "Could not refresh the image list; using the current one." >&2
  image="$(pveam available --section system | awk 'index($2, "debian-12-standard") == 1 {print $2}' | sort -V | tail -n1)"
  [ -n "$image" ] || die "no Debian 12 image found."
  if ! pveam list "$TEMPLATE_STORAGE" | grep -qF -- "$image"; then
    pveam download "$TEMPLATE_STORAGE" "$image"
  fi

  say "Creating container $CTID ($CT_NAME) on storage $STORAGE"
  pct create "$CTID" "${TEMPLATE_STORAGE}:vztmpl/${image}" \
    --hostname "$CT_NAME" --ostype debian --unprivileged 1 --features nesting=1 \
    --cores "$CORES" --memory "$RAM_MB" --swap "$SWAP_MB" \
    --rootfs "${STORAGE}:${DISK_GB}" --net0 "$net" --nameserver "$CT_DNS" \
    --dev0 /dev/net/tun --onboot "$ONBOOT" --ssh-public-keys "$tmp/key" </dev/null
  created=1
  pct start "$CTID" </dev/null

  say "Waiting for the network"
  tries=0
  until pct exec "$CTID" -- getent hosts deb.debian.org </dev/null >/dev/null 2>&1; do
    tries=$((tries + 1))
    [ "$tries" -lt 30 ] || die "container $CTID has no working network or DNS after a minute."
    sleep 2
  done

  # ----- software -----
  # Passes on only the settings that were given, so the defaults live in install.sh.
  set -- UPGRADE=1
  for name in INSTALL_TAILSCALE INSTALL_CLAUDE INSTALL_HERDR INSTALL_GH INSTALL_GIT_IDENTITY \
    INSTALL_NODE INSTALL_WRANGLER NVM_VERSION NODE_VERSION FLEETTOP_HUB; do
    eval "value=\${$name:-}"
    # shellcheck disable=SC2154
    if [ -n "$value" ]; then set -- "$@" "$name=$value"; fi
  done
  pct exec "$CTID" -- env "$@" sh -s <"$tmp/install.sh"

  # ----- report -----
  ip="$(pct exec "$CTID" -- ip -4 -o addr show dev eth0 scope global </dev/null | awk '{sub("/.*", "", $4); print $4; exit}')"
  say "Done: container $CTID ($CT_NAME) at ${ip:-unknown address}"
  echo "    Log in:     ssh root@${ip:-<address>}"
  echo "    Host key:   $(pct exec "$CTID" -- ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub </dev/null | awk '{print $2}')"
  echo "    Then do the steps listed above in the container."
}

main
