# Changelog

## Unreleased

### Both platforms
- PHP gets a CA list: devhost builds `~/.devhost/ssl/cacert.pem` (public CAs plus the mkcert local CA) and sets `curl.cainfo` and `openssl.cafile` in `99-devhost.ini`, unless `php.ini` already sets them. PHP can also call the local https sites. `ssl ca` rebuilds the list and restarts PHP; `ssl setup` does the same after installing the CA; `doctor` checks it.

### macOS
- The public CAs come from Homebrew's `ca-certificates` (or `/etc/ssl/cert.pem`).

### Windows
- Fixed: curl in PHP failed on every https URL (error 60, "unable to get local issuer certificate"), which broke Turnstile/reCAPTCHA checks, payment APIs and Guzzle. PHP for Windows has no CA list. The public CAs come from Scoop's `cacert` package, otherwise from https://curl.se/ca/cacert.pem (downloaded again every 30 days), otherwise from the Windows trusted roots.

## 0.3.5 — 2026-12-04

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
- `db use <domain> [domain...] --on <instance>`: sets the MySQL instance of one or more sites without editing their files. MCP tool `set_site_db`.

### macOS
- Without a terminal (for example through the MCP server), administrator actions show a macOS password dialog instead of failing.

### Windows
- First round of testing on Windows 11 (PowerShell 5.1, Scoop Apache 2.4.71, PHP 7.4, 8.1 and 8.3).
- `import-mamp`: imports the hosts from MAMP PRO for Windows (its SQLite database, read with the `winsqlite3.dll` included in Windows). Unlike macOS, each site keeps its MAMP PHP version (`--php` forces one), and the sites use a new `mamp` database instance pointing to MAMP's MySQL (`--db` chooses another).
- Fixed: every PHP page gave a 500 (`No protocol handler was valid`). Apache appends the `C:/…` path to the `SetHandler` URL: the balancer name needs a trailing slash.
- Fixed: "No input file specified". mod_proxy_fcgi sends `SCRIPT_FILENAME` as `/C:/…`; `ProxyFCGISetEnvIf` removes the leading slash.
- Fixed: `help` printed errors. The function `H` was hidden by PowerShell's `H` alias (`Get-History`); it is now `Help-Row`.
- Fixed: `logs clear` cleared nothing while Apache was running. The logs are now truncated with a sharing mode Apache accepts.
- Fixed: `--alias a,b` and `--only a,b` typed in PowerShell without quotes arrived as `a b`.
- Fixed: `db login` always failed. PowerShell 5.1 split the unquoted `-h127.0.0.1` into `-h127` and `.0.0.1`; mysql options are now `--host=` / `--port=`. On failure the mysql error is shown, the password file is UTF-8 (accented characters work) and the prompts no longer end with `::`.
- Fixed: a stray file in `sites` (`.json`, `copy of x.json`) was read as a site with no domain and broke `rebuild`. Only files named `<domain>.json` count now (macOS: `<domain>.conf`).
- Fixed: sites imported from MAMP were saved with `"Aliases": [null]`.
- `.user.ini` files written by 0.2.0 are still recognized as devhost's.
- `HOSTS_FILE` can point to another file, to test without touching the real hosts file.

### Tools
- `gen-i18n.py` writes `macos/devhost` with LF line endings when it runs on Windows.
- The MCP server ignores a UTF-8 BOM at the start of its input.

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
