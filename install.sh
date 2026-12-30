#!/usr/bin/env bash
# Blackbox one-command installer for a Debian/Ubuntu-like x86_64 Linux machine.
# Installs REA + Ghidra, reverse-api-engineer, androguard, and optionally one
# coding-agent CLI. Idempotent and safe to rerun.
#
# NEVER runs "rea setup" or "npx rea-agents setup". Those commands only register
# the MCP server in client configs and install a skill; they are not required
# to use the REA CLI or the stdio MCP server.
#
# Durable files live under BLACKBOX_PREFIX (default /workspace). Do not point
# the prefix at directories named dist, build, out, coverage, or target, or at
# dot-cache directories: those are wiped when the machine is replaced.
set -euo pipefail

BLACKBOX_PREFIX="${BLACKBOX_PREFIX:-/workspace}"
BLACKBOX_ROOT="${BLACKBOX_ROOT:-$BLACKBOX_PREFIX/blackbox}"
RAE_HOME="${RAE_HOME:-/workspace/rae}"

# Pin defaults. Override with the matching BLACKBOX_* variable.
BLACKBOX_REA_VERSION="${BLACKBOX_REA_VERSION:-7.2.0}"
BLACKBOX_RAE_VERSION="${BLACKBOX_RAE_VERSION:-0.20.0}"
BLACKBOX_ANDROGUARD_VERSION="${BLACKBOX_ANDROGUARD_VERSION:-4.1.4}"
BLACKBOX_CLAUDE_VERSION="${BLACKBOX_CLAUDE_VERSION:-2.1.358}"
BLACKBOX_CODEX_VERSION="${BLACKBOX_CODEX_VERSION:-0.180.0}"
BLACKBOX_GHIDRA_VERSION="${BLACKBOX_GHIDRA_VERSION:-12.2}"
BLACKBOX_GHIDRA_URL="${BLACKBOX_GHIDRA_URL:-https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_12.2_build/ghidra_12.2_PUBLIC_20261016.zip}"
BLACKBOX_GHIDRA_SHA256="${BLACKBOX_GHIDRA_SHA256:-2c2cd776db3c1f6a097ba418922378ac3649cadd5e844a6f5f088ae628a7be67}"
BLACKBOX_JDK_URL="${BLACKBOX_JDK_URL:-https://github.com/adoptium/temurin25-binaries/releases/download/jdk-25.0.5.1%2B2/OpenJDK25U-jdk_x64_linux_hotspot_25.0.5.1_2.tar.gz}"
BLACKBOX_JDK_SHA256="${BLACKBOX_JDK_SHA256:-760f91b22c3efc9bd1b64ff950598231be82928cc807e30691a0e7a2995a62c0}"

AGENT="none"
AGENT_SET=0
MODE="install"
NODE_BIN=""
BIN_DIR=""
PATH_HINT=0
SUDO=()
CHECK_FAILED=0

JDK_DIR="$BLACKBOX_ROOT/jdk25"
GHIDRA_DIR="$BLACKBOX_ROOT/ghidra"
REA_DIR="$BLACKBOX_ROOT/rea"
UV_TOOL_DIR="$BLACKBOX_ROOT/uv-tools"
UV_TOOL_BIN_DIR="$BLACKBOX_ROOT/uv-bin"
UV_CACHE_DIR="$BLACKBOX_ROOT/uv-cache"
PLAYWRIGHT_BROWSERS_PATH="$BLACKBOX_ROOT/playwright-browsers"
NPM_CACHE_DIR="$BLACKBOX_ROOT/npm-cache"
AGENT_DIR="$BLACKBOX_ROOT/agents"
AGENT_HOME_DIR="$BLACKBOX_ROOT/agent-homes"
WRAPPER_DIR="$BLACKBOX_ROOT/bin"
INVENTORY_FILE="$BLACKBOX_ROOT/inventory.txt"
MARKER_NAME=".blackbox-toolkit"

usage() {
  cat <<'EOF'
Usage: install.sh [--agent claude|codex|none] [--prefix DIR] [--check|--repair] [--help]

Install the Blackbox reverse-engineering toolkit.

  --agent claude|codex|none   Optional coding-agent CLI (default: none)
  --prefix DIR                Durable install prefix (default: /workspace)
  --check                     Read-only status table; exit non-zero if anything is missing or unhealthy
  --repair                    Check, install or upgrade only missing/outdated components, then re-check
  --help                      Show this help

Environment:
  BLACKBOX_PREFIX             Same as --prefix
  RAE_HOME                    reverse-api-engineer data dir (default: /workspace/rae)
                              Keep this path short (about 14 characters).
  BLACKBOX_REA_VERSION        rea-agents pin
  BLACKBOX_RAE_VERSION        reverse-api-engineer pin
  BLACKBOX_ANDROGUARD_VERSION androguard pin
  BLACKBOX_CLAUDE_VERSION     @anthropic-ai/claude-code pin
  BLACKBOX_CODEX_VERSION      @openai/codex pin
  BLACKBOX_GHIDRA_VERSION     Expected Ghidra version string
  BLACKBOX_GHIDRA_URL         Official Ghidra zip URL
  BLACKBOX_GHIDRA_SHA256      SHA-256 of that zip (empty skips verification)
  BLACKBOX_JDK_URL            Temurin JDK 25 tarball URL
  BLACKBOX_JDK_SHA256         SHA-256 of that tarball (empty skips verification)
EOF
}

log() {
  printf '== %s\n' "$*"
}

