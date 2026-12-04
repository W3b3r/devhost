<p align="center">
  <img src="docs/logo.svg" alt="devhost" width="320">
</p>

# devhost

A local PHP development environment for **macOS** and **Windows**, built as a lightweight replacement for MAMP PRO.

- Apache with one virtual host per site.
- Several PHP versions installed side by side, with the version chosen **per site**.
- Browser-trusted SSL certificates for `.local` domains (via mkcert).
- Multiple MySQL instances, with commands to create, import and export databases.
- Mailpit: emails sent by PHP stay on your machine and can be read in the browser.
- Site sharing through ngrok on a static domain.
- PHP error level per version or per site, Xdebug on/off per version, log management.

It is a single script with no runtime dependencies beyond the programs it manages. Command output and help text are in Italian.

| Platform | Script | Package manager | Status |
|---|---|---|---|
| macOS | [`macos/devhost`](macos/devhost) (Bash 3.2) | Homebrew | in daily use |
| Windows | [`windows/devhost.ps1`](windows/devhost.ps1) (PowerShell 5.1+) | Scoop | not yet tested |

## Requirements

| | macOS | Windows |
|---|---|---|
| System | macOS (Apple Silicon or Intel), administrator account | Windows 10 1809+ or 11, 64-bit, PowerShell 5.1+ |
| Package manager | [Homebrew](https://brew.sh) + Xcode Command Line Tools | [Scoop](https://scoop.sh) + `git` |
| Required | `httpd`, `shivammathur/php/php@X.Y`, `mkcert`, `nss` | `apache`, `versions/phpXY`, `mkcert`, Visual C++ Redistributable 2015–2022 |
| Optional | MySQL 8.x, `mailpit`, `ngrok`, Xdebug | MySQL 8.x, `mailpit`, `ngrok`, Xdebug |
| Ports | 80 and 443 free | 80 and 443 free |

MySQL is not installed by devhost: it uses instances you already have. Details are in the platform READMEs.

## Installation

- **macOS:** [macos/README.md](macos/README.md)
- **Windows:** [windows/README.md](windows/README.md)

## Usage

```bash
devhost init                                         # once
devhost ssl setup                                    # once: trusted local CA
devhost add shop.local --root ~/projects/shop/pub --php 8.3
devhost start
devhost php shop.local 7.4                           # switch the site's PHP version
devhost db import shop dump.sql.gz --on mysql84
devhost share shop.local                             # ngrok tunnel
devhost help                                         # all commands
```

### Commands

| Group | Commands |
|---|---|
| Services | `start`, `stop`, `restart`, `status`, `stats`, `autostart` |
| Sites | `list`, `info`, `add`, `remove`, `edit`, `open`, `enable`, `disable` |
| PHP | `php <domain> <X.Y>`, `php list`, `php which`, `php ini`, `php suggest`¹, `php install`², `shell-init` |
| Debugging and errors | `php xdebug`, `php level` |
| Email | `mail` |
| SSL / DNS | `ssl setup`, `ssl <domain>`, `ssl renew-all`, `hosts sync` |
| Database | `db list`, `create`, `drop`, `import`, `export`, `shell`, `login`, `logout` |
| Sharing | `share`, `share <domain>`, `share stop`, `share url` |
| Logs | `logs`, `logs size`, `logs clear` |
| Maintenance | `doctor`, `rebuild`, `init`, `import-mamp`¹, `version` |

¹ macOS only · ² Windows only

## How it works

devhost generates the Apache and PHP configuration from simple files in `~/.devhost` (`%USERPROFILE%\.devhost` on Windows):

```
~/.devhost/
├── config              general settings (config.json on Windows)
├── sites/              one file per site
├── generated/          generated httpd.conf and vhosts: do not edit by hand
├── certs/              mkcert certificates
├── logs/               Apache, site and PHP logs
└── mysql/              credentials saved with devhost db login
```

| | macOS | Windows |
|---|---|---|
| PHP | one PHP-FPM per version, port 9000 + version (8.3 → 9083) | 3 `php-cgi.exe` processes per version, ports 9000 + major·100 + minor·10 (8.3 → 9830–9832) |
| Hosts file | managed block in `/etc/hosts` | managed block in `System32\drivers\etc\hosts` |
| Autostart | LaunchDaemon | Scheduled Task at logon |
| Email to Mailpit | `sendmail_path` | `SMTP` / `smtp_port` |
| Per-site error level | `PHP_VALUE` in the vhost | `.user.ini` in the site root |

PHP versions not used by any site stay stopped.

## Development

Project rules and instructions for Claude Code are in [CLAUDE.md](CLAUDE.md). The skills in `.claude/skills/` cover the recurring tasks:

- `devhost-bugfix`: find and fix a bug without breaking the running script.
- `devhost-feature`: add a command to both versions.
- `devhost-release`: bump the version and changelog and install the new version.

Changes are listed in [CHANGELOG.md](CHANGELOG.md).

## License

MIT
