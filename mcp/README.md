# devhost MCP server

A local [Model Context Protocol](https://modelcontextprotocol.io) server that lets AI assistants (Claude Code, Claude Desktop, Cursor, Windsurf…) manage devhost: create and change sites, switch PHP versions, start services, manage databases, read logs and read the emails caught by Mailpit.

- Single file, `devhost_mcp.py`, Python 3.9+ standard library only.
- stdio transport (JSON-RPC 2.0, one message per line).
- Every tool runs a `devhost` command, so it follows the same rules as the command line.

## Setup

`devhost mcp setup` prints the configuration for this machine.

### macOS

Claude Code:

```bash
claude mcp add devhost -- devhost mcp
```

Other clients (JSON):

```json
{
  "mcpServers": {
    "devhost": { "command": "/opt/homebrew/bin/devhost", "args": ["mcp"] }
  }
}
```

Python 3 comes with the Xcode Command Line Tools. When a tool needs administrator rights (starting Apache on ports 80/443, the hosts file), macOS shows a password dialog.

### Windows

The client starts Python directly, with `DEVHOST_BIN` pointing to `devhost.ps1`:

```json
{
  "mcpServers": {
    "devhost": {
      "command": "C:\\Users\\you\\scoop\\apps\\python\\current\\python.exe",
      "args": ["-I", "C:\\path\\to\\devhost\\mcp\\devhost_mcp.py"],
      "env": { "DEVHOST_BIN": "C:\\path\\to\\devhost\\windows\\devhost.ps1" }
    }
  }
}
```

Install Python with `scoop install python` if it is missing. Windows asks for administrator approval with its own prompt when the hosts file or a MySQL service must change.

## Tools

| Tool | What it does | Kind |
|---|---|---|
| `status` | state of Apache, PHP, MySQL, Mailpit | read |
| `list_sites` | sites with PHP version, database, SSL, state, root; optional filter text | read |
| `site_info` | details of one site | read |
| `php_versions` | installed PHP versions, ports, state | read |
| `php_levels` | error level per PHP version and per site | read |
| `xdebug_status` | Xdebug per PHP version | read |
| `doctor` | environment check | read |
| `logs` | last lines of the Apache, PHP or site error log | read |
| `db_list` | databases of an instance | read |
| `mail_list` | emails caught by Mailpit, with an optional search | read |
| `mail_read` | one email: headers, text, links (`id=latest` for the newest) | read |
| `add_site` | create a site (vhost, certificate, hosts) | change |
| `set_php` | change the PHP version of a site | change |
| `set_php_level` | error level of a PHP version or a site | change |
| `xdebug` | Xdebug on or off for a PHP version | change |
| `set_site_enabled` | enable or disable a site | change |
| `service` | start, stop or restart services | change |
| `rebuild` | regenerate the configuration | change |
| `ssl_renew` | new certificate for a site | change |
| `set_site_db` | MySQL instance of one or more sites | change |
| `db_create` | create a database | change |
| `db_import` | import a `.sql` / `.sql.gz` dump | change |
| `db_export` | export a database to `.sql.gz` | change |
| `logs_clear` | empty log files | change |
| `remove_site` | remove a site (project files and databases stay) | destructive |
| `db_drop` | delete a database | destructive |
| `mail_clear` | delete every caught email | destructive |

Destructive tools run only with `confirm=true`: the assistant must ask you first.

Not exposed on purpose: `share` (public ngrok tunnels), `autostart`, `db shell`, `db login`, `edit`, `php install`.

## Notes

- File paths (site root, dumps) must be absolute: the server does not know the assistant's working folder.
- The server runs devhost with `DEVHOST_LANG=en`, so tool results are always in English.
- To find devhost the server uses `DEVHOST_BIN`, then the script next to this folder (`../macos/devhost` or `../windows/devhost.ps1`), then `devhost` in the `PATH`.

## Testing by hand

```bash
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | devhost mcp
```