die() {
  printf 'install.sh: %s\n' "$*" >&2
  exit 1
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

abspath() {
  local path=$1
  if [ -d "$path" ]; then
    (cd "$path" && pwd)
  else
    local dir base
    dir=$(dirname "$path")
    base=$(basename "$path")
    mkdir -p "$dir"
    printf '%s/%s\n' "$(cd "$dir" && pwd)" "$base"
  fi
}

resolve_abs() {
  python3 -c 'import os,sys; print(os.path.abspath(os.path.expanduser(sys.argv[1])))' "$1"
}

is_wiped_dirname() {
  case "$1" in
    dist | build | out | coverage | target) return 0 ;;
    .*) return 0 ;;
    *) return 1 ;;
  esac
}

assert_durable_path() {
  local path=$1
  local label=$2
  local part
  local IFS='/'
  # shellcheck disable=SC2086
  set -- $path
  for part in "$@"; do
    [ -n "$part" ] || continue
    if is_wiped_dirname "$part"; then
      die "$label '$path' uses wiped directory name '$part'; choose a durable path"
    fi
  done
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --agent)
        [ $# -ge 2 ] || die "--agent requires a value: claude, codex, or none"
        AGENT=$2
        AGENT_SET=1
        shift 2
        ;;
      --agent=*)
        AGENT=${1#--agent=}
        AGENT_SET=1
        shift
        ;;
      --check)
        [ "$MODE" = install ] || die "use only one of --check or --repair"
        MODE=check
        shift
        ;;
      --repair)
        [ "$MODE" = install ] || die "use only one of --check or --repair"
        MODE=repair
        shift
        ;;
      --prefix)
        [ $# -ge 2 ] || die "--prefix requires a directory"
        BLACKBOX_PREFIX=$2
        BLACKBOX_ROOT="$BLACKBOX_PREFIX/blackbox"
        shift 2
        ;;
      --prefix=*)
        BLACKBOX_PREFIX=${1#--prefix=}
        BLACKBOX_ROOT="$BLACKBOX_PREFIX/blackbox"
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      *)
        die "unknown argument: $1 (try --help)"
        ;;
    esac
  done

  case "$AGENT" in
    claude | codex | none) ;;
    *) die "--agent must be claude, codex, or none" ;;
  esac
}

refresh_paths() {
  if [ "$MODE" = check ]; then
    BLACKBOX_PREFIX=$(resolve_abs "$BLACKBOX_PREFIX")
    RAE_HOME=$(resolve_abs "$RAE_HOME")
  else
    BLACKBOX_PREFIX=$(abspath "$BLACKBOX_PREFIX")
    RAE_HOME=$(abspath "$RAE_HOME")
  fi
  BLACKBOX_ROOT="$BLACKBOX_PREFIX/blackbox"
  JDK_DIR="$BLACKBOX_ROOT/jdk25"
  GHIDRA_DIR="$BLACKBOX_ROOT/ghidra"
  REA_DIR="$BLACKBOX_ROOT/rea"
  UV_TOOL_DIR="$BLACKBOX_ROOT/uv-tools"
  UV_TOOL_BIN_DIR="$BLACKBOX_ROOT/uv-bin"
  UV_CACHE_DIR="$BLACKBOX_ROOT/uv-cache"
  PLAYWRIGHT_BROWSERS_PATH="$BLACKBOX_ROOT/playwright-browsers"
  NPM_CACHE_DIR="$BLACKBOX_ROOT/npm-cache"
  AGENT_DIR="$BLACKBOX_ROOT/agents"
  AGENT_HOME_DIR="$BLACKBOX_ROOT/agent-homes"
  WRAPPER_DIR="$BLACKBOX_ROOT/bin"
  INVENTORY_FILE="$BLACKBOX_ROOT/inventory.txt"
}

check_platform() {
  local os arch
  os=$(uname -s)
  arch=$(uname -m)
  [ "$os" = Linux ] || die "this installer supports Linux only (found $os)"
  [ "$arch" = x86_64 ] || die "this installer supports x86_64 only (found $arch)"
}

check_prereqs() {
  need_cmd curl
  need_cmd unzip
  need_cmd tar
  need_cmd python3
  need_cmd npm
  need_cmd node
  need_cmd uv
  need_cmd sha256sum
  need_cmd mktemp
  NODE_BIN=$(command -v node)

  python3 -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)' \
    || die "Python 3.11 or newer is required"

  local node_major node_minor node_patch
  IFS=. read -r node_major node_minor node_patch <<EOF
$("$NODE_BIN" -p 'process.versions.node')
EOF
  # rea-agents 7.2.0 engines: ^22.23.4 || ^24.22.1 || >=26.12.1
  if [ "$node_major" -eq 22 ]; then
    if [ "$node_minor" -lt 23 ] || { [ "$node_minor" -eq 23 ] && [ "$node_patch" -lt 4 ]; }; then
      die "Node.js >= 22.23.4 is required (found $("$NODE_BIN" -v))"
    fi
  elif [ "$node_major" -eq 24 ]; then
    if [ "$node_minor" -lt 22 ] || { [ "$node_minor" -eq 22 ] && [ "$node_patch" -lt 1 ]; }; then
      die "Node.js >= 24.22.1 is required (found $("$NODE_BIN" -v))"
    fi
  elif [ "$node_major" -lt 26 ]; then
    die "Node.js 22.23.4+, 24.22.1+, or 26.12.1+ is required (found $("$NODE_BIN" -v))"
  fi
}

ensure_dir() {
  local dir=$1
  if mkdir -p "$dir" 2>/dev/null && [ -w "$dir" ]; then
    return 0
  fi
  if command -v sudo >/dev/null 2>&1 && sudo -n mkdir -p "$dir" && sudo -n chown "$(id -u):$(id -g)" "$dir"; then
    return 0
  fi
  die "cannot create writable directory: $dir"
}

