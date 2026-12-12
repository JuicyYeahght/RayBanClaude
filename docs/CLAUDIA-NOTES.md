# CLAUDIA notes

## Channels compatibility (2026-12-11)

Target: Claude Code CLI v2.1.346 on Windows, signed in with a claude.ai subscription (Pro/Max/Ultra).
This was a read-only review. No code was changed, and nothing was built or installed.

Sources: `channel/server.ts`, `channel/package.json`, `channel/bun.lock`, `.mcp.json`, `start.ps1`, `start.cmd`,
`setup.ps1`, `channel/link-desktop.ts`, `channel/bridge.ts`, `channel/lib/*`, and the docs at
https://code.claude.com/docs/en/channels, `/channels-reference`, `/mcp` (sections "MCP client runtimes" and
"Push messages with channels") and `/env-vars`.

### Verdict

**Compatible as is.** For a Pro/Max/Ultra account the channel should register and deliver on v2.1.346
without any code change. The caveats are below.

### 1. MCP SDK and protocol revision

- `channel/package.json`: `"@modelcontextprotocol/sdk": "~1.32.1"`. `channel/bun.lock` pins **1.32.1**,
  and `setup.ps1` runs `bun install --frozen-lockfile`.
- SDK 1.32.1 (`dist/esm/types.js`, checked on unpkg) has `LATEST_PROTOCOL_VERSION = '2025-11-25'` and
  `SUPPORTED_PROTOCOL_VERSIONS = ['2025-11-25','2025-06-18','2025-03-26','2024-11-05','2024-10-07']`.
  1.32.2, the current npm `latest`, has the same values, and no 1.33 or 2.x exists on npm yet.
