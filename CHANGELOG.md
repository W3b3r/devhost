# Changelog

## Unreleased

- GitHub repository: macOS and Windows scripts, documentation, skills for Claude Code.

## 0.2.0 — 2026-12-04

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
