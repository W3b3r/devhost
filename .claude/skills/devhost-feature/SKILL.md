---
name: devhost-feature
description: Add or change a devhost command or option on macOS and Windows while keeping the two versions in sync. Use it when the user asks for a new devhost feature.
---

# Adding a feature to devhost

## 1. Design

- The command name follows the existing pattern: `devhost <group> <action> [arguments] [--options]`. Examples: `php level`, `db login`, `logs clear`.
- If the request isn't already precise, propose the command syntax and expected output to the user before writing code.
- Check in `CLAUDE.md` that the feature isn't out of scope (OpenSearch, Redis, Docker).

## 2. Where to make changes

| What | macOS (`macos/devhost`) | Windows (`windows/devhost.ps1`) |
|---|---|---|
| New setting | default in `load_config` + template in `cmd_init` | `New-DefaultConfig` (+ `Get-Config` if it is a nested object) |
| New site field | `load_site` (reset) + `cmd_add` + `gen_vhost` | `Get-Site` (default) + `Cmd-Add` + `Write-Vhost` |
| New command | `cmd_<name>` function + line in `main`'s `case` | `Cmd-<Name>` function + line in the final `switch ($cmd)` |
| Subcommand | `case` inside the group's `cmd_*` | `switch` inside the group's `Cmd-*` |
| Help | `cmd_help`, in the right section, with `hcmd` | `Cmd-Help`, with `H` |
| Status or diagnostics | `cmd_status`, `cmd_doctor` | `Cmd-Status`, `Cmd-Doctor` |

If the feature changes the generated configuration, the command must end with `apply_changes` / `Apply-Changes`.

## 3. Style

- Output: `ok`, `info`, `warn`, `err`, `die` (Windows: `Write-Ok`, `Write-Info`, `Write-Warn2`, `Write-Err`, `Stop-Devhost`). For headings, `section "$C_COLOR" "Title"`.
- Messages in Italian, short. An error always says how to fix it, for example "PHP 8.5 non installato: devhost php install 8.5".
- Destructive actions ask for confirmation with `confirm` / `Confirm-Ask` and accept `--yes`.

## 4. Write the code

- `macos/devhost`: always use the atomic procedure from the `devhost-bugfix` skill (copy, patch, `bash -n`, `mv`).
- `windows/devhost.ps1`: follow the PowerShell 5.1 rules in `CLAUDE.md` and rewrite with BOM and CRLF.
- If the feature exists on one platform only, say so in the help ("solo macOS") and in the command table in `README.md`.

## 5. Document

- `README.md`: command table.
- `macos/README.md` or `windows/README.md`: if installation steps are needed.
- `docs/ARCHITECTURE.md`: if how it works changes (new generated files, new ports, new processes).
- `docs/DECISIONS.md`: if you chose a non-obvious approach.
- `CHANGELOG.md`: entry under "Unreleased".

## 6. Verify

Run the checks described in `CLAUDE.md`, then try the new command with a temporary `DEVHOST_HOME`. At the end give the user the commands to try it for real: in chat for those that need sudo, and all of the Windows ones.
