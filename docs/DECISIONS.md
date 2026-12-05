# Decisions and known issues

Why devhost is built this way. Before "simplifying" something, check here whether there is a reason for it.

## Choices

**Bash 3.2 with no dependencies (macOS).** The script must run with the system `/bin/bash`, including as root from the LaunchDaemon, without installing anything else. So:
- no associative arrays;
- no `${var,,}`, `mapfile` or `readarray`;
- no `|&`.

For complex parts it uses the system python3, as in `import-mamp`.

**PowerShell 5.1 (Windows).** It is the version present on every Windows. So no `??`, no `?:` and no `&&`/`||` between commands.

**Scoop, not Chocolatey (Windows).** Chocolatey has a single `php` package and cannot keep several versions installed together. Scoop's `versions` bucket has `php74`, `php83`… in separate folders, like Homebrew's `php@X.Y`.

**php-cgi + balancer (Windows).** PHP-FPM does not exist on Windows. A single `php-cgi -b` serves one request at a time, so devhost starts N per version and Apache distributes requests with `mod_proxy_balancer`. `PHP_FCGI_MAX_REQUESTS=0` keeps the process from exiting after 500 requests.

**One PHP process per version, not per site.** With dozens of sites, one pool per site would cost too much RAM. On macOS `pm = ondemand` frees idle processes after 10 seconds.

**Per-site error level.** PHP-FPM accepts `PHP_VALUE` from the vhost, php-cgi does not. That is why Windows uses `.user.ini`.

**Mailpit always in front of `mail()`.** Locally, no email must ever reach real customers. If Mailpit is off, `mail()` fails instead of delivering.

**ngrok with `ServerAlias` instead of rewriting the Host header.** ngrok 3.x without a paid plan has neither `--host-header` nor `--request-header-add`. So the ngrok domain is added as an alias of the shared vhost, and `SetEnvIf X-Forwarded-Proto` makes the application see HTTPS.

**English messages with a generated Italian catalog.** The scripts are written in English so that anyone can read and contribute; Italian stays available. Messages are format strings with the values as arguments, so the English text works as the translation key and the same key serves both scripts. Bash 3.2 has no associative arrays, so the catalog is a `case` function; PowerShell uses an ordinal `Dictionary`. Both are generated from `i18n/it.txt` by `tools/gen-i18n.py`, never edited by hand.

**The MCP server calls the CLI.** It does not reimplement anything: every tool runs a devhost command. The rules (validation, `apply_changes`, hosts file, confirmations) stay in one place, and the server only adds argument checks and `confirm=true` for destructive actions. Python standard library only, so it runs with the `python3` of the Xcode Command Line Tools (3.9). `share` is not exposed: opening a public tunnel of a client site is a decision for the user.

**MCP on Windows: the client starts Python directly.** A native program started by `powershell.exe -File` may get its stdout re-encoded or buffered by PowerShell 5.1, which breaks the JSON-RPC stream. `devhost mcp setup` therefore configures the client to start `python devhost_mcp.py`; the server itself calls `devhost.ps1` only for single commands, where the output is read at the end.

**MAMP PRO import on Windows with `winsqlite3.dll`.** MAMP PRO for Windows keeps its hosts in SQLite, and the per-host PHP version is only there (its generated `httpd.conf` loads one PHP for everything). Windows PowerShell has no SQLite client, but Windows 10/11 include `winsqlite3.dll`: a short C# class compiled with `Add-Type` reads the database read-only, so someone leaving MAMP does not need Python.

**Windows import keeps the PHP version of each host.** The data is in the database and the user is moving whole projects: forcing one version would break the older ones. `--php` still forces one, as on macOS. The `mamp` database instance is added because the sites' databases live in MAMP's MySQL.

**Password dialog when there is no terminal (macOS).** An AI assistant runs devhost without a terminal, so `sudo` cannot ask for the password. A `sudo` wrapper uses `SUDO_ASKPASS` with an `osascript` dialog in that case. The password goes from the dialog to sudo and never through devhost or the assistant.

**Root-owned copy for autostart (macOS).** launchd runs the script as root: it must not run a file the user can edit.

## Known issues already fixed

