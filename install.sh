#!/bin/sh
# install.sh — Install Claude Code, Pi, and the claude-any-llm launcher with
# zsh and bash aliases for an OpenAI/Anthropic-compatible LLM gateway (with
# optional Infisical secret injection).
#
# Strict POSIX sh: compatible with dash, macOS bash 3.2, bash, and zsh.
set -eu

CLAUDE_INSTALLER_URL="${CLAUDE_INSTALLER_URL:-https://claude.ai/install.sh}"
PI_INSTALLER_URL="${PI_INSTALLER_URL:-https://pi.dev/install.sh}"
LAUNCHER_URL="${LAUNCHER_URL:-https://raw.githubusercontent.com/williamacallahan/claude-any-llm/main/claude-any-llm}"

GATEWAY_URL="${GATEWAY_URL:-}"
INFISICAL_DOMAIN="${INFISICAL_DOMAIN:-}"
INFISICAL_PROJECT_ID="${INFISICAL_PROJECT_ID:-}"
INFISICAL_ENV="${INFISICAL_ENV:-prod}"
INFISICAL_PATH="${INFISICAL_PATH:-/}"
GATEWAY_KEY_VAR="${GATEWAY_KEY_VAR:-LLM_GATEWAY_API_KEY}"
CLAUDE_GATEWAY_MODEL="${CLAUDE_GATEWAY_MODEL:-deepseek/deepseek-v4.1-flash}"
PI_GATEWAY_PROVIDER="${PI_GATEWAY_PROVIDER:-llm-gateway}"
PI_GATEWAY_MODEL="${PI_GATEWAY_MODEL:-deepseek/deepseek-v4.1-flash}"
PI_GATEWAY_MODELS="${PI_GATEWAY_MODELS:-}"
PI_CONTEXT_WINDOW="${PI_CONTEXT_WINDOW:-}"
PI_MAX_TOKENS="${PI_MAX_TOKENS:-}"
GATEWAY_USER_ID="${GATEWAY_USER_ID:-}"

NO_DEFAULT_ALIASES=false
SKIP_PI_WEB_SEARCH=false
SKIP_CLAUDE=false
SKIP_PI=false
SKIP_LAUNCHER=false
SKIP_INFISICAL=false
SKIP_PI_CONFIG=false
SKIP_SHELL_RC=false
DRY_RUN=false

