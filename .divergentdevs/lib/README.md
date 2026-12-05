# `.divergentdevs/lib/` — the installer's own tools

These are **vendored copies**, deliberately. The `divergentdevs-installer` contract
asks an installer to carry the tools it needs rather than reach into the operator's
machine for them: `rfullinstall` broke on 2026-08-21 because a curator run dropped a
skill symlink, and a self-contained installer is immune to that. They also have to
travel with the repo, because the installer is meant to run on the VPS, where the
skills vault does not exist.

**Tools yes, secrets never.** Nothing here holds a credential. Every secret is read
from the environment at run time, or from the SOPS vault on the operator's machine —
see `../project.yaml` (`secrets:`).

| File | Provenance |
|---|---|
| `connect-repo.sh` | verbatim copy of `coolify-app-publish/bin/connect-repo.sh` |
| `add-tunnel-host.sh` | verbatim copy of `coolify-app-publish/bin/add-tunnel-host.sh` |
| `remove-tunnel-host.sh` | copied from touchstay-spec (the skill has no master copy) |
| `coolify-api.sh` | **reconciled**, not a copy — see below (copied from touchstay-spec, 2026-12-05) |

The skill's master copy of `coolify-api.sh` and the one in
`coolify-project-cards/scripts/` had already drifted apart from each other. This copy
takes the better half of each and drops one hazard:

- streams the bearer token as the first **stdin** line (from the skill copy) so it
  never lands in the VPS process table or sshd logs — the cards copy interpolated it
  into the remote command;
- supports `@/path/to/body.json` (from the cards copy) as well as `@-`, so a body
  containing secrets never appears in argv either;
- **the HTTP status becomes the exit code** (2xx/3xx → 0, anything ≥400 → 1) with the
  body still on stdout. Both upstreams exit 0 whatever Coolify answers, so
  `api PATCH … >/dev/null && echo "patched ✓"` printed success on a *refused* patch —
  which is exactly how a silently-rejected config change looked like a working one;
- **nothing is interpolated into the remote command.** Token, method, path and body all
  arrive as stdin lines. This is not only about injection: `&` in a query string is a
  shell metacharacter, so with the path pasted in, `?uuid=X&force=true` was truncated
  at the `&` — which is the real reason a teardown appeared to "ignore"
  `delete_volumes`, `docker_cleanup` and `delete_connected_networks`. It never got them;
- **the bearer never reaches an argv.** It goes into a 600-mode curl config file on the
  VPS (`-K`), because `-H "Authorization: Bearer $TOK"` is world-readable in the VPS
  process table. The config value must be **quoted** — verified against curl 7.88.1
  there, the unquoted form silently 401s;
- **no `agent-vault` fallback.** That store is retired and its write silently
  no-ops, so the fallback turned "token missing" into an empty `Bearer` and a
  baffling 401. It now fails with a message naming the vault key;
- honours `COOLIFY_API_TOKEN` from the environment, for a run where the invoker
  injects secrets instead of there being a vault to read.

`connect-repo.sh` calls `$HERE/coolify-api.sh`, which is why that file has to sit
beside it rather than being resolved from elsewhere.

## Keeping these in sync

There is no sync script, on purpose — a blind re-copy would silently undo the
`coolify-api.sh` reconciliation above. If the skill's helpers change in a way that
matters here, diff and reconcile by hand:

```bash
for f in connect-repo.sh add-tunnel-host.sh; do
  diff -u "$HOME/.config/fish/claude-skills/coolify-app-publish/bin/$f" ".divergentdevs/lib/$f"
done
```

`coolify-api.sh` is in that loop too, but expect differences — it is reconciled, not
copied, and it is now *ahead* of both upstreams on the exit-code fix below. Pushing it
back up to the skill and to `coolify-project-cards/scripts/` would make this a genuine
vendor again; until then this copy is the correct one.

Don't try `DD_LIB=…/coolify-app-publish/bin` to compare: the skill's `bin/` has no
`remove-tunnel-host.sh`, so an uninstall or `--recreate` fails its preflight. Diff the
files directly instead.
