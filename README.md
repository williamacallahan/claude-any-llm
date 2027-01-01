# claude-any-llm

Gateway-backed `claude-any-llm` launcher: run Claude Code against any model the
development Squirrel gateway publishes in its compatibility catalog.

Canonical source: `llm-inference-network/llm-gateway/scripts/claude-any-llm`
(tests live beside it in `llm-gateway/backend/tests/unit/test_scripts/`). This
repo is the published copy; sync it with
`llm-gateway/scripts/publish-claude-any-llm.sh` from that repo — do not edit
the script here directly.

## Quick Install (Claude Code + Pi + Gateway Aliases)

`install.sh` installs official Claude Code (`https://claude.ai/install.sh`),
official Pi (`https://pi.dev/install.sh`), and the `claude-any-llm` launcher,
merges your gateway provider into `~/.pi/agent/models.json`, writes a shared
POSIX helper at `~/.config/claude-any-llm/shell.sh`, and wires idempotent
`zsh` and `bash` aliases (`claude-gw`, `claude-any-llm`, `pi-gw`, plus
`claude` and `pi` unless `--no-default-aliases` is passed).

### With Infisical secret injection

```sh
curl -fsSL https://raw.githubusercontent.com/williamacallahan/claude-any-llm/main/install.sh | sh -s -- \
  --gateway-url https://api.llm-gateway.example.com \
  --infisical-domain https://infisical.example.com \
  --infisical-project-id YOUR_PROJECT_ID \
  --infisical-env prod \
  --infisical-path /your-machine \
  --pi-models deepseek/deepseek-v4.1-flash,qwen3.8-flash \
  --user-id you:your-machine
```

### Standalone (env file or exported env var)

```sh
curl -fsSL https://raw.githubusercontent.com/williamacallahan/claude-any-llm/main/install.sh | sh -s -- \
  --gateway-url https://api.llm-gateway.example.com \
  --pi-models deepseek/deepseek-v4.1-flash,qwen3.8-flash
```

Pi assumes a 1,048,576-token context window and 131,072 output tokens for every
listed model. For models with smaller limits, pass the smallest values your
gateway publishes as `--pi-context-window` and `--pi-max-tokens`; otherwise Pi
compacts too late and the model rejects the prompt.

Pi has no web search of its own. Pass `--pi-web-search` to let it search through a
gateway that runs searches for Chat Completions requests with `web_search_options`.

Pass `--help` to inspect all flags (`--key-var`, `--claude-model`, `--pi-provider`,
`--pi-model`, `--no-default-aliases`, `--skip-*`, and `--dry-run`).

## Install Launcher Only

```sh
curl -fsSL -o ~/.local/bin/claude-any-llm \
  https://raw.githubusercontent.com/williamacallahan/claude-any-llm/main/claude-any-llm
chmod +x ~/.local/bin/claude-any-llm
```

The default model is `deepseek/deepseek-v4.1-flash` through the development Squirrel gateway: DeepSeek V4.1 Flash on OpenRouter, sent with the gateway's OpenRouter sub-provider order for that model. The launcher:

- reads the live gateway compatibility catalog instead of restating model metadata;
- applies the published context and output limits to Claude Code;
- shows the selected model's pricing, reasoning levels, and capabilities;
- accepts `-m`/`--model` to select another gateway model;
- runs Claude Code with its own `CLAUDE_CONFIG_DIR`, `~/.config/claude-llm/claude-any-llm/`, whose transcripts, history, `.claude.json`, plans, skills, plugins, and peer session registry link back to the shared `~/.claude`, so `/resume` and history stay shared with plain `claude`;
- rebuilds that directory's private `settings.json` each launch from the shared settings minus `model` and `effortLevel`, so an in-session `/model` or `/effort` pick persists there and is reused on the next launch, and never edits the shared `~/.claude/settings.json`; and
- prints the authoritative gateway session cost, request count, token totals, and cache-read portion on exit, including Ctrl-C exits.

Credentials and gateway URL are resolved in this order:

1. `ANTHROPIC_AUTH_TOKEN` / `ANTHROPIC_API_KEY` and `ANTHROPIC_BASE_URL` already in the environment;
2. `~/.config/claude-llm/claude-any-llm.env` (or `CLAUDE_LLM_ENV_FILE`);
3. `LLM_GATEWAY_DEV_API_KEY` and `LLM_GATEWAY_DEV_URL` from Doppler `personal/dev`.

Examples:

```sh
claude-any-llm
claude-any-llm --model stealth/ox-alpha
claude-any-llm --model qwen3.6-plus --verbose
```

Claude Code's `/usage` remains a client estimate for custom models. The `Gateway actual:` line printed after the session is the gateway's persisted provider-resolved ledger.