| Symptom | Cause | Fix |
|---|---|---|
| WordPress site on PHP 7.2 in an infinite loop, 1 GB log (`wp_replace_in_html_tags`) | OPcache optimizer bug on PHP < 7.4 on arm64 | `opcache.optimization_level = 0` for versions < 7.4 in `ensure_dev_ini` |
| Windows: Turnstile/reCAPTCHA "verification failed", curl error 60 "unable to get local issuer certificate" | PHP for Windows has no CA list and `curl.cainfo` was empty (MAMP sets its own `cacert.pem`) | `~/.devhost/ssl/cacert.pem` (public CAs + mkcert CA) set as `curl.cainfo`/`openssl.cafile` in `99-devhost.ini`; `devhost ssl ca` |
| 500 on a site with `php_value` in `.htaccess` | `php_value` only exists with mod_php, not with FPM | wrap the lines in `<IfModule mod_php7.c>` / `<IfModule mod_php.c>` |
| Alias "7.2" on every site imported from MAMP | `IFS` with tabs: bash merges consecutive empty fields | `\|` separator in `mamp_hosts_tsv` |
| `syntax error` while a devhost command was running | bash reads the script a bit at a time: editing it in place breaks running commands | atomic replacement: copy, edit, `bash -n`, `mv` |
| Xdebug always on after `off` | the formula creates `20-xdebug.ini`, not `ext-xdebug.ini` | `xdebug_ext_file` looks for `*xdebug.ini` |
| `doctor` said "not in hosts file" for sites that were there | regex with two fixed spaces | field comparison with awk |
| `share`: the phone gets redirected to the `.local` domain | the app's base URL (e.g. Magento) is stored in the database | `share` shows the commands to change it and waits for Enter |
| Homebrew PHP 5.6, 7.1, 7.3 do not start | `libjpeg.9` is missing | not fixed: use 7.2 or 7.4 |
| Homebrew core php@8.3 pointed to 8.4 | core formula | use `shivammathur/php/php@8.3` |
| `[service]` not translated in the Italian help | in `${s//[service]/…}` the brackets are a glob pattern | escape them: `${s//\[service\]/…}` |
| `list <text>`: `syntax error: unexpected end of file` in a command substitution | bash 3.2 cannot parse a `case` (its `)` patterns) inside `$( )` | move the `case` into a function (`site_matches`) |
| Windows: 500 on every PHP page, `AH01144: No protocol handler was valid` | Apache appends the file path to the `SetHandler` URL: `balancer://php83` + `C:/…` gives the balancer name `php83C:` | trailing slash: `proxy:balancer://php83/` |
| Windows: "No input file specified" | mod_proxy_fcgi sends `SCRIPT_FILENAME` as `/C:/…` | `ProxyFCGISetEnvIf` removes the leading slash |
| Windows: `help` prints `Get-History` errors | the alias `H` hides the function `H` | function renamed `Help-Row` |
| Windows: `logs clear` clears nothing with Apache on | `WriteAllText` asks for exclusive write access; Apache keeps the logs open | open with `FileShare.ReadWrite` and `SetLength(0)` |
| Windows: `--alias a,b` becomes `a b` | PowerShell turns an unquoted `a,b` into an array, and `[string]` joins it with spaces | arrays in `$args` are joined back with commas |
| `macos/devhost` with CRLF after `gen-i18n.py` on Windows | Python writes `\r\n` in text mode on Windows | `newline="\n"` |

## PowerShell 5.1 pitfalls already handled

- **Files without a BOM:** they are read as ANSI, and accented UTF-8 characters can turn into typographic quotes that break strings. `devhost.ps1` must be saved as **UTF-8 with BOM** and CRLF.
- **Quotes in arguments:** `"` inside arguments passed to external programs gets stripped. In `php -r` code use `chr(46)` and the like, not `"`.
- **`$ErrorActionPreference = 'Stop'`:** stderr output from external programs (`httpd -t`, `mkcert`) would become a terminating error. That is why `'Continue'` is used.
- **An `if` used as an expression:** a one-element array becomes a scalar. Wrap it in `@( )`.
- **`"$var:"` in a string:** it is a scope reference and fails. Use `"${var}:"`.
- **Arguments:** no `param()` block, `$args` is used instead. Otherwise `--root` and `-f` would be parsed as script parameters.
- **Unquoted arguments with a dot:** PowerShell 5.1 splits `-h127.0.0.1` at the first dot when it passes it to a program. Quote such arguments or use `--option=value`.
- **Aliases beat functions:** a function named like a built-in alias (`H` → `Get-History`) is never called. Check new names with `Get-Alias`.
- **`Write-Host` output in batch mode:** it goes to stream 6, so `6>$null` hides it (used by `import-mamp` around `New-DevhostSite`).
