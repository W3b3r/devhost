# devhost for macOS

A Bash script compatible with macOS's `/bin/bash` 3.2. It uses Apache and PHP from Homebrew.

## Requirements

### System

| Requirement | Notes |
|---|---|
| macOS on Apple Silicon or Intel | tested on Apple Silicon; any macOS version supported by Homebrew should work |
| Administrator account | `sudo` is needed for ports 80/443, `/etc/hosts`, MySQL system services and autostart |
| [Homebrew](https://brew.sh) | installs Apache, PHP and the other tools |
| Xcode Command Line Tools | required by Homebrew (`xcode-select --install`); also provides `python3`, used by `import-mamp` and by the MCP server |
| Free ports 80 and 443 | stop MAMP's Apache, the built-in Apache (`sudo apachectl stop`) or any other web server |

On Intel Macs Homebrew lives in `/usr/local`: set `export BREW_PREFIX=/usr/local` in `~/.zshrc`.

Everything else the script uses (`bash` 3.2, `perl`, `nc`, `gzip`, `openssl`, `launchctl`) is part of macOS.

### Required packages

| Package | Purpose |
|---|---|
| `httpd` | Apache web server |
| `shivammathur/php/php@X.Y` | PHP, one formula per version (at least one) |
| `mkcert` | trusted SSL certificates for `.local` domains |
| `nss` | lets Firefox trust the mkcert certificates |

### Optional

| Component | Needed for |
|---|---|
| MySQL 8.x | `db` commands. Not installed by devhost: use the Oracle installer or the archive from [dev.mysql.com](https://dev.mysql.com/downloads/mysql/), one instance per port |
| `mailpit` | catching PHP emails (`mail`); with `MAIL_CATCH=yes`, PHP's `mail()` fails while Mailpit is not running |
| `ngrok` + a free [ngrok account](https://dashboard.ngrok.com) with a static domain | `share` |
| `shivammathur/extensions/xdebug@X.Y` | `php xdebug` |
| MAMP PRO | only for `import-mamp` |

## Installation

### 1. Programs

```bash
brew install httpd mkcert nss mailpit ngrok
brew tap shivammathur/php
brew install shivammathur/php/php@8.3 shivammathur/php/php@7.4
```

Homebrew's Apache must not run as a service, because devhost manages it. If it is already running, stop it:

```bash
brew services stop httpd
```

For Xdebug, use the `shivammathur/extensions` tap:

```bash
brew tap shivammathur/extensions
brew install shivammathur/extensions/xdebug@8.3
```

After installation devhost leaves it off: turn it on with `devhost php xdebug 8.3 on`.

### 2. devhost

Link the repository script into your PATH, so every `git pull` updates the command right away:

```bash
ln -sf "$PWD/macos/devhost" /opt/homebrew/bin/devhost
```

```bash
devhost init
```

```bash
devhost ssl setup
```

```bash
devhost doctor
```

### 3. MySQL

`devhost init` creates `~/.devhost/config`. For each MySQL instance, set the port, the folder with the binaries and the launchd service:

```bash
DB_INSTANCES="mysql80 mysql84"

mysql84_PORT=3308
mysql84_BIN="$HOME/mysql-8.4/bin"
mysql84_PLIST="$HOME/Library/LaunchAgents/com.mysql.84.plist"
mysql84_LABEL="com.mysql.84"
mysql84_DOMAIN="user"            # user = LaunchAgent, system = LaunchDaemon (sudo)
```

Then save the credentials, so devhost no longer asks for the password:

```bash
devhost db login --on mysql84
```

### 4. Terminal

This line in `~/.zshrc` makes `php` and `composer` use the version written in the folder's `.php-version` file:

```bash
eval "$(devhost shell-init)"
```

## How it works

- **Apache:** a single process for all sites. It starts with sudo so it can use ports 80 and 443, but the processes that serve pages run as your user.
- **PHP:** one PHP-FPM per version in use, on port 9000 + version (7.4 → 9074, 8.3 → 9083), in `ondemand` mode.
- **php.ini:** for each version devhost writes `conf.d/99-devhost.ini` with memory, timeouts, Mailpit and error level. On PHP 7.3 and older it turns off the OPcache optimizer, which can send some sites into an infinite loop on Apple Silicon.
- **/etc/hosts:** devhost only manages the block between `# >>> devhost >>>` and `# <<< devhost <<<`.
- **Autostart:** `devhost autostart on` installs a LaunchDaemon that runs a copy of the script in `/Library/Application Support/devhost`. After every script update, run `devhost autostart on` again to refresh that copy (`devhost doctor` reports it).
- **Administrator password without a terminal:** when devhost needs sudo and has no terminal (for example when an AI assistant runs it through the MCP server), macOS shows a password dialog.
- **Import from MAMP PRO:** `devhost import-mamp --dry-run` shows the sites it would import from the MAMP PRO configuration.

## Files

| Path | Contents |
|---|---|
| `~/.devhost/config` | general settings |
| `~/.devhost/sites/<domain>.conf` | one file per site, editable by hand (then `devhost rebuild`) |
| `~/.devhost/generated/` | generated httpd.conf, vhosts and PHP-FPM configs |
| `~/.devhost/certs/` | mkcert certificates |
| `~/.devhost/logs/` | Apache, site, PHP and autostart logs |
| `~/.devhost/mysql/<instance>.cnf` | MySQL credentials (mode 600) |
| `~/.devhost/run/` | state files (active tunnel, pids) |
