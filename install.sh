#!/bin/sh
# One-line installer. Run as root on a Proxmox VE host:
#
#   curl -fsSL https://raw.githubusercontent.com/masterde/proxmox-agent-box/main/install.sh | sh
#
# Downloads debian-12-base.sh and runs it. Settings go before "sh", for example:
#   curl -fsSL .../install.sh | CT_NAME=my-agent CORES=2 sh
set -eu

# In a function, so a download that is cut short runs nothing.
main() {
  base_url="${BASE_URL:-https://raw.githubusercontent.com/masterde/proxmox-agent-box/main}"
  script="$(mktemp)"
  trap 'rm -f "$script"' EXIT
  trap 'exit 130' INT TERM
  curl -fsSL "$base_url/debian-12-base.sh" -o "$script"
  # Standard input is this script, so questions are read from the terminal instead.
  if (: </dev/tty) 2>/dev/null; then
    bash "$script" </dev/tty
  else
    bash "$script" </dev/null
  fi
}

main