- **It never negotiates 2026-07-28.** v2.1.346 uses the v2 runtime, which it picks from v2.1.232 on when
  feature flags are fetched, and it probes stdio servers for 2026-07-28. Our server cannot agree to that
  revision, so it falls back to the earlier handshake and "registers as before" (docs: mcp, "Push messages
  with channels"). CLAUDE.md and STAND.md already require keeping the SDK on `~1.32`. That rule is correct and
  needs to stay.
- The docs only say that SDK 2.0 adds 2026-07-28. Any future 1.x release that backports it would break
  channel registration. `~1.32.1` already blocks 1.33+, but a 1.32.x patch could in theory add it (see R2).

### 2. Flags, syntax, capabilities

| Item | Repo | Current docs | OK? |
|---|---|---|---|
| Dev flag | `--dangerously-load-development-channels` (start.ps1, last line) | Still the flag for channels that are not on the allowlist. It does not appear in `--help` during the preview. | yes |
| Entry syntax | `server:raybanclaude` | `server:<name>` for a bare `.mcp.json` server. The name must match the `.mcp.json` key `raybanclaude`. | yes |
| Interactive only | start.ps1 runs `claude` interactively | The flag is ignored with `-p` or the Agent SDK | yes |
| Channel capability | `experimental: { 'claude/channel': {}, ... }` (server.ts:423) | `'claude/channel': {}` is required | yes |
| Permission relay capability | `'claude/channel/permission': {}` (server.ts:423) | Same name, `{}` opts in | yes |
| Permission request method | `notifications/claude/channel/permission_request` (server.ts:570) | same | yes |
| Verdict method/params | `notifications/claude/channel/permission`, `{request_id, behavior}` (server.ts:571, 617) | same, `behavior` is `'allow'` or `'deny'` | yes |
| request_id format | `RX.PERMISSION_ID` = `^[a-km-z]{5}$` (lib/patterns.ts), lowercased | five lowercase letters, never `l` | yes |
| Event method | `notifications/claude/channel` with `{content, meta}` (server.ts:674) | same | yes |
| meta keys | `device, message_id, user, ts, mode, file_path, request_id` | letters, digits and `_` only. Other keys are dropped silently. | yes |

Requirements that the repo cannot control:
- **Feature-flag fetching must stay on.** If `DISABLE_TELEMETRY`, `DO_NOT_TRACK`,
  `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC`, `CLAUDE_CODE_DISABLE_FEATURE_FLAGS` or `DISABLE_GROWTHBOOK` is set
  in the user environment, channels do not work. `/status` shows a "Features" row that names the variable.
- On Pro, Max and Ultra plans, channels need no admin setting. On a claude.ai **Team or Enterprise** plan, an
  Owner must turn on `channelsEnabled`, otherwise the CLI shows "blocked by org policy".
- On first start the user must accept three prompts in order: folder trust, "Use this MCP server" for the
  project `.mcp.json`, and "I am using this for local development". setup.ps1 and the installer text mention
  the second prompt only.
- Since v2.1.234, permission prompts are relayed only to servers registered as channels for the session.
  The dev flag counts as registering, so the relay still works.
- Claude Code may skip the 2026-07-28 probe for a stdio server for 7 days, for example after the server
  exits while being probed. This only affects whether the probe is repeated. Our server never upgrades, so the
  skip does no harm.

### 3. MCP registration and off-machine traffic

- **Registration:** a project-scoped `.mcp.json` in the repo root, written by hand and also installed by
  `installer/RayBanClaude.iss:57`. Its content is `{"raybanclaude": {"command":"bun","args":["run","--cwd","channel","--silent","start"]}}`.
  start.ps1 does **not** write `~/.claude.json` or any other MCP config. It only runs
  `claude [--continue] --dangerously-load-development-channels server:raybanclaude --allowedTools <6 own tools>`.
- `setup.ps1` (optional step 4) runs `channel/link-desktop.ts`. That script writes a `raybanclaude` entry into
  **`%APPDATA%\Claude\claude_desktop_config.json`** (and Store-app variants), which belongs to the Claude
  *desktop app*, not the CLI. It creates a backup first. The bridge does no network I/O.
- **Off-machine traffic:**
  - `setup.ps1`: `irm https://bun.sh/install.ps1 | iex` and `irm https://claude.ai/install.ps1 | iex`. These are the
    official installers, run only if the user agrees or with `-Unattended`. It also runs `bun install` against
    the npm registry.
  - `package.json` `start` script = `bun install --no-summary && bun server.ts`. This contacts the npm registry
    **on every Claude Code start**, without `--frozen-lockfile`. See R3.
  - `server.ts:333`: ElevenLabs TTS (`api.elevenlabs.io`) sends the reply text, but only if `ELEVENLABS_API_KEY`
    is set.
  - The HTTP/WebSocket server listens on `0.0.0.0:18790` (`lib/constants.ts:20`). This is by design so that the
    phone can reach it over the LAN or Tailscale. It is protected by a 48-hex-character Bearer token, an auth
    lockout, and loopback-only access for the dashboard and token routes.
  - There is no telemetry or analytics, and nothing else talks to third parties.

### 4. Token and pairing data on disk

- State dir: `%USERPROFILE%\.claude\channels\raybanclaude\` (`lib/paths.ts`).
- `.channel-token` and `.env` are written through `writePrivateFile` (server.ts:95-103) with mode `0o600`, plus
  `chmod` on non-Windows systems. On Windows the files inherit the user-profile ACL (owner, SYSTEM,
  Administrators). **They are not world-readable on Windows.** History (`lib/history.ts:40`) and memory
  (`lib/memory.ts:89`) are also written with `0o600`.
- Minor gaps, which matter only on macOS/Linux:
  - `mkdirSync(STATE_DIR, { recursive: true })` (server.ts:70) and the inbox/outbox dirs use the default mode,
    which is 0755 with a normal umask.
  - Inbox images (server.ts:686), TTS audio (server.ts:350) and attachment copies (server.ts:373) use the
    default file mode, which is 0644. Other local users could read camera photos and replies for up to 24 h
    until the cleanup runs.
- The full token is logged nowhere. stderr shows only `MASKED_TOKEN` (server.ts:1047). It is served only by
  `GET /api/local` and is inside the `raybanclaude://pair?...&token=` link and QR code. Both routes are
  `local`-only: a loopback IP plus a Host/Origin check (`lib/network.ts:62`). Any process or user *on this PC*
  can still fetch it from localhost. That is acceptable for a single-user PC.

### Recommended changes (not applied)

**R1 (optional, troubleshooting only): force the legacy handshake from start.ps1.** This is not needed while
the SDK stays on 1.32.x. Only use it if `/mcp` ever shows the server connected but channel messages do not
arrive. It moves *every* MCP server in that session to the earlier handshake, and claude.ai connectors lose
MCP tasks and skills, so it should be opt-in. In `start.ps1`, just before the `claude @resume ...` line:

```powershell
# Optional: keep all MCP servers on the pre-2026-07-28 handshake. Channels cannot be registered on
# revision 2026-07-28. Our SDK (1.32.x) never negotiates it, so this is only a fallback switch.
if ($env:CLAUDIA_LEGACY_MCP -eq '1') { $env:MCP_PROTOCOL_NEGOTIATION = 'legacy' }
```

**R2 (recommended): pin the SDK exactly** in `channel/package.json`, so that even a 1.32.x patch cannot bring
in 2026-07-28:

```json
"@modelcontextprotocol/sdk": "1.32.1",
```

`bun.lock` already resolves to 1.32.1, so the lockfile does not change in substance. Re-check
`LATEST_PROTOCOL_VERSION` in `node_modules/@modelcontextprotocol/sdk/dist/esm/types.js` before any SDK bump.

**R3 (recommended): stop dependency resolution on every start** in `channel/package.json`:

```json
"start": "bun install --frozen-lockfile --no-summary && bun server.ts",
```

`--frozen-lockfile` keeps the SDK at the locked version and fails loudly if the lock and package.json drift
apart. It also avoids a slow start, since stdio servers that start in more than about 3 s lose the
protocol probe and MCP_TIMEOUT defaults to 30 s.

**R4 (low, non-Windows hardening):** in `channel/server.ts`:

```ts
// server.ts:70
mkdirSync(STATE_DIR, { recursive: true, mode: 0o700 })
// server.ts:686 (inbox image)
writeFileSync(path, buf, { mode: C.PRIVATE_FILE_MODE })
// server.ts:350 (TTS audio)
writeFileSync(join(OUTBOX_DIR, name), Buffer.from(await resp.arrayBuffer()), { mode: C.PRIVATE_FILE_MODE })
// server.ts:348/371/684 inbox/outbox mkdirSync: add `mode: 0o700`
```

CLAUDE.md does not allow magic numbers, so `0o700` belongs in a new constant
(`PRIVATE_DIR_MODE = 0o700`) in `channel/lib/constants.ts`, next to `PRIVATE_FILE_MODE`.
`mkdirSync` mode does not tighten a directory that already exists, so a one-time `chmodSync(STATE_DIR, 0o700)`
on non-Windows systems would also be needed. Skip all of this when `IS_WINDOWS` is true, as `writePrivateFile`
already does. This change has no effect on the Windows target.

**R5 (docs):** in setup.ps1, the installer finish text and the README, mention all three first-run prompts
(folder trust, "Use this MCP server", "I am using this for local development"). Also note that turning
telemetry or feature-flag fetching off disables channels, and that Team and Enterprise plans need an admin to
turn on `channelsEnabled`.
