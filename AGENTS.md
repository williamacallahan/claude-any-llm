# AGENTS.md

`claude-any-llm` is a published mirror of the POSIX `sh` launcher script from
`llm-inference-network` (`llm-gateway/scripts/claude-any-llm`), paired with the
standalone `install.sh` bootstrap script in this repository. The launcher's
behavioral tests live beside it in
`llm-gateway/backend/tests/unit/test_scripts/`. Edit the canonical launcher
script and republish with `llm-gateway/scripts/publish-claude-any-llm.sh`; do
not edit `claude-any-llm` here directly. `install.sh` is authored directly in
this repository.

## Test and verification doctrine

**1. Observable-boundary mandate, with an honest zero.** A test asserts
behavior at an observable boundary — this launcher's boundaries are exit
status, stderr/stdout text, the environment and argv it hands to `claude`, and
the files it writes (`~/.config/claude-llm/claude-any-llm/settings.json` and the
shared-state symlinks beside it).
Never assert on internals, and never assert on the text of the artifact under
test. If a change has no reachable boundary, write NO test. A manufactured
assertion is worse than none: it costs maintenance, blocks refactors, and
reports green for behavior nobody proved.

**2. Tautological-test ban.** A test that reads the source or config file whose
behavior it claims to prove, and asserts on that file's text, is banned. It
restates the implementation instead of exercising it, so it passes for a broken
script and fails for a correct rewrite. The only carve-out is a generated-output
gate, where the text *is* the contract — here that is the mirror drift check
(`--check-mirror` against the canonical bundle). The publisher inlines the
shared settings and headers, then compares the complete standalone bytes. Deciding question before committing any
test: **would it fail under a plausible regression implemented with different
text?** If no, delete it.

**3. Probes are not tests.** An agent self-check — running the script to see
what it does, or asserting the inverse of a mistake the agent just made — is a
probe. Probes are ephemeral: run them, read the output, delete them before
commit. Do not promote a probe into the suite to prove you fixed something;
that pins your own error's shape, not a contract anyone depends on. Committed
tests pin durable behavioral contracts only.

**4. Cheapest lane first.** Climb only as far as the change requires; stop at
the first lane that can actually catch the regression.

| Lane | Command | Proves |
| --- | --- | --- |
| 1. Parse | `sh -n claude-any-llm && sh -n install.sh` | Both scripts are valid POSIX `sh`. |
| 2. Lint | `shellcheck -s sh claude-any-llm install.sh` | No new shell defects. |
| 3. Drift | `~/Developer/git/llm-inference-network/llm-gateway/scripts/publish-claude-any-llm.sh --check-mirror ./claude-any-llm` | The mirror matches the tested standalone bundle byte for byte. |
| 4. Probe | `./claude-any-llm --model` (and other argv errors) | Pre-network argument handling, without credentials. Ephemeral — never commit. |
| 5. Behavior | in `llm-inference-network/llm-gateway/backend`: `uv run --quiet python -m pytest -q tests/unit/test_scripts/test_claude_any_llm_launcher.py tests/unit/test_scripts/test_claude_any_llm_catalog_window.py` | The launcher's committed contracts. New tests go here, never in this repo. |

Lane 2 runs with no exclusions: the one runtime-variable `. "$env_file"` source
statement carries an inline `# shellcheck source=/dev/null` directive in the script.

Lanes 1-4 need no credentials and no network. Anything past argument parsing
(catalog fetch, Doppler credential resolution, launching `claude`) requires the
gateway and a key, so it is not a local lane — it belongs to lane 5.