usage() {
  cat <<'EOF'
Usage: install.sh [options]

Install Claude Code, Pi, and claude-any-llm, configure Pi's models.json, and
write shared zsh/bash aliases and functions for gateway credential injection.

Options:
  --gateway-url URL             Gateway base URL (e.g. https://api.llm-gateway.example.com)
  --infisical-domain URL        Self-hosted Infisical origin (e.g. https://infisical.example.com)
  --infisical-project-id ID     Infisical project ID for infisical run injection
  --infisical-env SLUG          Infisical environment slug (default: prod)
  --infisical-path PATH         Infisical folder path (default: /)
  --key-var NAME                Environment variable holding the API key (default: LLM_GATEWAY_API_KEY)
  --claude-model ID             Default model for claude-gw (default: deepseek/deepseek-v4.1-flash)
  --pi-provider ID              Provider ID in Pi models.json (default: llm-gateway)
  --pi-model ID                 Default model for pi-gw (default: deepseek/deepseek-v4.1-flash)
  --pi-models CSV               Additional comma-separated model IDs for Pi models.json
  --pi-context-window TOKENS    Context window for every listed model (default: Pi's own, 128000)
  --pi-max-tokens TOKENS        Output limit for every listed model (default: Pi's own, 16384)
  --user-id LABEL               Optional X-User-ID header value for Claude and Pi
  --no-default-aliases          Define only claude-gw, claude-any-llm, and pi-gw (leave claude/pi unaliased)
  --skip-claude                 Skip installing Claude Code
  --skip-pi                     Skip installing Pi
  --skip-launcher               Skip installing ~/.local/bin/claude-any-llm
  --skip-infisical              Skip installing the Infisical CLI
  --skip-pi-config              Skip updating ~/.pi/agent/models.json
  --skip-pi-web-search          Do not give Pi a web_search tool
  --skip-shell-rc               Skip updating ~/.zshrc, ~/.bashrc, and ~/.bash_profile
  --claude-installer-url URL    Override Claude Code installer URL
  --pi-installer-url URL        Override Pi installer URL
  --launcher-url URL            Override claude-any-llm launcher download URL
  --dry-run                     Print actions without modifying the system
  -h, --help                    Show this help message
EOF
}

say() {
  printf 'install.sh: %s\n' "$*" >&2
}

die() {
  code=$1
  shift
  say "$*"
  exit "$code"
}

require_value() {
  [ "$#" -ge 2 ] || die 64 "option $1 requires a value"
  [ -n "$2" ] || die 64 "option $1 requires a non-empty value"
}

validate_url() {
  label=$1
  val=$2
  case "$val" in
    http://?* | https://?*) ;;
    *) die 64 "$label must start with http:// or https://" ;;
  esac
  # Reject whitespace, control characters, quotes, and backslashes.
  printf '%s' "$val" | LC_ALL=C awk '
    {
      if (length($0) == 0) exit 1
      for (i = 1; i <= length($0); i++) {
        c = substr($0, i, 1)
        if (c <= " " || c == "\177" || c == "\042" || c == "\047" || c == "\\") exit 1
      }
    }
    END { if (NR != 1) exit 1 }
  ' || die 64 "$label contains invalid characters"
}

validate_slug() {
  label=$1
  val=$2
  case "$val" in
    "" | *[!A-Za-z0-9_-]*) die 64 "$label must contain only ASCII letters, digits, underscores, and hyphens" ;;
  esac
}

validate_path() {
  label=$1
  val=$2
  case "$val" in
    /*) ;;
    *) die 64 "$label must start with /" ;;
  esac
  case "$val" in
    *[!A-Za-z0-9_/-]*) die 64 "$label contains invalid characters" ;;
  esac
}

validate_key_var() {
  val=$1
  case "$val" in
    "" | [0-9]* | *[!A-Za-z0-9_]*)
      die 64 "--key-var '$val' is not a valid POSIX shell identifier" ;;
    PATH | IFS | HOME | ENV | BASH_ENV | SHELL | PWD | OLDPWD | USER | LOGNAME | TERM | LANG | LC_ALL | NODE_OPTIONS | LD_* | DYLD_* | CLAUDE_ANY_LLM_* | ANTHROPIC_* | PI_*)
      die 64 "--key-var '$val' is a reserved variable name" ;;
  esac
}

validate_model_id() {
  label=$1
  val=$2
  case "$val" in
    "" | *[!A-Za-z0-9._:/+-]*)
      die 64 "$label '$val' contains invalid characters" ;;
  esac
}

validate_token_count() {
  label=$1
  val=$2
  case "$val" in
    0* | *[!0-9]*) die 64 "$label must be a positive whole number of tokens" ;;
  esac
}

validate_user_id() {
  val=$1
  printf '%s' "$val" | LC_ALL=C awk '
    {
      for (i = 1; i <= length($0); i++) {
        c = substr($0, i, 1)
        if (c < " " || c >= "\177" || c == "\042" || c == "\047" || c == "\\") exit 1
      }
    }
    END { if (NR != 1) exit 1 }
  ' || die 64 "--user-id contains invalid characters"
}

sh_quote() {
  _sq=$(printf '%sx' "$1" | LC_ALL=C sed "s/'/'\\\\''/g")
  printf "'%s'" "${_sq%x}"
  unset _sq
}

normalize_gateway_origin() {
  _gw=${1%/}
  while [ "${_gw%/}" != "$_gw" ]; do
    _gw=${_gw%/}
  done
  case "$_gw" in
    */v1) _gw=${_gw%/v1} ;;
  esac
  while [ "${_gw%/}" != "$_gw" ]; do
    _gw=${_gw%/}
  done
  printf '%s' "$_gw"
  unset _gw
}

normalize_infisical_domain() {
  _dom=${1%/}
  while [ "${_dom%/}" != "$_dom" ]; do
    _dom=${_dom%/}
  done
  case "$_dom" in
    */api) _dom=${_dom%/api} ;;
  esac
  printf '%s' "$_dom"
  unset _dom
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --gateway-url) require_value "$@"; GATEWAY_URL=$2; shift 2 ;;
    --gateway-url=*) GATEWAY_URL=${1#*=}; shift ;;
    --infisical-domain) require_value "$@"; INFISICAL_DOMAIN=$2; shift 2 ;;
    --infisical-domain=*) INFISICAL_DOMAIN=${1#*=}; shift ;;
    --infisical-project-id) require_value "$@"; INFISICAL_PROJECT_ID=$2; shift 2 ;;
    --infisical-project-id=*) INFISICAL_PROJECT_ID=${1#*=}; shift ;;
    --infisical-env) require_value "$@"; INFISICAL_ENV=$2; shift 2 ;;
    --infisical-env=*) INFISICAL_ENV=${1#*=}; shift ;;
    --infisical-path) require_value "$@"; INFISICAL_PATH=$2; shift 2 ;;
    --infisical-path=*) INFISICAL_PATH=${1#*=}; shift ;;
    --key-var) require_value "$@"; GATEWAY_KEY_VAR=$2; shift 2 ;;
    --key-var=*) GATEWAY_KEY_VAR=${1#*=}; shift ;;
    --claude-model) require_value "$@"; CLAUDE_GATEWAY_MODEL=$2; shift 2 ;;
    --claude-model=*) CLAUDE_GATEWAY_MODEL=${1#*=}; shift ;;
    --pi-provider) require_value "$@"; PI_GATEWAY_PROVIDER=$2; shift 2 ;;
    --pi-provider=*) PI_GATEWAY_PROVIDER=${1#*=}; shift ;;
    --pi-model) require_value "$@"; PI_GATEWAY_MODEL=$2; shift 2 ;;
    --pi-model=*) PI_GATEWAY_MODEL=${1#*=}; shift ;;
    --pi-models) require_value "$@"; PI_GATEWAY_MODELS=$2; shift 2 ;;
    --pi-models=*) PI_GATEWAY_MODELS=${1#*=}; shift ;;
    --pi-context-window) require_value "$@"; PI_CONTEXT_WINDOW=$2; shift 2 ;;
    --pi-context-window=*) PI_CONTEXT_WINDOW=${1#*=}; shift ;;
    --pi-max-tokens) require_value "$@"; PI_MAX_TOKENS=$2; shift 2 ;;
    --pi-max-tokens=*) PI_MAX_TOKENS=${1#*=}; shift ;;
    --user-id) require_value "$@"; GATEWAY_USER_ID=$2; shift 2 ;;
    --user-id=*) GATEWAY_USER_ID=${1#*=}; shift ;;
    --skip-pi-web-search) SKIP_PI_WEB_SEARCH=true; shift ;;
    --no-default-aliases) NO_DEFAULT_ALIASES=true; shift ;;
    --skip-claude) SKIP_CLAUDE=true; shift ;;
    --skip-pi) SKIP_PI=true; shift ;;
    --skip-launcher) SKIP_LAUNCHER=true; shift ;;
    --skip-infisical) SKIP_INFISICAL=true; shift ;;
    --skip-pi-config) SKIP_PI_CONFIG=true; shift ;;
    --skip-shell-rc) SKIP_SHELL_RC=true; shift ;;
    --claude-installer-url) require_value "$@"; CLAUDE_INSTALLER_URL=$2; shift 2 ;;
    --claude-installer-url=*) CLAUDE_INSTALLER_URL=${1#*=}; shift ;;
    --pi-installer-url) require_value "$@"; PI_INSTALLER_URL=$2; shift 2 ;;
    --pi-installer-url=*) PI_INSTALLER_URL=${1#*=}; shift ;;
    --launcher-url) require_value "$@"; LAUNCHER_URL=$2; shift 2 ;;
    --launcher-url=*) LAUNCHER_URL=${1#*=}; shift ;;
    --dry-run) DRY_RUN=true; shift ;;
    -h | --help) usage; exit 0 ;;
    *) die 64 "unknown option: $1 (try --help)" ;;
  esac