download() {
  local url=$1
  local dest=$2
  curl -fL --retry 4 --retry-delay 4 --retry-connrefused -o "$dest" "$url" </dev/null
}

verify_sha256() {
  local file=$1
  local expected=$2
  local label=$3
  if [ -z "$expected" ]; then
    printf 'warning: skipping SHA-256 check for %s (override hash is empty)\n' "$label" >&2
    return 0
  fi
  local actual
  actual=$(sha256sum "$file" | awk '{print $1}')
  [ "$actual" = "$expected" ] || die "$label SHA-256 mismatch: expected $expected, got $actual"
}

warn_rae_home_length() {
  # reverse-api-engineer sets Chrome TMPDIR to
  # $RAE_HOME/runs/tmp-<run>-<id>/browser-temporary. Headless Chrome fails
  # with "Target closed" when that path is longer than about 64 characters.
  local sample="${RAE_HOME}/runs/tmp-xxxxxxxx-xxxx/browser-temporary"
  if [ "${#sample}" -gt 64 ]; then
    printf 'warning: RAE_HOME=%s is long (%s chars for a typical Chrome TMPDIR; keep it near 64).\n' \
      "$RAE_HOME" "${#sample}" >&2
    printf 'warning: use a short path such as /workspace/rae.\n' >&2
  fi
}

install_jdk() {
  log "Temurin JDK 25"
  if [ -x "$JDK_DIR/bin/javac" ] && "$JDK_DIR/bin/java" -version 2>&1 | grep -q 'version "25'; then
    "$JDK_DIR/bin/java" -version
    return 0
  fi

  local tmp
  tmp=$(mktemp -d)
  download "$BLACKBOX_JDK_URL" "$tmp/jdk.tar.gz"
  verify_sha256 "$tmp/jdk.tar.gz" "$BLACKBOX_JDK_SHA256" "Temurin JDK"
  rm -rf "$JDK_DIR"
  mkdir -p "$tmp/x" "$JDK_DIR"
  tar -xzf "$tmp/jdk.tar.gz" -C "$tmp/x" --strip-components=1
  cp -a "$tmp/x/." "$JDK_DIR/"
  rm -rf "$tmp"
  [ -x "$JDK_DIR/bin/javac" ] || die "JDK install failed: javac missing"
  "$JDK_DIR/bin/java" -version
}

