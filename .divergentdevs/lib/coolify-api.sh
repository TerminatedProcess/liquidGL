#!/bin/bash
# coolify-api.sh — call the Coolify API on the VPS via SSH->localhost.
#
# Vendored into this repo so the installer carries its own tools (see lib/README.md).
# The panel is tunnel-only (direct ports firewalled), so we curl it from inside the
# box over SSH.
#
# Usage:
#   lib/coolify-api.sh GET    /projects
#   lib/coolify-api.sh POST   /projects '{"name":"x"}'
#   lib/coolify-api.sh PATCH  /applications/<uuid> @/path/to/body.json
#   lib/coolify-api.sh DELETE /applications/<uuid>
#
# The response body goes to stdout either way. **The exit code reflects the HTTP
# status**: 0 for 2xx/3xx, 1 for >=400, with a one-line reason on stderr.
#
# That matters more than it looks. Both upstream copies of this script exited 0
# whatever Coolify answered, so `api PATCH … >/dev/null && echo "patched ✓"` printed
# success on a *refused* patch. We hit exactly that: a PATCH carrying
# `docker_compose_location` at a `build_pack: dockerfile` app is rejected outright,
# the drift stayed put, and the log said it had been fixed. Checking the body shape
# instead ("does it contain a uuid?") is not a substitute — plenty of legitimate
# GETs return a bare list or an object with no uuid in it.
#
# Env overrides: COOLIFY_SSH_KEY (default ~/.ssh/divergentdevs_hetzner),
#                COOLIFY_HOST (default debian@15.204.218.117),
#                COOLIFY_API_TOKEN (skips the vault entirely — how the invoker
#                  injects it, and the `{ from: platform }` grant in project.yaml),
#                COOLIFY_VAULT_KEY (default coolify-api-token),
#                SOPS_VAULT (default ~/.config/sops/vault.yaml)
set -uo pipefail
METHOD="${1:?usage: coolify-api.sh METHOD /path [jsonbody|@file|@-]}"
P="${2:?usage: coolify-api.sh METHOD /path [jsonbody|@file|@-]}"
BODY="${3:-}"
# `@-` reads the body from stdin, `@/path` from a file. Use either for bodies
# containing secrets, so values never appear in any process's argv.
if [ "$BODY" = "@-" ]; then
  BODY="$(cat)"
elif [ "${BODY#@}" != "$BODY" ]; then
  BODY="$(cat "${BODY#@}")"
fi
KEY="${COOLIFY_SSH_KEY:-$HOME/.ssh/divergentdevs_hetzner}"
HOST="${COOLIFY_HOST:-debian@15.204.218.117}"
VKEY="${COOLIFY_VAULT_KEY:-coolify-api-token}"
VAULT="${SOPS_VAULT:-$HOME/.config/sops/vault.yaml}"

# Token: environment first (an injected run), then the desktop SOPS vault. No
# agent-vault fallback — that store is retired and its write silently no-ops, which
# turned "token missing" into an empty Bearer and a baffling 401.
B="${COOLIFY_API_TOKEN:-}"
if [ -z "$B" ] && command -v sops >/dev/null 2>&1 && [ -f "$VAULT" ]; then
  B="$(sops -d --extract "[\"${VKEY}\"]" "$VAULT" 2>/dev/null || true)"
fi
[ -n "$B" ] || {
  echo "coolify-api.sh: no token — set COOLIFY_API_TOKEN or add '$VKEY' to $VAULT" >&2
  exit 1
}

# ── the remote call ──────────────────────────────────────────────────────────────
# NOTHING is interpolated into the remote command. The script below is a fixed
# string; the token, method, path and body all arrive as stdin lines and become
# shell *variables* on the far side. Three separate bugs live in the alternative:
#
#   1. `&` in a query string is a shell metacharacter. With the path pasted into
#      the command, `?uuid=X&force=true` is truncated at the `&` and the rest runs
#      as separate commands — so `force`, `delete_volumes`, `docker_cleanup` and
#      `delete_connected_networks` were silently never sent. (Verified: `sh -c
#      "echo A?x=1&y=2"` prints `A?x=1`.) Both upstream copies of this script have
#      this bug, which is the real reason a teardown "ignored" delete_volumes.
#   2. Anything interpolated is an injection point. `ssh host VAR="$v" bash -s`
#      does not preserve local quoting — ssh joins argv with spaces and the remote
#      re-parses — so a `;` in an interpolated value runs a command on the VPS.
#   3. `-H "Authorization: Bearer $TOK"` puts the token in curl's **argv**, which
#      is world-readable in the VPS process table. It goes in a 600 curl config
#      file instead.
#
# The config value MUST be quoted. Verified against curl 7.88.1 on the VPS:
# `header = Authorization: Bearer <tok>` gives 401 and `header = "Authorization:
# Bearer <tok>"` gives 200 — an unquoted value is not taken to end of line the way
# the docs read. Hence the sed escape of `"` and `\` (POSIX, not a bashism, because
# the remote shell is not ours to assume).
#
# `-w` appends the status after a marker, because the body may not end in a newline.
REMOTE_SCRIPT='
set -u
read -r TOK; read -r M; read -r P; read -r B64
umask 077
cfg=$(mktemp); out=$(mktemp); body=""
esc=$(printf "%s" "$TOK" | sed "s/[\\\\\"]/\\\\&/g")
printf "header = \"Authorization: Bearer %s\"\n" "$esc" > "$cfg"
if [ -n "$B64" ]; then
  body=$(mktemp)
  printf "%s" "$B64" | base64 -d > "$body"
  printf "header = \"Content-Type: application/json\"\ndata = \"@%s\"\n" "$body" >> "$cfg"
fi
code=$(curl -s -K "$cfg" -o "$out" -w "%{http_code}" -X "$M" "http://localhost:8000/api/v1$P")
cat "$out"
printf "\n__HTTP__%s" "$code"
rm -f "$cfg" "$out"
[ -n "$body" ] && rm -f "$body"
exit 0
'
# The script goes as the remote *command*, leaving stdin free for the payload.
RAW="$({ printf '%s\n%s\n%s\n' "$B" "$METHOD" "$P"
         if [ -n "$BODY" ]; then printf '%s' "$BODY" | base64 -w0; fi
         printf '\n'
       } | ssh -i "$KEY" "$HOST" "$REMOTE_SCRIPT")"
SSH_RC=$?

CODE="${RAW##*__HTTP__}"
BODY_OUT="${RAW%$'\n'__HTTP__*}"
# No marker back at all => we never reached curl (ssh died, host unreachable).
if [ "$CODE" = "$RAW" ]; then
  printf '%s' "$RAW"
  echo "coolify-api.sh: $METHOD $P — no HTTP status returned (ssh exit $SSH_RC; host unreachable?)" >&2
  exit 1
fi

printf '%s' "$BODY_OUT"
case "$CODE" in
  2??|3??) exit 0 ;;
  *)
    echo "coolify-api.sh: $METHOD $P -> HTTP $CODE" >&2
    exit 1
    ;;
esac