done

validate_url "--claude-installer-url" "$CLAUDE_INSTALLER_URL"
validate_url "--pi-installer-url" "$PI_INSTALLER_URL"
validate_url "--launcher-url" "$LAUNCHER_URL"
validate_key_var "$GATEWAY_KEY_VAR"
validate_slug "--infisical-env" "$INFISICAL_ENV"
validate_path "--infisical-path" "$INFISICAL_PATH"
validate_slug "--pi-provider" "$PI_GATEWAY_PROVIDER"
validate_model_id "--claude-model" "$CLAUDE_GATEWAY_MODEL"
validate_model_id "--pi-model" "$PI_GATEWAY_MODEL"
validate_token_count "--pi-context-window" "$PI_CONTEXT_WINDOW"
validate_token_count "--pi-max-tokens" "$PI_MAX_TOKENS"

GATEWAY_ORIGIN=""
if [ -n "$GATEWAY_URL" ]; then
  validate_url "--gateway-url" "$GATEWAY_URL"
  GATEWAY_ORIGIN=$(normalize_gateway_origin "$GATEWAY_URL")
  validate_url "--gateway-url" "$GATEWAY_ORIGIN"
fi

if [ -n "$INFISICAL_DOMAIN" ]; then
  validate_url "--infisical-domain" "$INFISICAL_DOMAIN"
  INFISICAL_DOMAIN=$(normalize_infisical_domain "$INFISICAL_DOMAIN")
  validate_url "--infisical-domain" "$INFISICAL_DOMAIN"
fi

if [ -n "$INFISICAL_PROJECT_ID" ]; then
  validate_slug "--infisical-project-id" "$INFISICAL_PROJECT_ID"
fi

if [ -n "$GATEWAY_USER_ID" ]; then
  validate_user_id "$GATEWAY_USER_ID"
fi

# Build deduplicated newline-separated Pi model list with PI_GATEWAY_MODEL first.
build_pi_model_list() {
  _raw="$PI_GATEWAY_MODEL"
  if [ -n "$PI_GATEWAY_MODELS" ]; then
    _raw="${_raw},${PI_GATEWAY_MODELS}"
  fi
  _old_ifs=$IFS
  IFS=','
  set -f
  _seen="|"
  for _item in $_raw; do
    # Trim leading/trailing ASCII whitespace.
    _m=$(printf '%s' "$_item" | LC_ALL=C sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    [ -n "$_m" ] || continue
    validate_model_id "--pi-models entry" "$_m"
    case "$_seen" in
      *"|${_m}|"*) continue ;;
    esac
    _seen="${_seen}${_m}|"
    printf '%s\n' "$_m"
  done
  set +f
  IFS=$_old_ifs
  unset _raw _old_ifs _seen _item _m
}

PI_MODEL_LIST=$(build_pi_model_list)
OS_NAME=$(uname -s)

work_dir=""
cleanup() {
  if [ -n "$work_dir" ] && [ -d "$work_dir" ]; then
    rm -rf "$work_dir"
  fi
}
trap cleanup EXIT
trap 'exit 130' HUP INT TERM

command -v curl >/dev/null 2>&1 || die 127 "curl is required but not installed"

if [ "$DRY_RUN" = true ]; then
  say "dry-run: OS=$OS_NAME"
  [ "$SKIP_CLAUDE" = true ] || say "dry-run: would install Claude Code from $CLAUDE_INSTALLER_URL"
  [ "$SKIP_PI" = true ] || say "dry-run: would install Pi from $PI_INSTALLER_URL"
  [ "$SKIP_LAUNCHER" = true ] || say "dry-run: would install claude-any-llm to $HOME/.local/bin/claude-any-llm from $LAUNCHER_URL"
  if [ "$SKIP_INFISICAL" = false ] && { [ -n "$INFISICAL_DOMAIN" ] || [ -n "$INFISICAL_PROJECT_ID" ]; }; then
    say "dry-run: would ensure Infisical CLI is installed"
  fi
  if [ "$SKIP_PI_CONFIG" = false ] && [ -n "$GATEWAY_ORIGIN" ]; then
    say "dry-run: would merge provider '$PI_GATEWAY_PROVIDER' (${GATEWAY_ORIGIN}/v1) into $HOME/.pi/agent/models.json"
  fi
  if [ "$SKIP_PI_WEB_SEARCH" = false ] && [ "$SKIP_PI_CONFIG" = false ] && [ -n "$GATEWAY_ORIGIN" ]; then
    say "dry-run: would write $HOME/.pi/agent/extensions/gateway-web-search.ts"
  fi
  if [ "$SKIP_SHELL_RC" = false ]; then
    say "dry-run: would write $HOME/.config/claude-any-llm/shell.sh and wire .zshrc/.bashrc (default aliases: $([ "$NO_DEFAULT_ALIASES" = true ] && printf 'off' || printf 'on'))"
  fi
  exit 0
fi

work_dir=$(mktemp -d)
mkdir -p "$HOME/.local/bin"

