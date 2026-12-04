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

**Root-owned copy for autostart (macOS).** launchd runs the script as root: it must not run a file the user can edit.

## Known issues already fixed

| Symptom | Cause | Fix |
|---|---|---|
| WordPress site on PHP 7.2 in an infinite loop, 1 GB log (`wp_replace_in_html_tags`) | OPcache optimizer bug on PHP < 7.4 on arm64 | `opcache.optimization_level = 0` for versions < 7.4 in `ensure_dev_ini` |
| 500 on a site with `php_value` in `.htaccess` | `php_value` only exists with mod_php, not with FPM | wrap the lines in `<IfModule mod_php7.c>` / `<IfModule mod_php.c>` |
| Alias "7.2" on every site imported from MAMP | `IFS` with tabs: bash merges consecutive empty fields | `\|` separator in `mamp_hosts_tsv` |
| `syntax error` while a devhost command was running | bash reads the script a bit at a time: editing it in place breaks running commands | atomic replacement: copy, edit, `bash -n`, `mv` |
| Xdebug always on after `off` | the formula creates `20-xdebug.ini`, not `ext-xdebug.ini` | `xdebug_ext_file` looks for `*xdebug.ini` |
| `doctor` said "not in hosts file" for sites that were there | regex with two fixed spaces | field comparison with awk |
| `share`: the phone gets redirected to the `.local` domain | the app's base URL (e.g. Magento) is stored in the database | `share` shows the commands to change it and waits for Enter |
| Homebrew PHP 5.6, 7.1, 7.3 do not start | `libjpeg.9` is missing | not fixed: use 7.2 or 7.4 |
| Homebrew core php@8.3 pointed to 8.4 | core formula | use `shivammathur/php/php@8.3` |

## PowerShell 5.1 pitfalls already handled

- **Files without a BOM:** they are read as ANSI, and accented UTF-8 characters can turn into typographic quotes that break strings. `devhost.ps1` must be saved as **UTF-8 with BOM** and CRLF.
- **Quotes in arguments:** `"` inside arguments passed to external programs gets stripped. In `php -r` code use `chr(46)` and the like, not `"`.
- **`$ErrorActionPreference = 'Stop'`:** stderr output from external programs (`httpd -t`, `mkcert`) would become a terminating error. That is why `'Continue'` is used.
- **An `if` used as an expression:** a one-element array becomes a scalar. Wrap it in `@( )`.
- **`"$var:"` in a string:** it is a scope reference and fails. Use `"${var}:"`.
- **Arguments:** no `param()` block, `$args` is used instead. Otherwise `--root` and `-f` would be parsed as script parameters.
