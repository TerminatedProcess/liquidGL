#!/bin/bash
# connect-repo.sh <owner/repo>
# Generate a read-only deploy key, add it to the GitHub repo, and register the
# private key in Coolify. Prints the Coolify private_key_uuid on stdout.
# Idempotent: if a Coolify key named deploy-<repo> already exists, prints its uuid.
set -euo pipefail
OR="${1:?usage: connect-repo.sh <owner/repo>}"
REPO="${OR#*/}"
HERE="$(cd "$(dirname "$0")" && pwd)"
API="$HERE/coolify-api.sh"

# already registered in Coolify?
existing="$("$API" GET /security/keys 2>/dev/null \
  | python3 -c "import sys,json;print(next((k['uuid'] for k in json.load(sys.stdin) if k.get('name')=='deploy-$REPO'),''))" 2>/dev/null || true)"
if [ -n "${existing:-}" ]; then
  echo "$existing"; exit 0
fi

f="$(mktemp -u)"
ssh-keygen -t ed25519 -f "$f" -N '' -C "coolify-$REPO" >/dev/null
# Remove any stale coolify-deploy keys on GitHub first. We only reach this point
# when no matching Coolify key exists, so any prior 'coolify-deploy' GitHub key is
# orphaned (its private half is gone). Deleting them keeps the repo to a single
# current key instead of accumulating one per re-run — GitHub dedups on key
# material, not title, so a fresh keypair would otherwise pile up.
for kid in $(gh api "repos/$OR/keys" --jq '.[] | select(.title=="coolify-deploy") | .id' 2>/dev/null); do
  gh api --method DELETE "repos/$OR/keys/$kid" >/dev/null 2>&1 || true
done
# add to GitHub as read-only deploy key
gh api --method POST "repos/$OR/keys" -f title='coolify-deploy' -f key="$(cat "$f.pub")" -F read_only=true >/dev/null 2>&1 \
  || echo "note: GitHub deploy-key add failed" >&2
body="$(python3 -c "import json;print(json.dumps({'name':'deploy-$REPO','description':'read-only deploy key for $OR','private_key':open('$f').read()}))")"
uuid="$("$API" POST /security/keys "$body" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("uuid",""))')"
shred -u "$f" "$f.pub" 2>/dev/null || rm -f "$f" "$f.pub"
[ -n "$uuid" ] || { echo "ERROR: Coolify key registration failed" >&2; exit 1; }
echo "$uuid"
