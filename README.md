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
- A local MCP server, so AI assistants (Claude, Cursor…) can create sites, switch PHP, manage databases, read logs and read the emails caught by Mailpit.

It is a single script with no runtime dependencies beyond the programs it manages. Messages and help are in English, with an Italian translation (see [Language](#language)).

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
| Sites | `list [text]`, `info`, `add`, `remove`, `edit`, `open`, `enable`, `disable` |
| PHP | `php <domain> <X.Y>`, `php list`, `php which`, `php ini`, `php suggest`¹, `php install`², `shell-init` |
| Debugging and errors | `php xdebug`, `php level` |
| Email | `mail`, `mail --url` |
| SSL / DNS | `ssl setup`, `ssl <domain>`, `ssl renew-all`, `ssl ca`, `hosts sync` |
| Database | `db list`, `create`, `drop`, `import`, `export`, `shell`, `login`, `logout`, `use` |
| Sharing | `share`, `share <domain>`, `share stop`, `share url` |
| Logs | `logs [-n N] [-f]`, `logs size`, `logs clear` |
| AI assistants | `mcp`, `mcp setup` |
| Maintenance | `doctor`, `rebuild`, `init`, `import-mamp`, `version` |

¹ macOS only · ² Windows only

## AI assistants (MCP)

devhost includes a local [MCP](https://modelcontextprotocol.io) server, [`mcp/devhost_mcp.py`](mcp/devhost_mcp.py), so an AI assistant can work on your local environment: "create blog.local on PHP 8.2 from ~/projects/blog/public", "why does shop.local give a 500?", "open the password reset link from the last email".

```bash
devhost mcp setup                                    # prints the configuration for your client
claude mcp add devhost -- devhost mcp                # Claude Code on macOS
```

The server only needs Python 3.9+ and calls the `devhost` command, so it follows the same rules. Destructive tools (`remove_site`, `db_drop`, `mail_clear`) need an explicit confirmation; public tunnels (`share`) and autostart are not exposed. Tools and setup: [mcp/README.md](mcp/README.md).

## Language

Messages are in English. The Italian translation is used when:

1. the `DEVHOST_LANG` environment variable is `it` (or `en` to force English); otherwise
2. the configuration says so: `UI_LANG="it"` in `~/.devhost/config`, `"UiLang": "it"` in `config.json` on Windows; otherwise
3. the system language is Italian (`LANG` on macOS, the display language on Windows).

The translations are in [`i18n/it.txt`](i18n/it.txt), one `English ||| Italian` line per message. Another language can be added the same way.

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

Messages are written in English in the scripts. After adding or changing one, add its translation to `i18n/it.txt` and run `python3 tools/gen-i18n.py`: it copies the catalog into both scripts and lists the messages that have no translation.

Changes are listed in [CHANGELOG.md](CHANGELOG.md).

## License

MIT
