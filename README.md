# Blackbox toolkit

One-command installer for **Blackbox**, a reverse-engineering toolkit that runs on a Debian/Ubuntu-like x86_64 Linux machine (including a Grok Bot cloud computer). It installs REA with Ghidra, reverse-api-engineer, androguard, and optionally one coding-agent CLI.

Durable files go under `/workspace` by default. Directories named `dist`, `build`, `out`, `coverage`, or `target`, and dot-cache directories under `/workspace`, are wiped when the machine is replaced, so this installer never stores the toolkit there.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/robertogogoni/blackbox-toolkit/main/install.sh | bash -s -- --agent claude
```

The script is idempotent and safe to rerun. It never runs `rea setup` or `npx rea-agents setup`. Those commands only register MCP clients and install a skill; the REA CLI and stdio MCP server work without them.

The installer does **not** log in to any coding agent. After `--agent claude` or `--agent codex`, it prints the device-login command to run yourself.

### Flags and environment

| Name | Default | Purpose |
| --- | --- | --- |
| `--agent claude\|codex\|none` | `none` | Install that agent CLI under the prefix and set `RAE_HOME/config.json` `sdk` |
| `--prefix DIR` / `BLACKBOX_PREFIX` | `/workspace` | Durable install prefix |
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

Commands: `rea`, `rea-agents`, `reverse-api-engineer`, `rae`, `androguard`, and `claude` or `codex` when requested.

The installer refuses to overwrite an unrelated existing binary of the same name.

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