ensure_jq() {
  if command -v jq >/dev/null 2>&1; then
    return 0
  fi
  say "jq is recommended for claude-any-llm and JSON configuration; attempting install"
  if [ "$OS_NAME" = Darwin ] && command -v brew >/dev/null 2>&1; then
    brew install jq && return 0
  elif [ "$OS_NAME" = Linux ]; then
    _sudo=""
    if [ "$(id -u)" -eq 0 ]; then
      _sudo=""
    elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
      _sudo="sudo"
    else
      _sudo="unavailable"
    fi
    if [ "$_sudo" != unavailable ]; then
      if command -v apt-get >/dev/null 2>&1; then
        $_sudo apt-get update && $_sudo apt-get install -y jq && return 0
      elif command -v dnf >/dev/null 2>&1; then
        $_sudo dnf install -y jq && return 0
      elif command -v pacman >/dev/null 2>&1; then
        $_sudo pacman -Sy --noconfirm jq && return 0
      fi
    fi
    unset _sudo
  fi
  if command -v python3 >/dev/null 2>&1; then
    say "jq not installed; using python3 for models.json merge (install jq for claude-any-llm)"
  else
    say "jq and python3 not found; install jq via your OS package manager before running claude-any-llm"
  fi
  return 1
}

download_file() {
  _url=$1
  _dest=$2
  curl -fsSL --retry 3 "$_url" -o "$_dest"
  [ -s "$_dest" ] || die 1 "downloaded file from $_url is empty"
  unset _url _dest
}

install_claude() {
  say "installing Claude Code from $CLAUDE_INSTALLER_URL"
  _tmp="$work_dir/claude-install.sh"
  download_file "$CLAUDE_INSTALLER_URL" "$_tmp"
  bash "$_tmp" </dev/null
  if PATH="$HOME/.local/bin:$PATH" command -v claude >/dev/null 2>&1; then
    _ver=$(PATH="$HOME/.local/bin:$PATH" claude --version 2>/dev/null || printf 'installed')
    say "Claude Code ready: $_ver"
  else
    die 1 "Claude Code installer finished, but 'claude' was not found on PATH or in $HOME/.local/bin"
  fi
  unset _tmp _ver
}

install_pi() {
  say "installing Pi from $PI_INSTALLER_URL"
  _tmp="$work_dir/pi-install.sh"
  download_file "$PI_INSTALLER_URL" "$_tmp"
  mkdir -p "$HOME/.pi/agent/bin"
  # Pi offers to start itself when its output is a terminal, which would open it
  # before this setup has a key. Piping the output skips only that offer; its
  # Node.js and install questions still reach the terminal directly.
  {
    PATH="$HOME/.pi/agent/bin:$HOME/.local/bin:$PATH" sh "$_tmp" </dev/null && : > "$work_dir/pi-installed"
  } | cat
  [ -f "$work_dir/pi-installed" ] || die 1 "Pi was not installed; everything else is ready. Install Node.js 22.19 or newer, then rerun this command."
  if [ -x "$HOME/.pi/agent/bin/pi" ]; then
    _ver=$(PATH="$HOME/.pi/agent/bin:$HOME/.local/bin:$PATH" "$HOME/.pi/agent/bin/pi" --version 2>/dev/null || printf 'installed')
    say "Pi ready: $_ver"
  elif PATH="$HOME/.local/bin:$PATH" command -v pi >/dev/null 2>&1; then
    _ver=$(PATH="$HOME/.local/bin:$PATH" pi --version 2>/dev/null || printf 'installed')
    say "Pi ready: $_ver"
  else
    die 1 "Pi installer finished, but 'pi' was not found in $HOME/.pi/agent/bin or on PATH"
  fi
  unset _tmp _ver
}

install_launcher() {
  say "installing claude-any-llm launcher to $HOME/.local/bin/claude-any-llm"
  _tmp="$work_dir/claude-any-llm"
  download_file "$LAUNCHER_URL" "$_tmp"
  sh -n "$_tmp" || die 1 "downloaded claude-any-llm failed POSIX sh syntax check"
  _dest="$HOME/.local/bin/claude-any-llm"
  _staged=$(mktemp "$_dest.install.XXXXXX")
  cp "$_tmp" "$_staged"
  chmod 755 "$_staged"
  mv -f "$_staged" "$_dest"
  unset _tmp _dest _staged
}

install_infisical_cli() {
  if command -v infisical >/dev/null 2>&1; then
    say "Infisical CLI already installed: $(infisical --version 2>/dev/null | head -n 1 || printf 'present')"
    return 0
  fi
  if [ "$OS_NAME" = Darwin ] && command -v brew >/dev/null 2>&1; then
    say "installing Infisical CLI via Homebrew"
    if brew install infisical/get-cli/infisical; then
      return 0
    fi
  elif [ "$OS_NAME" = Linux ]; then
    _sudo=""
    if [ "$(id -u)" -eq 0 ]; then
      _sudo=""
    elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
      _sudo="sudo"
    else
      _sudo="unavailable"
    fi
    if [ "$_sudo" != unavailable ]; then
      if command -v apt-get >/dev/null 2>&1; then
        _setup="$work_dir/infisical-setup.deb.sh"
        if curl -1sLf 'https://artifacts-cli.infisical.com/setup.deb.sh' -o "$_setup" && [ -s "$_setup" ]; then
          if [ -n "$_sudo" ]; then
            $_sudo -E bash "$_setup" && $_sudo apt-get install -y infisical && return 0
          else
            bash "$_setup" && apt-get install -y infisical && return 0
          fi
        fi
      elif command -v dnf >/dev/null 2>&1; then
        _setup="$work_dir/infisical-setup.rpm.sh"
        if curl -1sLf 'https://artifacts-cli.infisical.com/setup.rpm.sh' -o "$_setup" && [ -s "$_setup" ]; then
          if [ -n "$_sudo" ]; then
            $_sudo -E bash "$_setup" && $_sudo dnf install -y infisical && return 0
          else
            bash "$_setup" && dnf install -y infisical && return 0
          fi
        fi
      elif command -v yum >/dev/null 2>&1; then
        _setup="$work_dir/infisical-setup.rpm.sh"
        if curl -1sLf 'https://artifacts-cli.infisical.com/setup.rpm.sh' -o "$_setup" && [ -s "$_setup" ]; then
          if [ -n "$_sudo" ]; then
            $_sudo -E bash "$_setup" && $_sudo yum install -y infisical && return 0
          else
            bash "$_setup" && yum install -y infisical && return 0
          fi
        fi
      fi
    fi
    unset _sudo _setup
  fi
  say "Infisical CLI was not installed automatically. Install it manually:"
  say "  macOS:         brew install infisical/get-cli/infisical"
  say "  Debian/Ubuntu: curl -1sLf 'https://artifacts-cli.infisical.com/setup.deb.sh' | sudo -E bash && sudo apt-get install -y infisical"
  say "  Fedora/RHEL:   curl -1sLf 'https://artifacts-cli.infisical.com/setup.rpm.sh' | sudo -E bash && sudo dnf install -y infisical"
  return 0
}

