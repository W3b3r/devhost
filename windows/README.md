# devhost for Windows

The PowerShell version of devhost: Apache, multiple PHP versions, mkcert certificates for `.local` domains, MySQL, Mailpit and ngrok.
The commands are the same as in the macOS version.

> **Status:** tested on Windows 11 with Windows PowerShell 5.1, Scoop's Apache 2.4 and PHP 7.4, 8.1 and 8.3: sites over HTTP and HTTPS, PHP versions per site, error levels, Mailpit, logs, hosts file, import from MAMP PRO and the MCP server. Not tested yet: `db` commands, `share`, `autostart`, Xdebug.

## Requirements

### System

| Requirement | Notes |
|---|---|
| Windows 10 (1809 or later) or Windows 11, 64-bit | |
| Windows PowerShell 5.1 | included in Windows 10/11; PowerShell 7 works too |
| .NET Framework 4.5 or later | required by Scoop; included in Windows 10/11 |
| [Scoop](https://scoop.sh) | installs Apache, PHP and the other tools, without administrator rights |
| `git` | required by Scoop to add buckets (`scoop install git`) |
| Visual C++ Redistributable 2015–2022 (x64) | required by Apache and PHP builds (`scoop install extras/vcredist2022`) |
| Administrator approval | only to write the hosts file and to start/stop MySQL services; Windows asks with its own prompt |
| Free ports 80 and 443 | IIS, the "World Wide Web Publishing" service, Skype (old versions), XAMPP or WAMP must be stopped |
| Execution policy `RemoteSigned` | `Set-ExecutionPolicy RemoteSigned -Scope CurrentUser` |

### Required packages

| Package | Purpose |
|---|---|
| `apache` | Apache web server (Apache Lounge build), with `mod_proxy_fcgi`, `mod_proxy_balancer` and `mod_ssl` |
| `versions/phpXY` | PHP, one package per version (at least one), e.g. `versions/php83` |
| `mkcert` | trusted SSL certificates for `.local` domains |

### Optional

| Component | Needed for |
|---|---|
| MySQL 8.x installed as a Windows service | `db` commands. Not installed by devhost: use the MySQL Installer from [dev.mysql.com](https://dev.mysql.com/downloads/installer/), one instance per port |
| `mailpit` | catching PHP emails (`mail`) |
| `ngrok` + a free [ngrok account](https://dashboard.ngrok.com) with a static domain | `share` |
| `php_xdebug.dll` from [xdebug.org](https://xdebug.org/download) | `php xdebug` |
| Python 3.9+ (`scoop install python`) | the MCP server for AI assistants (`devhost mcp setup`) |

## Why Scoop and not Chocolatey

Chocolatey has a single `php` package. Switching version means reinstalling that package, so you cannot keep several PHP versions side by side.

Scoop instead has the `versions` bucket, with a separate package for each version (`php74`, `php81`, `php83`…). Each one installs into its own folder and they all stay installed together. It is the same model as Homebrew's `php@X.Y` formulas.

Scoop also does not need administrator rights to install packages.

Sources:
- [PHP: installing with Scoop](https://www.php.net/include/download-instructions/windows-scoop.php)
- [ScoopInstaller/Versions](https://github.com/ScoopInstaller/Versions)
- [php package on Chocolatey](https://community.chocolatey.org/packages/php)

## Differences from macOS

| macOS | Windows |
|---|---|
| Homebrew | Scoop (`versions` bucket) |
| PHP-FPM | `php-cgi.exe` × 3 processes per version, load-balanced by Apache (`mod_proxy_balancer`) |
| `sudo` for ports 80/443 | not needed |
| `/etc/hosts` | `C:\Windows\System32\drivers\etc\hosts` (Windows asks for administrator approval) |
| LaunchDaemon | Scheduled Task at logon |
| `sendmail_path` to Mailpit | `SMTP=127.0.0.1` and `smtp_port=1025` in php.ini |
| per-site error level via `PHP_VALUE` | `.user.ini` file in the site root |
| `import-mamp` reads `settings6.plist` | `import-mamp` reads MAMP PRO's SQLite database and keeps each host's PHP version |
| `php suggest` | not available |

PHP ports are computed as: base + major·100 + minor·10 + n. For example PHP 8.3 uses ports 9830, 9831 and 9832.

## Installation

### 1. Scoop and the programs

In PowerShell, **without** administrator rights:

```powershell
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser
irm get.scoop.sh | iex
scoop install git
scoop bucket add versions
scoop bucket add extras
scoop install apache mkcert mailpit ngrok
scoop install versions/php83 versions/php74
```

Scoop's Apache is the Apache Lounge build, which needs the Visual C++ Redistributable. If it is missing, install it with:

```powershell
scoop install extras/vcredist2022
```

If `scoop install apache` fails with `(401)` on a fossies.org address, the mirror used by the Scoop manifest is refusing the download. Download the same zip from Apache Lounge and put it in Scoop's cache: Scoop then checks its hash and installs it as usual. The [Apache Lounge download page](https://www.apachelounge.com/download/) has the file named in the error.

### 2. devhost

Copy the `windows` folder wherever you like, for example `C:\tools\devhost`, and add it to the PATH:

```powershell
[Environment]::SetEnvironmentVariable('Path', $env:Path + ';C:\tools\devhost', 'User')
```

If you copied the files from an email or a download, unblock them. Otherwise PowerShell refuses to run them:

```powershell
Get-ChildItem C:\tools\devhost | Unblock-File
```

Close and reopen the terminal. Then:

```powershell
devhost init
devhost ssl setup
devhost doctor
```

### 3. MySQL

`devhost init` creates `%USERPROFILE%\.devhost\config.json`. Check the `Db` section: binaries folder, port and Windows service name of each instance.

```json
"Db": {
  "mysql80": { "Port": 3307, "Bin": "C:\\Program Files\\MySQL\\MySQL Server 8.0\\bin", "Service": "MySQL80" },
  "mysql84": { "Port": 3308, "Bin": "C:\\Program Files\\MySQL\\MySQL Server 8.4\\bin", "Service": "MySQL84" }
}
```

You can find the service name with `Get-Service *mysql*`. Then save the credentials:

```powershell
devhost db login --on mysql84
```

### 4. Moving from MAMP PRO

`devhost import-mamp` reads the hosts from MAMP PRO's database (`%APPDATA%\Appsolute\MAMPPRO\userdb\mamp.db`, read-only) and creates one devhost site for each:

- the domain, the folder and the aliases stay the same;
- each site keeps the PHP version it had in MAMP (`--php X.Y` uses one version for all);
- every site gets an mkcert certificate;
- the sites use a new `mamp` database instance: MAMP's MySQL (`C:\MAMP\bin\mysql\bin`, MAMP's port, service `MAMPPRO-MySQL`), where the databases already are. `--db <instance>` uses another one.

The database is read with the SQLite included in Windows (`winsqlite3.dll`): nothing else is needed.

```powershell
devhost import-mamp --dry-run          # what it would import, with the PHP version of each site
devhost php install 7.4                # the versions the dry run says are missing
devhost import-mamp
```

Then stop Apache from MAMP PRO (MAMP's MySQL can stay on) and start devhost:

```powershell
devhost start
```

Sites already in devhost are skipped, so the command can be run again after installing a missing PHP version. `--only a.local,b.local` imports only some sites.

### 5. First site

```powershell
devhost add shop.local --root C:\projects\shop\pub --php 8.3
devhost start
devhost open shop.local
```

## Notes

- **Port 80 in use:** if `devhost start` says port 80 is used by `System`, it is usually IIS or the "World Wide Web Publishing" service (W3SVC). Turn it off from *Windows Features*.
- **Xdebug:** Scoop does not install it. `devhost php xdebug 8.3 on` tells you which dll to download from xdebug.org and where to save it.
- **Per-site error level:** `devhost php level site.local all` writes a `.user.ini` in the site root. If the site already has its own `.user.ini`, devhost leaves it alone and tells you what to add by hand.
- **php.ini:** each version has its own php.ini in `%USERPROFILE%\.devhost\php\X.Y\php.ini`, editable with `devhost php ini X.Y`. devhost's settings (memory, timeouts, Mailpit, error level) live in `conf.d\99-devhost.ini`, which is regenerated on every start.
- **Per-folder PHP in the terminal:** add this line to your PowerShell profile (`notepad $PROFILE`):

  ```powershell
  devhost shell-init | Out-String | Invoke-Expression
  ```

- **Autostart:** `devhost autostart on` creates a Scheduled Task that starts Apache, PHP and Mailpit when you log on to Windows.
