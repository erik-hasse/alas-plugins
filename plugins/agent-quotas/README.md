# Agent Quotas

See the current limits for your signed-in Claude and Codex subscriptions in the workspace footer. The footer shows utilization and reset times for each available five-hour and weekly window, including Claude's Fable allowance when reported. Click a provider for the details panel, or the refresh arrow to check again.

Requires macOS and an Alas build with [plugin API 19](https://github.com/mrmans0n/alas/pull/2812). Install in **Settings → Plugins**, or run `plugins/agent-quotas/build.sh` after installing workspace dependencies. Under the plugin's settings, **Show % used** switches between used and remaining percentages.

## Data and permissions

- **workspace.read** selects the current local worktree. SSH projects do not start readers.
- **timers** checks for changes every minute. Each provider is polled at most once every five minutes unless you refresh manually. Anthropic's retry interval also applies to manual refresh across projects.
- **process.exec** runs two fixed macOS system Ruby commands. Codex uses the signed-in CLI's app server. Claude looks up the active Claude Code subscription in the macOS login Keychain or its profile credential file and sends its token only to Anthropic's HTTPS usage endpoint. macOS may ask for Keychain access. The reader can also use the matching account's timestamped quota cache or a supported Claude Code CLI. Credentials stay inside the readers.

Only fresh measurements appear, including genuine 0% usage. A sign-out clears the provider. A transient error can retain its last reading until the quota resets or the sample reaches the 15-minute freshness limit. The footer disappears when no current quotas are available.

## Development

The release contains `plugin.json` and the bundled `dist/plugin.js`. The manifest embeds the fixed Ruby commands so they run independently of the selected worktree's files. After editing `readers/*.rb`, run `node embed-readers.mjs` here to update the manifest. Run `npm test -w agent-quotas` from the repository root to test the built plugin and reader fixtures.
