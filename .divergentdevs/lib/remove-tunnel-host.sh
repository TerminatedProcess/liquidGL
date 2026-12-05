#!/bin/bash
# remove-tunnel-host.sh <hostname>
# Remove a Cloudflare Tunnel ingress hostname from the VPS and restart cloudflared.
# The mirror of add-tunnel-host.sh; idempotent.
#
# There is no copy of this in the coolify-app-publish skill (it only has the `add`
# half) — the logic is lifted from coolify-project-cards' onboarding/delete.sh.
#
# Why remove it at all, rather than leave it "for reuse": an ingress that survives a
# teardown makes the NEXT install an overlay — add-tunnel-host.sh finds the hostname
# already present, prints "ingress already present", and the first-run path is never
# exercised. A teardown exists to produce a clean slate.
#
# The DNS half is deliberately NOT removed: `cloudflared tunnel route dns` has no
# delete, and the SOPS cloudflare-api-token cannot manage DNS records (the
# dns_records endpoint returns a 10000 auth error). A leftover CNAME is harmless — it
# points at the tunnel, which serves its 404 catch-all once the ingress is gone, and
# the next install's route-dns call is idempotent.
set -euo pipefail
HOST="${1:?usage: remove-tunnel-host.sh <hostname>}"
KEY="${DD_SSH_KEY:-$HOME/.ssh/divergentdevs_hetzner}"
VPS="${DD_VPS:-debian@15.204.218.117}"

read -r -d '' PY <<'PYEOF' || true
import sys, re
path, host = sys.argv[1], sys.argv[2]
data = open(path).read()
if f"hostname: {host}" not in data:
    print("ingress not present"); sys.exit(0)
out, lines, i = [], data.splitlines(), 0
while i < len(lines):
    if re.match(rf"^\s*-\s*hostname:\s*{re.escape(host)}\s*$", lines[i]):
        i += 1
        # swallow the entry's indented body up to the next list item
        while i < len(lines) and re.match(r"^\s+\S", lines[i]) and not re.match(r"^\s*-\s", lines[i]):
            i += 1
        continue
    out.append(lines[i]); i += 1
open(path, "w").write("\n".join(out) + "\n")
print("ingress removed")
PYEOF

B64="$(printf '%s' "$PY" | base64 -w0)"
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new "$VPS" "
  set -e
  echo '$B64' | base64 -d > /tmp/_ddrmingress.py
  sudo cp /etc/cloudflared/config.yml /etc/cloudflared/config.yml.bak
  sudo python3 /tmp/_ddrmingress.py /etc/cloudflared/config.yml '$HOST'
  rm -f /tmp/_ddrmingress.py
  sudo systemctl restart cloudflared && echo 'cloudflared restarted'
"
