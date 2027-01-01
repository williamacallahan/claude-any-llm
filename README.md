# claude-any-llm

Run Claude Code and Pi on any model served by an LLM gateway that speaks the
standard Anthropic Messages and OpenAI Chat Completions APIs.

## Quick install

`install.sh` installs the official Claude Code (`https://claude.ai/install.sh`),
the official Pi (`https://pi.dev/install.sh`) and the `claude-any-llm` launcher.
It adds your gateway to `~/.pi/agent/models.json` and sets up `zsh` and `bash`
aliases: `claude-gw`, `claude-any-llm` and `pi-gw`, plus `claude` and `pi` unless
you pass `--no-default-aliases`.

```sh
curl -fsSL https://raw.githubusercontent.com/williamacallahan/claude-any-llm/main/install.sh | sh -s -- \
  --gateway-url https://llm-gateway.example.com \
  --claude-model your-model \
  --pi-model your-model
```

Then put your key in `~/.config/claude-llm/claude-any-llm.env` (`chmod 600`):

```sh
LLM_GATEWAY_API_KEY=your-key
```

Run `install.sh --help` for every option.

### Keep the key in Infisical instead

Add these options, then sign in with `infisical login`. The key is read from
Infisical each time you start `claude` or `pi` and is never written to disk.

```sh
  --infisical-domain https://infisical.example.com \
  --infisical-project-id YOUR_PROJECT_ID \
  --infisical-path /your-machine
```

### Model limits in Pi

Pi assumes a 128,000-token context window and 16,384 output tokens. If your
models allow more, pass `--pi-context-window` and `--pi-max-tokens`.

## Web search

Web search works in both tools with no setup, as long as your gateway runs
Anthropic's standard `web_search` server tool.

- **Claude Code** uses its built-in WebSearch tool.
- **Pi** has no search of its own, so the installer adds a `web_search` tool that
  sends the same standard request.

### Use a different search provider (optional)

- **Claude Code:** add your provider's MCP server with `claude mcp add`, then turn
  off the built-in tool by adding `"WebSearch"` to `permissions.deny` in
  `~/.claude/settings.json`.
- **Pi:** install any Pi extension that provides a `web_search` tool. The one added
  here steps aside for it. To leave search out entirely, pass
  `--skip-pi-web-search`.

## Install the launcher only

```sh
curl -fsSL -o ~/.local/bin/claude-any-llm \
  https://raw.githubusercontent.com/williamacallahan/claude-any-llm/main/claude-any-llm
chmod +x ~/.local/bin/claude-any-llm
```

Your gateway must list its models at `/v1/models` with their context and output
limits; the launcher refuses a model without them. It uses
`deepseek/deepseek-v4.1-flash` unless you choose another model. The launcher:

- reads model details from your gateway instead of restating them;
- applies the published context and output limits to Claude Code;
- shows the selected model's pricing, reasoning levels, and capabilities;
- accepts `-m`/`--model` to select another gateway model;
- runs Claude Code with its own `CLAUDE_CONFIG_DIR`, `~/.config/claude-llm/claude-any-llm/`, whose transcripts, history, `.claude.json`, plans, skills, plugins, and peer session registry link back to the shared `~/.claude`, so `/resume` and history stay shared with plain `claude`;
- rebuilds that directory's private `settings.json` each launch from the shared settings minus `model` and `effortLevel`, so an in-session `/model` or `/effort` pick persists there and is reused on the next launch, and never edits the shared `~/.claude/settings.json`; and
- prints the authoritative gateway session cost, request count, token totals, and cache-read portion on exit, including Ctrl-C exits.

Credentials and gateway URL are resolved in this order:

1. `ANTHROPIC_AUTH_TOKEN` / `ANTHROPIC_API_KEY` and `ANTHROPIC_BASE_URL` already in the environment;
2. `~/.config/claude-llm/claude-any-llm.env` (or `CLAUDE_LLM_ENV_FILE`);
3. `LLM_GATEWAY_DEV_API_KEY` and `LLM_GATEWAY_DEV_URL` in the Doppler config `personal/dev`, if you use Doppler.

Examples:

```sh
claude-any-llm
claude-any-llm --model stealth/ox-alpha
claude-any-llm --model qwen3.6-plus --verbose
```

Claude Code's `/usage` remains a client estimate for custom models. The `Gateway actual:` line printed after the session is the gateway's persisted provider-resolved ledger.

## Development

`claude-any-llm` is a published copy; its source and tests live in
`llm-inference-network/llm-gateway/scripts/`. Publish changes with
`publish-claude-any-llm.sh` there instead of editing it here. `install.sh` is
written in this repository.
