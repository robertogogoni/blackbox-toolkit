# Blackbox toolkit

[![CI](https://github.com/robertogogoni/blackbox-toolkit/actions/workflows/ci.yml/badge.svg)](https://github.com/robertogogoni/blackbox-toolkit/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![REA 7.2.0](https://img.shields.io/badge/REA-7.2.0-informational)](https://github.com/morluto/rea)
[![Ghidra 12.2](https://img.shields.io/badge/Ghidra-12.2-informational)](https://github.com/NationalSecurityAgency/ghidra/releases/tag/Ghidra_12.2_build)

One-command installer for **Blackbox**, a reverse-engineering toolkit that runs on a Debian/Ubuntu-like x86_64 Linux machine (including a Grok Bot cloud computer). It installs REA with Ghidra, reverse-api-engineer, androguard, and optionally one coding-agent CLI.

Durable files go under `/workspace` by default. Directories named `dist`, `build`, `out`, `coverage`, or `target`, and dot-cache directories under `/workspace`, are wiped when the machine is replaced, so this installer never stores the toolkit there.

![Blackbox doctor and REA search demo](docs/blackbox-demo.gif)

## What can it do?

Ask a coding agent, or run the matching CLI yourself:

- **Is this file safe?** Inspect a local binary or APK with REA or androguard before you trust it. Prefer static analysis; never execute an untrusted sample.
- **What does this app send to the internet?** Search strings, decompile interesting procedures, and review network-related code paths on software you own or are authorized to examine.
- **Make an API client for this site.** Use reverse-api-engineer on a site you own or are authorized to test, then review the generated client before running it.

```bash
blackbox-doctor
rea search /bin/ls entry --kind procedures --provider ghidra --json
```

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/robertogogoni/blackbox-toolkit/main/install.sh | bash -s -- --agent claude
```

The script is idempotent and safe to rerun. It never runs `rea setup` or `npx rea-agents setup`. Those commands only register MCP clients and install a skill; the REA CLI and stdio MCP server work without them.

The installer does **not** log in to any coding agent. After `--agent claude` or `--agent codex`, it prints the device-login command to run yourself.

### Review before running

If you prefer not to pipe a remote script into a shell, download `install.sh`, read it, then run the local copy:

```bash
curl -fsSL https://raw.githubusercontent.com/robertogogoni/blackbox-toolkit/main/install.sh -o install.sh
less install.sh
bash install.sh --agent claude
```

Inspect the pinned versions, download URLs, checksums, and install paths before you execute it.

### Flags and environment

| Name | Default | Purpose |
| --- | --- | --- |
| `--agent claude\|codex\|none` | `none` | Install that agent CLI under the prefix and set `RAE_HOME/config.json` `sdk` |
| `--prefix DIR` / `BLACKBOX_PREFIX` | `/workspace` | Durable install prefix |
| `--check` | off | Read-only status table; exit non-zero if anything is missing or unhealthy |
| `--repair` | off | Check, install or upgrade only missing or outdated components, then re-check |
| `RAE_HOME` | `/workspace/rae` | reverse-api-engineer data and config. Keep this path short |
| `BLACKBOX_REA_VERSION` | `7.2.0` | `rea-agents` pin |
| `BLACKBOX_RAE_VERSION` | `0.20.0` | `reverse-api-engineer` pin |
| `BLACKBOX_ANDROGUARD_VERSION` | `4.1.4` | androguard pin |
| `BLACKBOX_CLAUDE_VERSION` | `2.1.358` | `@anthropic-ai/claude-code` pin |
| `BLACKBOX_CODEX_VERSION` | `0.180.0` | `@openai/codex` pin |
| `BLACKBOX_GHIDRA_VERSION` | `12.2` | Expected Ghidra version |
| `BLACKBOX_GHIDRA_URL` | official NSA GitHub zip for 12.2 | Ghidra download URL |
| `BLACKBOX_GHIDRA_SHA256` | pin for the default zip | SHA-256 of the Ghidra zip; empty skips the check |
| `BLACKBOX_JDK_URL` | Temurin 25.0.5.1+2 linux x64 | JDK tarball URL |
| `BLACKBOX_JDK_SHA256` | pin for the default tarball | SHA-256 of the JDK tarball; empty skips the check |

Prerequisites already expected on the machine: `node`/`npm` (Node 22.23.4+, 24.22.1+, or 26.12.1+), `python3` 3.11+, `uv`, `curl`, `unzip`. Passwordless `sudo` is optional: wrappers go to `/usr/local/bin` when that directory is writable or `sudo -n` works, otherwise to `~/.local/bin`.

## What gets installed

Approximate disk use is **about 3.5 GB**.

| Component | Location | Notes |
| --- | --- | --- |
| Temurin JDK 25 | `$BLACKBOX_PREFIX/blackbox/jdk25` | Required by Ghidra 12.2 |
| Ghidra 12.2 | `$BLACKBOX_PREFIX/blackbox/ghidra` | Official NSA GitHub release |
| REA (`rea-agents` 7.2.0) | `$BLACKBOX_PREFIX/blackbox/rea` | Local npm install, exact pin |
| reverse-api-engineer 0.20.0 | `$BLACKBOX_PREFIX/blackbox/uv-tools` | `uv tool install` with extras `manual` and `codex` |
| Playwright Chromium | `$BLACKBOX_PREFIX/blackbox/playwright-browsers` | `PLAYWRIGHT_BROWSERS_PATH` |
| androguard 4.1.4 | `$BLACKBOX_PREFIX/blackbox/uv-bin` | `uv tool install` |
| Optional Claude Code or Codex CLI | `$BLACKBOX_PREFIX/blackbox/agents` | Config in `agent-homes/` (`CLAUDE_CONFIG_DIR` / `CODEX_HOME`) |
| reverse-api-engineer home | `/workspace/rae` | Short path on purpose |
| Inventory | `$BLACKBOX_PREFIX/blackbox/inventory.txt` | Versions and paths from the last run |

Commands: `rea`, `rea-agents`, `reverse-api-engineer`, `rae`, `androguard`, `blackbox-doctor`, and `claude` or `codex` when requested.

The installer refuses to overwrite an unrelated existing binary of the same name.

### Check and repair

`install.sh --check` is read-only. It prints a table of every component with the expected version, the installed version (`MISSING` or `OUTDATED` when needed), the path, and a health result. It exits non-zero if anything is missing or unhealthy.

```bash
bash install.sh --check
blackbox-doctor
```

`blackbox-doctor` is the PATH wrapper for `--check`.

`install.sh --repair` runs the check, installs or upgrades only the missing or outdated pieces, then checks again:

```bash
bash install.sh --repair --agent none
```

Plain `bash install.sh` still performs a full idempotent install.

## Manual install (do it yourself)

These steps install the same pinned components as `install.sh`, without running the script. They assume a Debian/Ubuntu-like x86_64 machine with `node`/`npm`, `python3` 3.11+, `uv`, `curl`, and `unzip`. Keep durable files under `/workspace`. Do not install into `dist`, `build`, `out`, `coverage`, `target`, or dot-cache directories under `/workspace`.

Set the shared paths first:

```bash
export BLACKBOX_ROOT=/workspace/blackbox
export RAE_HOME=/workspace/rae
export JAVA_HOME="$BLACKBOX_ROOT/jdk25"
export GHIDRA_INSTALL_DIR="$BLACKBOX_ROOT/ghidra"
export UV_TOOL_DIR="$BLACKBOX_ROOT/uv-tools"
export UV_TOOL_BIN_DIR="$BLACKBOX_ROOT/uv-bin"
export UV_CACHE_DIR="$BLACKBOX_ROOT/uv-cache"
export PLAYWRIGHT_BROWSERS_PATH="$BLACKBOX_ROOT/playwright-browsers"
export CLAUDE_CONFIG_DIR="$BLACKBOX_ROOT/agent-homes/claude"
export CODEX_HOME="$BLACKBOX_ROOT/agent-homes/codex"
mkdir -p "$BLACKBOX_ROOT" "$RAE_HOME" "$UV_CACHE_DIR" "$PLAYWRIGHT_BROWSERS_PATH"
chmod 700 "$RAE_HOME"
```

`RAE_HOME` must stay short. reverse-api-engineer points headless Chrome `TMPDIR` at `$RAE_HOME/runs/tmp-<run>-<id>/browser-temporary`, and Chrome fails when that path is longer than about 64 characters. `/workspace/rae` is the intended default.

### 1. Eclipse Temurin JDK 25

Official site: [adoptium.net](https://adoptium.net) ([Temurin 25 releases](https://adoptium.net/temurin/releases/?version=25)).

Ghidra 12.2 needs JDK 25. This toolkit pins Temurin **25.0.5.1+2** for linux x64.

```bash
curl -fL --retry 4 --retry-delay 4 \
  -o /tmp/OpenJDK25U-jdk_x64_linux_hotspot_25.0.5.1_2.tar.gz \
  "https://github.com/adoptium/temurin25-binaries/releases/download/jdk-25.0.5.1%2B2/OpenJDK25U-jdk_x64_linux_hotspot_25.0.5.1_2.tar.gz"
echo "760f91b22c3efc9bd1b64ff950598231be82928cc807e30691a0e7a2995a62c0  /tmp/OpenJDK25U-jdk_x64_linux_hotspot_25.0.5.1_2.tar.gz" | sha256sum -c
mkdir -p "$JAVA_HOME"
tar -xzf /tmp/OpenJDK25U-jdk_x64_linux_hotspot_25.0.5.1_2.tar.gz -C "$JAVA_HOME" --strip-components=1
```

Verify:

```bash
"$JAVA_HOME/bin/java" -version
"$JAVA_HOME/bin/javac" -version
```

Expect `25.0.5.1`.

### 2. Ghidra 12.2

Official releases: [github.com/NationalSecurityAgency/ghidra/releases](https://github.com/NationalSecurityAgency/ghidra/releases) ([Ghidra 12.2](https://github.com/NationalSecurityAgency/ghidra/releases/tag/Ghidra_12.2_build)).

```bash
curl -fL --retry 4 --retry-delay 4 \
  -o /tmp/ghidra_12.2_PUBLIC_20261016.zip \
  "https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_12.2_build/ghidra_12.2_PUBLIC_20261016.zip"
echo "2c2cd776db3c1f6a097ba418922378ac3649cadd5e844a6f5f088ae628a7be67  /tmp/ghidra_12.2_PUBLIC_20261016.zip" | sha256sum -c
rm -rf /tmp/ghidra-extract "$GHIDRA_INSTALL_DIR"
mkdir -p /tmp/ghidra-extract
unzip -q /tmp/ghidra_12.2_PUBLIC_20261016.zip -d /tmp/ghidra-extract
mv /tmp/ghidra-extract/ghidra_12.2_PUBLIC "$GHIDRA_INSTALL_DIR"
```

Verify:

```bash
grep application.version "$GHIDRA_INSTALL_DIR/Ghidra/application.properties"
test -x "$GHIDRA_INSTALL_DIR/support/analyzeHeadless"
```

Expect `application.version=12.2`. `GHIDRA_INSTALL_DIR` must be the extracted release root that contains `Ghidra/application.properties`.

### 3. REA (`rea-agents` 7.2.0)

Official sources: [github.com/morluto/rea](https://github.com/morluto/rea) and npm [`rea-agents`](https://www.npmjs.com/package/rea-agents).

```bash
mkdir -p "$BLACKBOX_ROOT/rea" "$BLACKBOX_ROOT/npm-cache"
npm install --prefix "$BLACKBOX_ROOT/rea" --cache "$BLACKBOX_ROOT/npm-cache" \
  --save-exact --no-audit --no-fund rea-agents@7.2.0
```

Do **not** run `rea setup` or `npx rea-agents setup` unless you want those commands to rewrite MCP client configs and install a skill. The CLI and stdio MCP server work without setup.

Verify:

```bash
export PATH="$JAVA_HOME/bin:$PATH"
node "$BLACKBOX_ROOT/rea/node_modules/rea-agents/scripts/rea.mjs" --version
node "$BLACKBOX_ROOT/rea/node_modules/rea-agents/scripts/rea.mjs" doctor --provider ghidra --json
```

Expect version `7.2.0` and `"healthy": true` in the doctor JSON. Both `GHIDRA_INSTALL_DIR` and `JAVA_HOME` must be set.

### 4. reverse-api-engineer 0.20.0

Official source: [github.com/kalil0321/reverse-api-engineer](https://github.com/kalil0321/reverse-api-engineer) ([PyPI](https://pypi.org/project/reverse-api-engineer/), [docs](https://reverseapi.dev/docs)).

```bash
uv tool install --force "reverse-api-engineer[manual,codex]==0.20.0"
mkdir -p "$RAE_HOME"
printf '{\n  "sdk": "claude"\n}\n' > "$RAE_HOME/config.json"
```

Use `"sdk": "codex"` instead if you install Codex CLI rather than Claude Code.

Verify:

```bash
"$UV_TOOL_DIR/reverse-api-engineer/bin/reverse-api-engineer" --version
```

Expect `0.20.0`.

### 5. Playwright Chromium

Official site: [playwright.dev](https://playwright.dev) ([Python browsers](https://playwright.dev/python/docs/browsers)).

Install the browser into the durable prefix, using the reverse-api-engineer tool environment:

```bash
"$UV_TOOL_DIR/reverse-api-engineer/bin/python" -m playwright install chromium
```

If Chromium fails to start because OS libraries are missing and passwordless `sudo` works:

```bash
sudo -n env PLAYWRIGHT_BROWSERS_PATH="$PLAYWRIGHT_BROWSERS_PATH" \
  "$UV_TOOL_DIR/reverse-api-engineer/bin/python" -m playwright install-deps chromium
"$UV_TOOL_DIR/reverse-api-engineer/bin/python" -m playwright install chromium
```

Verify:

```bash
ls "$PLAYWRIGHT_BROWSERS_PATH"
RAE_HOME="$RAE_HOME" PLAYWRIGHT_BROWSERS_PATH="$PLAYWRIGHT_BROWSERS_PATH" \
  "$UV_TOOL_DIR/reverse-api-engineer/bin/reverse-api-engineer" \
  agent --headless --dry-run -u https://example.com -p "List the links"
```

Expect Chromium directories under `$PLAYWRIGHT_BROWSERS_PATH` and a dry-run JSON object with `"status": "ok"`. A dry-run can still succeed when the selected agent is not logged in.

### 6. androguard 4.1.4

Official source: [github.com/androguard/androguard](https://github.com/androguard/androguard) ([PyPI](https://pypi.org/project/androguard/)).

```bash
uv tool install --force "androguard==4.1.4"
```

Verify:

```bash
"$UV_TOOL_BIN_DIR/androguard" --version
```

Expect `androguard, version 4.1.4`.

### 7. Optional Claude Code 2.1.358

Official source: [github.com/anthropics/claude-code](https://github.com/anthropics/claude-code).

```bash
mkdir -p "$BLACKBOX_ROOT/agents" "$CLAUDE_CONFIG_DIR"
chmod 700 "$BLACKBOX_ROOT/agent-homes" "$CLAUDE_CONFIG_DIR"
npm install --prefix "$BLACKBOX_ROOT/agents" --cache "$BLACKBOX_ROOT/npm-cache" \
  --save-exact --no-audit --no-fund @anthropic-ai/claude-code@2.1.358
```

If `claude --version` fails after npm install:

```bash
(cd "$BLACKBOX_ROOT/agents/node_modules/@anthropic-ai/claude-code" && node install.cjs)
```

Verify:

```bash
CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR" \
  "$BLACKBOX_ROOT/agents/node_modules/.bin/claude" --version
```

Expect `2.1.358`. This README does not log you in. To authenticate later:

```bash
CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR" \
  "$BLACKBOX_ROOT/agents/node_modules/.bin/claude" auth login --claudeai
```

### 8. Optional Codex CLI 0.180.0

Official source: [github.com/openai/codex](https://github.com/openai/codex).

```bash
mkdir -p "$BLACKBOX_ROOT/agents" "$CODEX_HOME"
chmod 700 "$BLACKBOX_ROOT/agent-homes" "$CODEX_HOME"
npm install --prefix "$BLACKBOX_ROOT/agents" --cache "$BLACKBOX_ROOT/npm-cache" \
  --save-exact --no-audit --no-fund @openai/codex@0.180.0
```

Verify:

```bash
CODEX_HOME="$CODEX_HOME" \
  "$BLACKBOX_ROOT/agents/node_modules/.bin/codex" --version
```

Expect `0.180.0`. This README does not log you in. To authenticate later with a device code:

```bash
CODEX_HOME="$CODEX_HOME" \
  "$BLACKBOX_ROOT/agents/node_modules/.bin/codex" \
  -c 'cli_auth_credentials_store="file"' login --device-auth
```

### Put the commands on PATH

The one-command installer writes wrappers that export the env vars above. For a manual install, either keep exporting those variables in your shell, or copy the same values into wrapper scripts and link them into `/usr/local/bin` or `~/.local/bin`. Do not overwrite an unrelated existing binary of the same name.

## Usage

Native analysis with REA (no API key):

```bash
rea --version
rea doctor --provider ghidra --json
rea analyze /absolute/path/to/binary --provider ghidra --json
rea search /absolute/path/to/binary entry --kind procedures --provider ghidra --json
rea decompile /absolute/path/to/binary entry --provider ghidra --json
rea list-procedures /absolute/path/to/binary --provider ghidra --json
```

Stripped binaries often have no `main` symbol. Search for `entry` or `FUN_...` names.

Website-to-client runs with reverse-api-engineer (needs a logged-in agent SDK):

```bash
reverse-api-engineer --version
reverse-api-engineer agent --headless --dry-run -u https://example.com -p "List the links"
reverse-api-engineer agent --headless --no-interactive --json -u https://example.com -p "List the links with text and href"
reverse-api-engineer list --json
```

Android APK inspection:

```bash
androguard --version
androguard axml app.apk
androguard apkid app.apk
```

### REA MCP (stdio)

Start the server with `rea mcp`. Example client config:

```json
{
  "mcpServers": {
    "rea": {
      "command": "/usr/local/bin/rea",
      "args": ["mcp"],
      "env": {
        "GHIDRA_INSTALL_DIR": "/workspace/blackbox/ghidra",
        "JAVA_HOME": "/workspace/blackbox/jdk25"
      }
    }
  }
}
```

If the wrappers landed in `~/.local/bin`, point `command` at that `rea` instead. In MCP, call `open_binary` with `{"path": "/abs/file", "provider_id": "ghidra"}`, then `procedure_pseudo_code` with `{"procedure": "entry"}`.

reverse-api-engineer is a CLI, not an MCP server. Prefer `--json` for bots.

## Troubleshooting

**Long `RAE_HOME` path.** reverse-api-engineer points headless Chrome `TMPDIR` at `$RAE_HOME/runs/tmp-<run>-<id>/browser-temporary`. Chrome fails with `Target closed` when that path is longer than about 64 characters. Keep `RAE_HOME` at `/workspace/rae` (or another short path). Do not move it under a long prefix subdirectory.

**Agent location refusals.** Some agent CLIs refuse to run when the provider decides the machine's network location is unsupported. The installer cannot change that. Retry later, or choose another SDK after it is installed and logged in.

**No automatic SDK fallback.** reverse-api-engineer 0.20.0 reads `"sdk"` from `$RAE_HOME/config.json` and does not fall back to another agent if the selected one fails. `--agent claude` writes `"sdk": "claude"`; `--agent codex` writes `"sdk": "codex"`. `--agent none` leaves an existing `sdk` alone and writes `"claude"` only when creating a new config. Dry-run can still return `status: ok` when the agent is not logged in; check login before a real run.

**`rea doctor` is not healthy.** Confirm `GHIDRA_INSTALL_DIR` is the extracted Ghidra root (`Ghidra/application.properties` present) and `JAVA_HOME` is the Temurin 25 tree. The `rea` wrapper sets both unless you override them.

**Command not found.** If `/usr/local/bin` was not writable and `sudo -n` failed, add `~/.local/bin` to `PATH`.

**Refusing to overwrite.** A different `rea`, `rae`, `claude`, or similar binary is already on the link path. Remove or rename that file, then rerun.

## Responsible use

Use this toolkit only on software, binaries, APKs, and websites you own or are explicitly authorized to analyze.

Do not use it to bypass DRM, paywalls, authentication, access controls, or anti-bot systems. Do not use it to violate terms of service or applicable law.

Never execute untrusted samples on the host. Prefer static analysis. Treat generated clients and decompiler output as untrusted until you review them.

Do not print, copy, or store secrets discovered during analysis (cookies, tokens, keys, passwords).

This project is provided as-is under the MIT license. You are responsible for how you use it.