write_pi_models_json() {
  _pi_dir="$HOME/.pi/agent"
  _target="$_pi_dir/models.json"
  _existed=false
  [ -f "$_target" ] && _existed=true
  mkdir -p "$_pi_dir"
  _base="$_target"
  [ "$_existed" = true ] || _base="$work_dir/empty-models.json"
  [ "$_existed" = true ] || printf '{}\n' > "$_base"
  _staged=$(mktemp "$_target.install.XXXXXX")
  _api_key_ref="\$${GATEWAY_KEY_VAR}"
  _base_url="${GATEWAY_ORIGIN}/v1"

  if command -v jq >/dev/null 2>&1; then
    jq -e 'type == "object"' "$_base" >/dev/null 2>&1 || {
      rm -f "$_staged"
      die 65 "$_target is not a valid JSON object; fix it before rerunning"
    }
    _models_json=$(printf '%s\n' "$PI_MODEL_LIST" | jq -Rsc \
      --argjson context_window "${PI_CONTEXT_WINDOW:-null}" \
      --argjson max_tokens "${PI_MAX_TOKENS:-null}" '
      split("\n")
      | map(select(length > 0))
      | map({
          id: .,
          name: .,
          reasoning: true,
          input: ["text"]
        }
        + (if $context_window then {contextWindow: $context_window} else {} end)
        + (if $max_tokens then {maxTokens: $max_tokens} else {} end))
    ')
    jq \
      --arg provider "$PI_GATEWAY_PROVIDER" \
      --arg base_url "$_base_url" \
      --arg api_key "$_api_key_ref" \
      --arg user_id "$GATEWAY_USER_ID" \
      --argjson models "$_models_json" '
      .providers = (if (.providers | type) == "object" then .providers else {} end)
      | .providers[$provider] = (
          {
            name: "LLM Gateway",
            baseUrl: $base_url,
            api: "openai-completions",
            apiKey: $api_key,
            models: $models
          }
          + (if $user_id != "" then {headers: {"X-User-ID": $user_id}} else {} end)
        )
    ' "$_base" > "$_staged" || {
      rm -f "$_staged"
      die 1 "failed to update $_target with jq"
    }
    unset _models_json
  elif command -v python3 >/dev/null 2>&1; then
    PI_CFG_BASE="$_base" \
    PI_CFG_OUT="$_staged" \
    PI_CFG_PROVIDER="$PI_GATEWAY_PROVIDER" \
    PI_CFG_BASE_URL="$_base_url" \
    PI_CFG_API_KEY="$_api_key_ref" \
    PI_CFG_USER_ID="$GATEWAY_USER_ID" \
    PI_CFG_MODELS="$PI_MODEL_LIST" \
    PI_CFG_CONTEXT_WINDOW="$PI_CONTEXT_WINDOW" \
    PI_CFG_MAX_TOKENS="$PI_MAX_TOKENS" \
    python3 -c '
import json, os, sys
base_path = os.environ["PI_CFG_BASE"]
with open(base_path, "r", encoding="utf-8") as f:
    doc = json.load(f)
if not isinstance(doc, dict):
    sys.exit(65)
providers = doc.get("providers")
if not isinstance(providers, dict):
    providers = {}
    doc["providers"] = providers
limits = {
    field: int(os.environ[name])
    for field, name in (("contextWindow", "PI_CFG_CONTEXT_WINDOW"), ("maxTokens", "PI_CFG_MAX_TOKENS"))
    if os.environ[name]
}
models = [
    {
        "id": m,
        "name": m,
        "reasoning": True,
        "input": ["text"],
        **limits,
    }
    for m in os.environ["PI_CFG_MODELS"].splitlines()
    if m
]
entry = {
    "name": "LLM Gateway",
    "baseUrl": os.environ["PI_CFG_BASE_URL"],
    "api": "openai-completions",
    "apiKey": os.environ["PI_CFG_API_KEY"],
    "models": models,
}
uid = os.environ["PI_CFG_USER_ID"]
if uid:
    entry["headers"] = {"X-User-ID": uid}
providers[os.environ["PI_CFG_PROVIDER"]] = entry
with open(os.environ["PI_CFG_OUT"], "w", encoding="utf-8") as f:
    json.dump(doc, f, indent=2)
    f.write("\n")
' || {
      rm -f "$_staged"
      die 65 "failed to update $_target (ensure existing JSON is a valid object)"
    }
  else
    rm -f "$_staged"
    die 1 "jq or python3 is required to write $_target"
  fi

  if [ "$_existed" = false ]; then
    chmod 600 "$_staged"
  fi
  mv -f "$_staged" "$_target"
  say "updated Pi provider '$PI_GATEWAY_PROVIDER' in $_target"
  unset _pi_dir _target _existed _base _staged _api_key_ref _base_url
}