install_ghidra() {
  log "Ghidra $BLACKBOX_GHIDRA_VERSION"
  if [ -x "$GHIDRA_DIR/support/analyzeHeadless" ] \
    && grep -q "application.version=$BLACKBOX_GHIDRA_VERSION" "$GHIDRA_DIR/Ghidra/application.properties"; then
    grep application.version "$GHIDRA_DIR/Ghidra/application.properties"
    return 0
  fi

  local tmp zip extracted
  tmp=$(mktemp -d)
  zip="$tmp/ghidra.zip"
  download "$BLACKBOX_GHIDRA_URL" "$zip"
  verify_sha256 "$zip" "$BLACKBOX_GHIDRA_SHA256" "Ghidra"
  unzip -q "$zip" -d "$tmp/extract"
  extracted=""
  for dir in "$tmp/extract"/*; do
    if [ -d "$dir" ]; then
      extracted=$dir
      break
    fi
  done
  [ -n "$extracted" ] || die "Ghidra zip did not contain a directory"
  [ -x "$extracted/support/analyzeHeadless" ] || die "Ghidra zip is missing support/analyzeHeadless"
  rm -rf "$GHIDRA_DIR"
  mv "$extracted" "$GHIDRA_DIR"
  rm -rf "$tmp"
  grep application.version "$GHIDRA_DIR/Ghidra/application.properties"
}

rea_installed_version() {
  "$NODE_BIN" -e 'try{console.log(require(process.argv[1]).version)}catch{console.log("")}' \
    "$REA_DIR/node_modules/rea-agents/package.json"
}

install_rea() {
  log "REA $BLACKBOX_REA_VERSION"
  # NEVER run "rea setup" or "npx rea-agents setup".
  mkdir -p "$REA_DIR"
  if [ ! -f "$REA_DIR/package.json" ]; then
    printf '{\n  "name": "blackbox-rea",\n  "version": "1.0.0",\n  "private": true\n}\n' >"$REA_DIR/package.json"
  fi
  if [ "$(rea_installed_version)" != "$BLACKBOX_REA_VERSION" ] \
    || [ ! -f "$REA_DIR/node_modules/rea-agents/scripts/rea.mjs" ]; then
    npm install --prefix "$REA_DIR" --cache "$NPM_CACHE_DIR" --save-exact --no-audit --no-fund \
      "rea-agents@$BLACKBOX_REA_VERSION" </dev/null
  fi
  [ "$(rea_installed_version)" = "$BLACKBOX_REA_VERSION" ] || die "rea-agents $BLACKBOX_REA_VERSION failed to install"
}

export_uv_env() {
  export UV_TOOL_DIR UV_TOOL_BIN_DIR UV_CACHE_DIR
  export PLAYWRIGHT_BROWSERS_PATH
}

rae_bin() {
  printf '%s\n' "$UV_TOOL_DIR/reverse-api-engineer/bin/reverse-api-engineer"
}

rae_python() {
  printf '%s\n' "$UV_TOOL_DIR/reverse-api-engineer/bin/python"
}

install_rae() {
  log "reverse-api-engineer $BLACKBOX_RAE_VERSION"
  export_uv_env
  local bin python
  bin=$(rae_bin)
  python=$(rae_python)

  if [ -x "$bin" ] && "$bin" --version 2>/dev/null | grep -q "$BLACKBOX_RAE_VERSION"; then
    if ! "$python" -c 'import importlib.util as u, sys; sys.exit(0 if all(u.find_spec(m) for m in ("playwright", "openai_codex", "claude_agent_sdk")) else 1)'; then
      uv tool install --force "reverse-api-engineer[manual,codex]==$BLACKBOX_RAE_VERSION" </dev/null
    fi
  else
    uv tool install --force "reverse-api-engineer[manual,codex]==$BLACKBOX_RAE_VERSION" </dev/null
  fi

  bin=$(rae_bin)
  python=$(rae_python)
  [ -x "$bin" ] || die "reverse-api-engineer failed to install"
  "$bin" --version | grep -q "$BLACKBOX_RAE_VERSION" || die "reverse-api-engineer version mismatch"

  log "Playwright Chromium"
  if ! "$python" -m playwright install chromium </dev/null; then
    if command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
      sudo -n env PLAYWRIGHT_BROWSERS_PATH="$PLAYWRIGHT_BROWSERS_PATH" \
        "$python" -m playwright install-deps chromium </dev/null || true
      "$python" -m playwright install chromium </dev/null
    else
      die "Playwright Chromium install failed; install OS libraries or rerun with passwordless sudo"
    fi
  fi
}

install_androguard() {
  log "androguard $BLACKBOX_ANDROGUARD_VERSION"
  export_uv_env
  local bin="$UV_TOOL_BIN_DIR/androguard"
  if [ -x "$bin" ] && "$bin" --version 2>/dev/null | grep -q "$BLACKBOX_ANDROGUARD_VERSION"; then
    return 0
  fi
  uv tool install --force "androguard==$BLACKBOX_ANDROGUARD_VERSION" </dev/null
  [ -x "$bin" ] || die "androguard failed to install"
}

write_rae_config() {
  mkdir -p "$RAE_HOME"
  chmod 700 "$RAE_HOME" || true
  python3 - "$RAE_HOME/config.json" "$AGENT" <<'PY'
import json
import os
import sys

path, agent = sys.argv[1], sys.argv[2]
cfg = {}
if os.path.exists(path):
    with open(path, encoding="utf-8") as fh:
        cfg = json.load(fh)
if agent in ("claude", "codex"):
    cfg["sdk"] = agent
elif "sdk" not in cfg:
    # Native reverse-api-engineer default. --agent none does not install a CLI.
    cfg["sdk"] = "claude"
os.makedirs(os.path.dirname(path), exist_ok=True)
with open(path, "w", encoding="utf-8") as fh:
    json.dump(cfg, fh, indent=2)
    fh.write("\n")
PY
}

pkg_version() {
  "$NODE_BIN" -e 'try{console.log(require(process.argv[1]).version)}catch{console.log("")}' "$1"
}

install_agent() {
  if [ "$AGENT" = none ]; then
    log "coding agent CLI skipped (--agent none)"
    return 0
  fi

  log "coding agent CLI ($AGENT)"
  mkdir -p "$AGENT_DIR" "$AGENT_HOME_DIR"
  chmod 700 "$AGENT_HOME_DIR"

  local pkg ver cmd home_var home_dir
  case "$AGENT" in
    claude)
      pkg="@anthropic-ai/claude-code"
      ver=$BLACKBOX_CLAUDE_VERSION
      cmd=claude
      home_var=CLAUDE_CONFIG_DIR
      home_dir="$AGENT_HOME_DIR/claude"
      ;;
    codex)
      pkg="@openai/codex"
      ver=$BLACKBOX_CODEX_VERSION
      cmd=codex
      home_var=CODEX_HOME
      home_dir="$AGENT_HOME_DIR/codex"
      ;;
    *)
      die "internal error: unexpected agent $AGENT"
      ;;
  esac

  mkdir -p "$home_dir"
  chmod 700 "$home_dir"

  if [ ! -f "$AGENT_DIR/package.json" ]; then
    printf '{\n  "name": "blackbox-agents",\n  "version": "1.0.0",\n  "private": true\n}\n' >"$AGENT_DIR/package.json"
  fi

  local installed
  installed=$(pkg_version "$AGENT_DIR/node_modules/$pkg/package.json")
  if [ "$installed" != "$ver" ] || [ ! -e "$AGENT_DIR/node_modules/.bin/$cmd" ]; then
    npm install --prefix "$AGENT_DIR" --cache "$NPM_CACHE_DIR" --save-exact --no-audit --no-fund \
      "$pkg@$ver" </dev/null
  fi

  if [ "$AGENT" = claude ]; then
    if ! CLAUDE_CONFIG_DIR="$home_dir" "$AGENT_DIR/node_modules/.bin/claude" --version >/dev/null 2>&1; then
      (cd "$AGENT_DIR/node_modules/@anthropic-ai/claude-code" && "$NODE_BIN" install.cjs)
    fi
  fi

  env "$home_var=$home_dir" "$AGENT_DIR/node_modules/.bin/$cmd" --version </dev/null
}

write_wrapper() {
  local name=$1
  local body=$2
  local path="$WRAPPER_DIR/$name"
  printf '%s\n' "$body" >"$path"
  chmod 755 "$path"
}

write_wrappers() {
  log "wrappers"
  mkdir -p "$WRAPPER_DIR"

  write_wrapper rea "$(cat <<EOF
#!/usr/bin/env bash
# REA wrapper installed by Blackbox. Never runs "rea setup".
set -euo pipefail
export GHIDRA_INSTALL_DIR="\${GHIDRA_INSTALL_DIR:-$GHIDRA_DIR}"
export JAVA_HOME="\${JAVA_HOME:-$JDK_DIR}"
export PATH="\$JAVA_HOME/bin:\$PATH"
exec "$NODE_BIN" "$REA_DIR/node_modules/rea-agents/scripts/rea.mjs" "\$@"
EOF
)"

  write_wrapper reverse-api-engineer "$(cat <<EOF
#!/usr/bin/env bash
# reverse-api-engineer wrapper installed by Blackbox.
# RAE_HOME must stay short: the browser TMPDIR is
# \$RAE_HOME/runs/tmp-<run>-<id>/browser-temporary, and headless Chrome fails
# when that path is longer than about 64 characters.
set -euo pipefail
export RAE_HOME="\${RAE_HOME:-$RAE_HOME}"
export PLAYWRIGHT_BROWSERS_PATH="\${PLAYWRIGHT_BROWSERS_PATH:-$PLAYWRIGHT_BROWSERS_PATH}"
export CLAUDE_CONFIG_DIR="\${CLAUDE_CONFIG_DIR:-$AGENT_HOME_DIR/claude}"
export CODEX_HOME="\${CODEX_HOME:-$AGENT_HOME_DIR/codex}"
export DISABLE_AUTOUPDATER="\${DISABLE_AUTOUPDATER:-1}"
exec "$UV_TOOL_DIR/reverse-api-engineer/bin/reverse-api-engineer" "\$@"
EOF
)"

  write_wrapper androguard "$(cat <<EOF
#!/usr/bin/env bash
# androguard wrapper installed by Blackbox.
set -euo pipefail
export UV_TOOL_DIR="\${UV_TOOL_DIR:-$UV_TOOL_DIR}"
export UV_TOOL_BIN_DIR="\${UV_TOOL_BIN_DIR:-$UV_TOOL_BIN_DIR}"
export UV_CACHE_DIR="\${UV_CACHE_DIR:-$UV_CACHE_DIR}"
exec "$UV_TOOL_BIN_DIR/androguard" "\$@"
EOF
)"

  write_wrapper blackbox-doctor "$(cat <<EOF
#!/usr/bin/env bash
# Read-only Blackbox status check. Installed by Blackbox.
set -euo pipefail
export BLACKBOX_PREFIX="\${BLACKBOX_PREFIX:-$BLACKBOX_PREFIX}"
export RAE_HOME="\${RAE_HOME:-$RAE_HOME}"
if [ ! -f "$BLACKBOX_ROOT/install.sh" ]; then
  echo "blackbox-doctor: missing $BLACKBOX_ROOT/install.sh; download install.sh and rerun it" >&2
  exit 1
fi
exec bash "$BLACKBOX_ROOT/install.sh" --check "\$@"
EOF
)"

  if [ "$AGENT" = claude ]; then
    write_wrapper claude "$(cat <<EOF
#!/usr/bin/env bash
# Claude Code wrapper installed by Blackbox.
set -euo pipefail
export CLAUDE_CONFIG_DIR="\${CLAUDE_CONFIG_DIR:-$AGENT_HOME_DIR/claude}"
export DISABLE_AUTOUPDATER="\${DISABLE_AUTOUPDATER:-1}"
exec "$AGENT_DIR/node_modules/@anthropic-ai/claude-code/bin/claude.exe" "\$@"
EOF
)"
  fi

  if [ "$AGENT" = codex ]; then
    write_wrapper codex "$(cat <<EOF
#!/usr/bin/env bash
# OpenAI Codex CLI wrapper installed by Blackbox.
set -euo pipefail
export CODEX_HOME="\${CODEX_HOME:-$AGENT_HOME_DIR/codex}"
exec "$NODE_BIN" "$AGENT_DIR/node_modules/@openai/codex/bin/codex.js" "\$@"
EOF
)"
  fi
}

our_link() {
  local dest=$1
  local src=$2
  [ -L "$dest" ] || return 1
  local target
  target=$(readlink "$dest")
  [ "$target" = "$src" ] && return 0
  case "$target" in
    "$WRAPPER_DIR"/*) return 0 ;;
    *) return 1 ;;
  esac
}

place_link() {
  local src=$1
  local dest=$2
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    if our_link "$dest" "$src"; then
      if [ "${#SUDO[@]}" -gt 0 ]; then
        "${SUDO[@]}" ln -sfn "$src" "$dest"
      else
        ln -sfn "$src" "$dest"
      fi
      return 0
    fi
    die "refusing to overwrite existing $dest"
  fi
  if [ "${#SUDO[@]}" -gt 0 ]; then
    "${SUDO[@]}" ln -s "$src" "$dest"
  else
    ln -s "$src" "$dest"
  fi
}

choose_bin_dir() {
  if [ -d /usr/local/bin ] && [ -w /usr/local/bin ]; then
    BIN_DIR=/usr/local/bin
    SUDO=()
    return 0
  fi
  if command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
    BIN_DIR=/usr/local/bin
    SUDO=(sudo -n)
    return 0
  fi
  BIN_DIR="${HOME}/.local/bin"
  mkdir -p "$BIN_DIR"
  PATH_HINT=1
  SUDO=()
}

link_wrappers() {
  choose_bin_dir
  log "command links in $BIN_DIR"
  place_link "$WRAPPER_DIR/rea" "$BIN_DIR/rea"
  place_link "$WRAPPER_DIR/rea" "$BIN_DIR/rea-agents"
  place_link "$WRAPPER_DIR/reverse-api-engineer" "$BIN_DIR/reverse-api-engineer"
  place_link "$WRAPPER_DIR/reverse-api-engineer" "$BIN_DIR/rae"
  place_link "$WRAPPER_DIR/androguard" "$BIN_DIR/androguard"
  place_link "$WRAPPER_DIR/blackbox-doctor" "$BIN_DIR/blackbox-doctor"
  if [ "$AGENT" = claude ]; then
    place_link "$WRAPPER_DIR/claude" "$BIN_DIR/claude"
  fi
  if [ "$AGENT" = codex ]; then
    place_link "$WRAPPER_DIR/codex" "$BIN_DIR/codex"
  fi
}

print_login_hint() {
  if [ "$AGENT" = none ]; then
    return 0
  fi
  printf '\nThe installer does not log in. Authenticate later in an interactive terminal:\n'
  if [ "$AGENT" = claude ]; then
    printf '  %s/claude auth login --claudeai\n' "$BIN_DIR"
    printf '  Then paste the code if the browser cannot return to this machine.\n'
    printf '  Check with: %s/claude auth status\n' "$BIN_DIR"
  fi
  if [ "$AGENT" = codex ]; then
    printf "  %s/codex -c 'cli_auth_credentials_store=\"file\"' login --device-auth\n" "$BIN_DIR"
    printf '  Check with: %s/codex login status\n' "$BIN_DIR"
  fi
}

json_healthy() {
  python3 -c 'import json,sys; data=json.load(sys.stdin); raise SystemExit(0 if data.get("healthy") is True else 1)'
}

json_dry_run_ok() {
  python3 -c 'import json,sys; data=json.load(sys.stdin); status=data.get("status"); print("rae dry-run:", status); raise SystemExit(0 if status == "ok" else 1)'
}

run_checks() {
  log "checks"
  "$WRAPPER_DIR/rea" --version </dev/null
  local doctor
  doctor=$("$WRAPPER_DIR/rea" doctor --provider ghidra --json </dev/null)
  printf '%s\n' "$doctor" | json_healthy
  printf 'rea ghidra healthy: true\n'

  "$WRAPPER_DIR/reverse-api-engineer" --version </dev/null
  local dry
  dry=$("$WRAPPER_DIR/reverse-api-engineer" agent --headless --dry-run -u https://example.com -p "List the links" </dev/null)
  printf '%s\n' "$dry" | json_dry_run_ok

  "$WRAPPER_DIR/androguard" --version </dev/null

  if [ "$AGENT" = claude ]; then
    "$WRAPPER_DIR/claude" --version </dev/null
  fi
  if [ "$AGENT" = codex ]; then
    "$WRAPPER_DIR/codex" --version </dev/null
  fi

  log "disk usage"
  du -sh "$BLACKBOX_ROOT" "$RAE_HOME"
}

persist_installer() {
  local src=""
  if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    src=$(resolve_abs "${BASH_SOURCE[0]}")
  fi
  if [ -n "$src" ] && [ -f "$src" ]; then
    cp "$src" "$BLACKBOX_ROOT/install.sh"
    chmod 755 "$BLACKBOX_ROOT/install.sh"
    return 0
  fi
  if [ -f "$BLACKBOX_ROOT/install.sh" ]; then
    return 0
  fi
  # curl | bash has no readable script path. Keep a note; --check still works
  # from a downloaded install.sh, and blackbox-doctor will explain the gap.
  printf 'warning: could not persist install.sh; download it and rerun to enable blackbox-doctor\n' >&2
}

inventory_agent() {
  if [ -f "$INVENTORY_FILE" ]; then
    awk '/^agent:/{print $2; exit}' "$INVENTORY_FILE"
  fi
}

detect_agent_for_check() {
  local found
  if [ "$AGENT_SET" -eq 1 ]; then
    return 0
  fi
  found=$(inventory_agent || true)
  case "$found" in
    claude | codex) AGENT=$found ;;
    *)
      if [ -x "$WRAPPER_DIR/claude" ]; then
        AGENT=claude
      elif [ -x "$WRAPPER_DIR/codex" ]; then
        AGENT=codex
      else
        AGENT=none
      fi
      ;;
  esac
}

print_check_row() {
  printf '%-28s %-12s %-18s %-10s %s\n' "$1" "$2" "$3" "$5" "$4"
}

mark_check_fail() {
  CHECK_FAILED=1
}

check_jdk() {
  local installed="MISSING" health="missing"
  if [ -x "$JDK_DIR/bin/java" ] && [ -x "$JDK_DIR/bin/javac" ]; then
    installed=$("$JDK_DIR/bin/java" -version 2>&1 | awk -F '"' '/version/{print $2; exit}')
    if printf '%s' "$installed" | grep -q '^25'; then
      health="ok"
    else
      installed="OUTDATED"
      health="unhealthy"
      mark_check_fail
    fi
  else
    mark_check_fail
  fi
  print_check_row "jdk25" "25" "$installed" "$JDK_DIR" "$health"
}

check_ghidra() {
  local installed="MISSING" health="missing"
  if [ -f "$GHIDRA_DIR/Ghidra/application.properties" ] && [ -x "$GHIDRA_DIR/support/analyzeHeadless" ]; then
    installed=$(awk -F= '/^application.version=/{print $2; exit}' "$GHIDRA_DIR/Ghidra/application.properties")
    if [ "$installed" = "$BLACKBOX_GHIDRA_VERSION" ]; then
      health="ok"
    else
      installed="OUTDATED"
      health="unhealthy"
      mark_check_fail
    fi
  else
    mark_check_fail
  fi
  print_check_row "ghidra" "$BLACKBOX_GHIDRA_VERSION" "$installed" "$GHIDRA_DIR" "$health"
}

check_rea() {
  local installed="MISSING" health="missing"
  if [ -n "$NODE_BIN" ] && [ -f "$REA_DIR/node_modules/rea-agents/package.json" ]; then
    installed=$(rea_installed_version)
    if [ "$installed" = "$BLACKBOX_REA_VERSION" ] && [ -f "$REA_DIR/node_modules/rea-agents/scripts/rea.mjs" ]; then
      health="ok"
    else
      installed="OUTDATED"
      health="unhealthy"
      mark_check_fail
    fi
  else
    mark_check_fail
  fi
  print_check_row "rea-agents" "$BLACKBOX_REA_VERSION" "$installed" "$REA_DIR" "$health"
}

check_rae() {
  local installed="MISSING" health="missing"
  local bin
  bin=$(rae_bin)
  if [ -x "$bin" ]; then
    installed=$("$bin" --version 2>/dev/null | awk '{print $NF}')
    if [ "$installed" = "$BLACKBOX_RAE_VERSION" ]; then
      health="ok"
    else
      installed="OUTDATED"
      health="unhealthy"
      mark_check_fail
    fi
  else
    mark_check_fail
  fi
  print_check_row "reverse-api-engineer" "$BLACKBOX_RAE_VERSION" "$installed" "$bin" "$health"
}

check_playwright() {
  local installed="MISSING" health="missing"
  if [ -d "$PLAYWRIGHT_BROWSERS_PATH" ] && find "$PLAYWRIGHT_BROWSERS_PATH" -maxdepth 1 -type d -name 'chromium*' | grep -q .; then
    installed="present"
    health="ok"
  else
    mark_check_fail
  fi
  print_check_row "playwright-chromium" "chromium" "$installed" "$PLAYWRIGHT_BROWSERS_PATH" "$health"
}

check_androguard() {
  local installed="MISSING" health="missing"
  local bin="$UV_TOOL_BIN_DIR/androguard"
  if [ -x "$bin" ]; then
    installed=$("$bin" --version 2>/dev/null | awk '{print $NF}')
    if [ "$installed" = "$BLACKBOX_ANDROGUARD_VERSION" ]; then
      health="ok"
    else
      installed="OUTDATED"
      health="unhealthy"
      mark_check_fail
    fi
  else
    mark_check_fail
  fi
  print_check_row "androguard" "$BLACKBOX_ANDROGUARD_VERSION" "$installed" "$bin" "$health"
}

check_rae_home() {
  local installed="MISSING" health="missing"
  if [ -d "$RAE_HOME" ] && [ -f "$RAE_HOME/config.json" ]; then
    installed="present"
    health="ok"
  else
    mark_check_fail
  fi
  print_check_row "rae-home" "config.json" "$installed" "$RAE_HOME" "$health"
}

check_wrapper() {
  local name=$1
  local path="$WRAPPER_DIR/$name"
  local installed="MISSING" health="missing"
  if [ -x "$path" ]; then
    installed="present"
    health="ok"
  else
    mark_check_fail
  fi
  print_check_row "wrapper-$name" "present" "$installed" "$path" "$health"
}

check_rea_doctor() {
  local health="unhealthy"
  local installed="MISSING"
  if [ -x "$WRAPPER_DIR/rea" ]; then
    installed="present"
    if "$WRAPPER_DIR/rea" doctor --provider ghidra --json </dev/null 2>/dev/null | json_healthy; then
      health="ok"
    else
      mark_check_fail
    fi
  else
    mark_check_fail
  fi
  print_check_row "rea-ghidra-doctor" "healthy" "$installed" "$WRAPPER_DIR/rea" "$health"
}

check_rae_dry_run() {
  local health="unhealthy"
  local installed="MISSING"
  if [ -x "$WRAPPER_DIR/reverse-api-engineer" ]; then
    installed="present"
    if "$WRAPPER_DIR/reverse-api-engineer" agent --headless --dry-run -u https://example.com -p "List the links" </dev/null 2>/dev/null | json_dry_run_ok >/dev/null; then
      health="ok"
    else
      mark_check_fail
    fi
  else
    mark_check_fail
  fi
  print_check_row "rae-dry-run" "status=ok" "$installed" "https://example.com" "$health"
}

check_agent_cli() {
  local name=$1
  local expected=$2
  local wrapper="$WRAPPER_DIR/$name"
  local installed="MISSING" health="missing"
  if [ -x "$wrapper" ]; then
    installed=$("$wrapper" --version 2>/dev/null | awk '{print $NF}')
    if [ "$installed" = "$expected" ]; then
      health="ok"
    else
      installed="OUTDATED"
      health="unhealthy"
      mark_check_fail
    fi
  else
    mark_check_fail
  fi
  print_check_row "$name" "$expected" "$installed" "$wrapper" "$health"
}

run_check_table() {
  CHECK_FAILED=0
  detect_agent_for_check
  printf 'Blackbox check\n'
  printf 'prefix: %s\n' "$BLACKBOX_PREFIX"
  printf 'root:   %s\n' "$BLACKBOX_ROOT"
  printf 'rae:    %s\n\n' "$RAE_HOME"
  print_check_row "COMPONENT" "EXPECTED" "INSTALLED" "PATH" "HEALTH"
  check_jdk
  check_ghidra
  check_rea
  check_rae
  check_playwright
  check_androguard
  check_rae_home
  check_wrapper rea
  check_wrapper reverse-api-engineer
  check_wrapper androguard
  check_wrapper blackbox-doctor
  check_rea_doctor
  check_rae_dry_run
  if [ "$AGENT" = claude ]; then
    check_wrapper claude
    check_agent_cli claude "$BLACKBOX_CLAUDE_VERSION"
  fi
  if [ "$AGENT" = codex ]; then
    check_wrapper codex
    check_agent_cli codex "$BLACKBOX_CODEX_VERSION"
  fi
  if [ "$CHECK_FAILED" -eq 0 ]; then
    printf '\nAll checked components are present and healthy.\n'
    return 0
  fi
  printf '\nOne or more components are missing, outdated, or unhealthy.\n'
  return 1
}

run_repair() {
  log "repair: checking current state"
  run_check_table || true

  NODE_BIN=$(command -v node)
  persist_installer

  if [ ! -x "$JDK_DIR/bin/javac" ] || ! "$JDK_DIR/bin/java" -version 2>&1 | grep -q 'version "25'; then
    install_jdk
  fi
  if [ ! -x "$GHIDRA_DIR/support/analyzeHeadless" ] \
    || ! grep -q "application.version=$BLACKBOX_GHIDRA_VERSION" "$GHIDRA_DIR/Ghidra/application.properties"; then
    install_ghidra
  fi
  if [ "$(rea_installed_version)" != "$BLACKBOX_REA_VERSION" ] \
    || [ ! -f "$REA_DIR/node_modules/rea-agents/scripts/rea.mjs" ]; then
    install_rea
  fi

  export_uv_env
  local rae_bin_path rae_py
  rae_bin_path=$(rae_bin)
  rae_py=$(rae_python)
  if [ ! -x "$rae_bin_path" ] || ! "$rae_bin_path" --version 2>/dev/null | grep -q "$BLACKBOX_RAE_VERSION"; then
    install_rae
  else
    if [ ! -d "$PLAYWRIGHT_BROWSERS_PATH" ] \
      || ! find "$PLAYWRIGHT_BROWSERS_PATH" -maxdepth 1 -type d -name 'chromium*' | grep -q .; then
      log "Playwright Chromium"
      "$rae_py" -m playwright install chromium </dev/null
    fi
  fi

  if [ ! -x "$UV_TOOL_BIN_DIR/androguard" ] \
    || ! "$UV_TOOL_BIN_DIR/androguard" --version 2>/dev/null | grep -q "$BLACKBOX_ANDROGUARD_VERSION"; then
    install_androguard
  fi

  if [ ! -f "$RAE_HOME/config.json" ]; then
    write_rae_config
  fi

  detect_agent_for_check
  if [ "$AGENT" != none ]; then
    install_agent
  fi

  write_wrappers
  link_wrappers
  write_inventory

  log "repair: re-check"
  run_check_table
}

write_inventory() {
  local now
  now=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
  cat >"$INVENTORY_FILE" <<EOF
Blackbox toolkit inventory
generated: $now
prefix: $BLACKBOX_PREFIX
root: $BLACKBOX_ROOT
rae_home: $RAE_HOME
bin_dir: $BIN_DIR
agent: $AGENT

rea-agents: $BLACKBOX_REA_VERSION
ghidra: $BLACKBOX_GHIDRA_VERSION
ghidra_dir: $GHIDRA_DIR
jdk_dir: $JDK_DIR
reverse-api-engineer: $BLACKBOX_RAE_VERSION
androguard: $BLACKBOX_ANDROGUARD_VERSION
claude: $([ "$AGENT" = claude ] && printf '%s' "$BLACKBOX_CLAUDE_VERSION" || printf 'not installed')
codex: $([ "$AGENT" = codex ] && printf '%s' "$BLACKBOX_CODEX_VERSION" || printf 'not installed')

wrappers: $WRAPPER_DIR
playwright_browsers: $PLAYWRIGHT_BROWSERS_PATH
uv_tools: $UV_TOOL_DIR
inventory: $INVENTORY_FILE
EOF
  printf '%s\n' "$MARKER_NAME" >"$BLACKBOX_ROOT/$MARKER_NAME"
  log "inventory written to $INVENTORY_FILE"
}

main() {
  parse_args "$@"
  check_platform

  if [ "$MODE" = check ]; then
    need_cmd python3
    NODE_BIN=$(command -v node || true)
    refresh_paths
    run_check_table
    exit $?
  fi

  check_prereqs

  ensure_dir "$BLACKBOX_PREFIX"
  refresh_paths
  assert_durable_path "$BLACKBOX_PREFIX" "BLACKBOX_PREFIX"
  assert_durable_path "$BLACKBOX_ROOT" "BLACKBOX_ROOT"
  assert_durable_path "$RAE_HOME" "RAE_HOME"
  warn_rae_home_length

  ensure_dir "$BLACKBOX_ROOT"
  ensure_dir "$RAE_HOME"
  ensure_dir "$NPM_CACHE_DIR"
  ensure_dir "$UV_CACHE_DIR"
  ensure_dir "$PLAYWRIGHT_BROWSERS_PATH"

  if [ "$MODE" = repair ]; then
    run_repair
    exit $?
  fi

  persist_installer
  install_jdk
  install_ghidra
  install_rea
  install_rae
  install_androguard
  write_rae_config
  install_agent
  write_wrappers
  link_wrappers
  write_inventory
  run_checks
  print_login_hint

  if [ "$PATH_HINT" -eq 1 ]; then
    printf '\n%s is not on PATH for every shell. Add this line to your profile:\n' "$BIN_DIR"
    # Literal $PATH is intentional in the hint printed for the user.
    # shellcheck disable=SC2016
    printf '  export PATH="%s:$PATH"\n' "$BIN_DIR"
  fi

  printf '\nBlackbox install complete.\n'
}

main "$@"
