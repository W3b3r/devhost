# Changelog

## Unreleased (0.3.0)

### Both platforms
- Messages and help in English, with an Italian translation. The language comes from `DEVHOST_LANG`, then from the configuration (`UI_LANG` / `UiLang`, default `auto`), then from the system language.
- MCP server for AI assistants (`mcp/devhost_mcp.py`, `devhost mcp`, `devhost mcp setup`): sites, PHP versions, error levels, Xdebug, services, databases, logs and Mailpit emails.
- `logs -n N`: number of lines to show.
- `mail --url`: prints the Mailpit address.
- Colors are off when `NO_COLOR` is set.
- `help` (and `devhost` alone) starts with an ASCII version of the logo and the version number.
- `list [text]`: only the sites whose domain, aliases, PHP version, database or root contain the text. The MCP tool `list_sites` takes the same filter.
- `list`: PHP version in blue, database in orange, SSL in dark green, state green (on) or red (off).
- The `init` configuration template has a single MySQL 8.4 instance on port 3306.

### macOS
- Without a terminal (for example through the MCP server), administrator actions show a macOS password dialog instead of failing.

### Windows
- `.user.ini` files written by 0.2.0 are still recognized as devhost's.
- `HOSTS_FILE` can point to another file, to test without touching the real hosts file.

## 0.2.0 — 2026-12-04

First public release.

### macOS
- Commands for services, sites, per-site PHP, SSL with mkcert, hosts file, MySQL databases.
- Import of sites from MAMP PRO (`import-mamp`).
- PHP error level per version and per site (`php level`).
- Xdebug on or off per version (`php xdebug`).
- Suggested PHP version per site based on the application (`php suggest`).
- Emails captured by Mailpit (`mail`).
- Sharing with ngrok (`share`); waits for Enter before opening the tunnel.
- Saved MySQL credentials (`db login`, `db logout`).
- Autostart with a LaunchDaemon (`autostart`).
- Logs: view, sizes, clearing (`logs`).
- OPcache optimizer off on PHP 7.3 and older (infinite loop on Apple Silicon).

### Windows
- First PowerShell version, with the same commands except `import-mamp` and `php suggest`. Not yet tested.