# Gives Pi the web_search tool Claude Code already has. Both send the gateway
# Anthropic's documented web_search server tool, so one search setup serves both.
write_pi_web_search() {
  _ext="$HOME/.pi/agent/extensions/gateway-web-search.ts"
  if [ "$SKIP_PI_WEB_SEARCH" = true ]; then
    if [ -f "$_ext" ] && head -n 1 "$_ext" | grep -q 'claude-any-llm install.sh'; then
      rm -f "$_ext"
      say "removed Pi's web_search tool ($_ext)"
    fi
    unset _ext
    return 0
  fi
  mkdir -p "${_ext%/*}"
  {
    printf '%s\n' '// Generated by claude-any-llm install.sh: safe to regenerate.'
    printf 'const PROVIDER = "%s";\nconst MODEL = "%s";\n' "$PI_GATEWAY_PROVIDER" "$PI_GATEWAY_MODEL"
    cat <<'EOF'

const parameters = {
  type: "object",
  properties: { query: { type: "string", description: "What to search for" } },
  required: ["query"],
};

async function search({ query }, signal, ctx) {
  const model = ctx.model?.provider === PROVIDER ? ctx.model : ctx.modelRegistry.find(PROVIDER, MODEL);
  if (!model) throw new Error(`Pi has no model for provider ${PROVIDER}.`);
  const auth = await ctx.modelRegistry.getApiKeyAndHeaders(model);
  if (!auth.ok) throw new Error(auth.error);
  const response = await fetch(`${(auth.baseUrl ?? model.baseUrl).replace(/\/+$/, "")}/messages`, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "anthropic-version": "2023-06-01",
      ...(auth.apiKey ? { authorization: `Bearer ${auth.apiKey}` } : {}),
      ...auth.headers,
    },
    body: JSON.stringify({
      model: model.id,
      max_tokens: 4096,
      system: "Search the web for the query, then state the relevant facts in a few sentences.",
      messages: [{ role: "user", content: `Perform a web search for the query: ${query}` }],
      tools: [{ type: "web_search_20250305", name: "web_search" }],
    }),
    signal,
  });
  if (!response.ok) throw new Error(`Web search failed (HTTP ${response.status}): ${(await response.text()).slice(0, 500)}`);
  const blocks = (await response.json()).content ?? [];
  const results = blocks.filter(({ type }) => type === "web_search_tool_result").map(({ content }) => content);
  const sources = new Map(results.filter(Array.isArray).flat().map(({ url, title }) => [url, title || url]));
  const failure = results.find((content) => content?.error_code)?.error_code;
  if (!sources.size && failure) throw new Error(`Web search failed: ${failure}`);
  const answer = blocks.filter(({ type }) => type === "text").map(({ text }) => text).join("").trim();
  const links = [...sources].map(([url, title]) => `- [${title}](${url})`).join("\n");
  const text = [answer, links ? `Sources:\n${links}` : "No results."].filter(Boolean).join("\n\n");
  return { content: [{ type: "text", text }], details: { query, sources: [...sources.keys()] } };
}

export default function (pi) {
  // Registered at session start so another extension's web_search takes over.
  pi.on("session_start", () => {
    if (pi.getAllTools().some(({ name }) => name === "web_search")) return;
    pi.registerTool({
      name: "web_search",
      label: "Web Search",
      description: `Search the web for current information. Returns an answer and its source links. Today is ${new Date().toDateString()}.`,
      promptSnippet: "Search the web for current information",
      promptGuidelines: ["After using web_search, cite the sources you relied on as Markdown links."],
      parameters,
      execute: (_id, params, signal, _onUpdate, ctx) => search(params, signal, ctx),
    });
  });
}
EOF
  } > "$_ext"
  say "gave Pi a web_search tool ($_ext)"
  unset _ext
}

write_shell_helper() {
  _cfg_dir="$HOME/.config/claude-any-llm"
  _shell_file="$_cfg_dir/shell.sh"
  mkdir -p "$_cfg_dir"
  _staged=$(mktemp "$_shell_file.install.XXXXXX")

  {
    printf '%s\n' '# Generated by claude-any-llm install.sh — safe to regenerate.'
    printf '%s\n' '# Compatible with both zsh and bash (POSIX sh syntax).'
    printf 'CLAUDE_ANY_LLM_GATEWAY_URL=%s\n' "$(sh_quote "$GATEWAY_ORIGIN")"
    printf 'CLAUDE_ANY_LLM_INFISICAL_DOMAIN=%s\n' "$(sh_quote "$INFISICAL_DOMAIN")"
    printf 'CLAUDE_ANY_LLM_INFISICAL_PROJECT_ID=%s\n' "$(sh_quote "$INFISICAL_PROJECT_ID")"
    printf 'CLAUDE_ANY_LLM_INFISICAL_ENV=%s\n' "$(sh_quote "$INFISICAL_ENV")"
    printf 'CLAUDE_ANY_LLM_INFISICAL_PATH=%s\n' "$(sh_quote "$INFISICAL_PATH")"
    printf 'CLAUDE_ANY_LLM_KEY_VAR=%s\n' "$(sh_quote "$GATEWAY_KEY_VAR")"
    printf 'CLAUDE_ANY_LLM_CLAUDE_MODEL=%s\n' "$(sh_quote "$CLAUDE_GATEWAY_MODEL")"
    printf 'CLAUDE_ANY_LLM_PI_PROVIDER=%s\n' "$(sh_quote "$PI_GATEWAY_PROVIDER")"
    printf 'CLAUDE_ANY_LLM_PI_MODEL=%s\n' "$(sh_quote "$PI_GATEWAY_MODEL")"
    printf 'CLAUDE_ANY_LLM_USER_ID=%s\n' "$(sh_quote "$GATEWAY_USER_ID")"
    printf 'export CLAUDE_ANY_LLM_GATEWAY_URL CLAUDE_ANY_LLM_INFISICAL_DOMAIN CLAUDE_ANY_LLM_INFISICAL_PROJECT_ID CLAUDE_ANY_LLM_INFISICAL_ENV CLAUDE_ANY_LLM_INFISICAL_PATH CLAUDE_ANY_LLM_KEY_VAR CLAUDE_ANY_LLM_CLAUDE_MODEL CLAUDE_ANY_LLM_PI_PROVIDER CLAUDE_ANY_LLM_PI_MODEL CLAUDE_ANY_LLM_USER_ID\n'
    cat <<'EOF'

case ":$PATH:" in
  *":$HOME/.pi/agent/bin:"*) ;;
  *) PATH="$HOME/.pi/agent/bin:$PATH" ;;
esac
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) PATH="$HOME/.local/bin:$PATH" ;;
esac
export PATH

_claude_any_llm_with_secrets() {
  if [ -n "${CLAUDE_ANY_LLM_INFISICAL_PROJECT_ID:-}" ]; then
    if ! command -v infisical >/dev/null 2>&1; then
      printf 'claude-any-llm: infisical CLI not found on PATH\n' >&2
      return 127
    fi
    if [ -n "${CLAUDE_ANY_LLM_INFISICAL_DOMAIN:-}" ]; then
      infisical run \
        --domain "$CLAUDE_ANY_LLM_INFISICAL_DOMAIN" \
        --projectId "$CLAUDE_ANY_LLM_INFISICAL_PROJECT_ID" \
        --env "$CLAUDE_ANY_LLM_INFISICAL_ENV" \
        --path "$CLAUDE_ANY_LLM_INFISICAL_PATH" \
        --silent -- "$@"
    else
      infisical run \
        --projectId "$CLAUDE_ANY_LLM_INFISICAL_PROJECT_ID" \
        --env "$CLAUDE_ANY_LLM_INFISICAL_ENV" \
        --path "$CLAUDE_ANY_LLM_INFISICAL_PATH" \
        --silent -- "$@"
    fi
    return $?
  fi

  _gw_env_file="${CLAUDE_LLM_ENV_FILE:-$HOME/.config/claude-llm/claude-any-llm.env}"
  if eval "[ -n \"\${${CLAUDE_ANY_LLM_KEY_VAR}:-}\" ]"; then
    unset _gw_env_file
    "$@"
    return $?
  fi
  if [ -f "$_gw_env_file" ]; then
    (
      set +xv
      # The alias must read the configured key before launching. Preserve even
      # an empty caller opt-out and do not source the same file a second time.
      _gw_hints=${CLAUDE_CODE_GATEWAY_HINT_HEADERS+x}
      _gw_hint_value=${CLAUDE_CODE_GATEWAY_HINT_HEADERS-}
      _gw_skill=${CLAUDE_CODE_DISABLE_CLAUDE_API_SKILL+x}
      _gw_skill_value=${CLAUDE_CODE_DISABLE_CLAUDE_API_SKILL-}
      set -a
      # shellcheck source=/dev/null
      . "$_gw_env_file"
      set +axv
      if [ "$_gw_hints" = x ]; then export CLAUDE_CODE_GATEWAY_HINT_HEADERS="$_gw_hint_value"; fi
      if [ "$_gw_skill" = x ]; then export CLAUDE_CODE_DISABLE_CLAUDE_API_SKILL="$_gw_skill_value"; fi
      export CLAUDE_LLM_ENV_FILE=/dev/null
      exec "$@"
    )
    _rc=$?
    unset _gw_env_file
    return "$_rc"
  fi
  unset _gw_env_file
  "$@"
}

_claude_any_llm_claude() {
  _claude_any_llm_with_secrets sh -c '
    _kvar=$1
    shift
    eval "_gw_key=\${${_kvar}:-}"
    if [ -n "$_gw_key" ]; then
      ANTHROPIC_AUTH_TOKEN=$_gw_key
      export ANTHROPIC_AUTH_TOKEN
      unset ANTHROPIC_API_KEY
    fi
    unset _gw_key _kvar
    if [ -n "${CLAUDE_ANY_LLM_GATEWAY_URL:-}" ]; then
      ANTHROPIC_BASE_URL=$CLAUDE_ANY_LLM_GATEWAY_URL
      export ANTHROPIC_BASE_URL
    fi
    if [ -n "${CLAUDE_ANY_LLM_CLAUDE_MODEL:-}" ] && [ -z "${ANTHROPIC_MODEL:-}" ]; then
      ANTHROPIC_MODEL=$CLAUDE_ANY_LLM_CLAUDE_MODEL
      export ANTHROPIC_MODEL
    fi
    if [ -n "${CLAUDE_ANY_LLM_USER_ID:-}" ]; then
      if ! printf "%s\n" "${ANTHROPIC_CUSTOM_HEADERS:-}" | grep -qi "^[[:space:]]*x-user-id[[:space:]]*:"; then
        if [ -n "${ANTHROPIC_CUSTOM_HEADERS:-}" ]; then
          ANTHROPIC_CUSTOM_HEADERS="$ANTHROPIC_CUSTOM_HEADERS
X-User-ID: $CLAUDE_ANY_LLM_USER_ID"
        else
          ANTHROPIC_CUSTOM_HEADERS="X-User-ID: $CLAUDE_ANY_LLM_USER_ID"
        fi
        export ANTHROPIC_CUSTOM_HEADERS
      fi
    fi
    exec "$HOME/.local/bin/claude-any-llm" "$@"
  ' _ "$CLAUDE_ANY_LLM_KEY_VAR" "$@"
}

alias claude-gw='_claude_any_llm_claude'
alias claude-any-llm='_claude_any_llm_claude'

_claude_any_llm_default() {
  case "${1:-}" in
    --version | -v | --help | -h | update | doctor | login | logout | mcp | config | plugin)
      command claude "$@"
      ;;
    *)
      _claude_any_llm_claude "$@"
      ;;
  esac
}

_claude_any_llm_pi() {
  _pi_bin="$HOME/.pi/agent/bin/pi"
  [ -x "$_pi_bin" ] || _pi_bin=pi
  case "${1:-}" in
    install | remove | uninstall | update | list | config | --version | -v | --help | -h)
      "$_pi_bin" "$@"
      return $?
      ;;
  esac

  _has_provider=false
  _has_model=false
  _skip_next=false
  _after_dd=false
  for _arg in "$@"; do
    if [ "$_after_dd" = true ]; then
      break
    fi
    if [ "$_skip_next" = true ]; then
      _skip_next=false
      continue
    fi
    case "$_arg" in
      --) _after_dd=true ;;
      --provider) _has_provider=true; _skip_next=true ;;
      --provider=*) _has_provider=true ;;
      --model | -m) _has_model=true; _skip_next=true ;;
      --model=* | -m=*) _has_model=true ;;
    esac
  done

  if [ "$_has_provider" = false ] && [ -n "${CLAUDE_ANY_LLM_PI_PROVIDER:-}" ]; then
    if [ "$_has_model" = false ] && [ -n "${CLAUDE_ANY_LLM_PI_MODEL:-}" ]; then
      _claude_any_llm_with_secrets "$_pi_bin" \
        --provider "$CLAUDE_ANY_LLM_PI_PROVIDER" \
        --model "${CLAUDE_ANY_LLM_PI_PROVIDER}/${CLAUDE_ANY_LLM_PI_MODEL}" \
        "$@"
    else
      _claude_any_llm_with_secrets "$_pi_bin" \
        --provider "$CLAUDE_ANY_LLM_PI_PROVIDER" \
        "$@"
    fi
  else
    _claude_any_llm_with_secrets "$_pi_bin" "$@"
  fi
  _rc=$?
  unset _pi_bin _has_provider _has_model _skip_next _after_dd _arg
  return "$_rc"
}

alias pi-gw='_claude_any_llm_pi'
EOF
    if [ "$NO_DEFAULT_ALIASES" = false ]; then
      printf '\nalias claude='\''_claude_any_llm_default'\''\n'
      printf 'alias pi='\''_claude_any_llm_pi'\''\n'
    fi
  } > "$_staged"

  chmod 644 "$_staged"
  mv -f "$_staged" "$_shell_file"
  say "wrote shell helper to $_shell_file"
  unset _cfg_dir _shell_file _staged
}

update_shell_rc() {
  _rc=$1
  _start='# >>> claude-any-llm >>>'
  _end='# <<< claude-any-llm <<<'
  _tmp="$work_dir/rc-updated"
  if [ -f "$_rc" ]; then
    awk -v s="$_start" -v e="$_end" '
      $0 == s { skip = 1; next }
      $0 == e { skip = 0; next }
      !skip { print }
    ' "$_rc" > "$_tmp"
  else
    : > "$_tmp"
  fi
  # Ensure a single blank line separator when appending to non-empty content.
  if [ -s "$_tmp" ]; then
    printf '\n' >> "$_tmp"
  fi
  cat >> "$_tmp" <<'EOF'
# >>> claude-any-llm >>>
[ -r "$HOME/.config/claude-any-llm/shell.sh" ] && . "$HOME/.config/claude-any-llm/shell.sh"
# <<< claude-any-llm <<<
EOF
  _staged=$(mktemp "$_rc.install.XXXXXX")
  cp "$_tmp" "$_staged"
  if [ -f "$_rc" ]; then
    chmod --reference="$_rc" "$_staged" 2>/dev/null || chmod 644 "$_staged"
  else
    chmod 644 "$_staged"
  fi
  mv -f "$_staged" "$_rc"
  say "updated $_rc"
  unset _rc _start _end _tmp _staged
}

wire_shell_rcs() {
  update_shell_rc "$HOME/.zshrc"
  update_shell_rc "$HOME/.bashrc"
  if [ -f "$HOME/.bash_profile" ]; then
    if ! grep -Eq '(\.bashrc|claude-any-llm/shell\.sh)' "$HOME/.bash_profile"; then
      update_shell_rc "$HOME/.bash_profile"
    fi
  fi
}

ensure_jq || true
[ "$SKIP_CLAUDE" = true ] || install_claude
[ "$SKIP_LAUNCHER" = true ] || install_launcher
if [ "$SKIP_INFISICAL" = false ] && { [ -n "$INFISICAL_DOMAIN" ] || [ -n "$INFISICAL_PROJECT_ID" ]; }; then
  install_infisical_cli
fi
if [ "$SKIP_PI_CONFIG" = false ] && [ -n "$GATEWAY_ORIGIN" ]; then
  write_pi_models_json
  write_pi_web_search
fi
if [ "$SKIP_SHELL_RC" = false ]; then
  write_shell_helper
  wire_shell_rcs
fi
# Pi runs last: its installer can stop to ask for Node.js, and a refusal there
# must not leave Claude Code without its launcher and aliases.
[ "$SKIP_PI" = true ] || install_pi

say "done."
say "next steps:"
say "  1. Reload your shell: exec \"\$SHELL\" -l"
if [ -n "$INFISICAL_PROJECT_ID" ]; then
  _dom_flag=""
  [ -n "$INFISICAL_DOMAIN" ] && _dom_flag=" --domain $INFISICAL_DOMAIN"
  say "  2. Sign in to Infisical: infisical vault set file && infisical login${_dom_flag}"
  say "  3. Test: claude --version && pi --version && claude-gw -p \"Say hi\" && pi-gw -p \"Say hi\""
else
  say "  2. Provide ${GATEWAY_KEY_VAR} via your environment or $HOME/.config/claude-llm/claude-any-llm.env (chmod 600)."
  say "  3. Test: claude --version && pi --version && claude-gw -p \"Say hi\" && pi-gw -p \"Say hi\""
fi
