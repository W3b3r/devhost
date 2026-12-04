# devhost — context for Claude Code

A local PHP development environment (MAMP PRO replacement): Apache, multiple PHP versions with the version chosen per site, mkcert certificates, MySQL, Mailpit, ngrok. Two independent scripts with the same commands:

- `macos/devhost`: Bash, must run with macOS's `/bin/bash` **3.2**. **In daily use.**
- `windows/devhost.ps1`: PowerShell **5.1** and 7. Tested on Windows 11 (see `windows/README.md` for what is not tested yet).

Before changing anything read:
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): how it works;
- [docs/DECISIONS.md](docs/DECISIONS.md): why, and the bugs already fixed.

## Language

- **Scripts** (messages, help, comments): **English**, with short, simple sentences. Messages are format strings (`%s` in bash, `{0}` in PowerShell) with the values passed as arguments, never interpolated into the text.
- **Italian translation:** `i18n/it.txt` (`English ||| Italian`). After adding or changing a message run `python3 tools/gen-i18n.py`: it regenerates the catalog in both scripts (atomically for `macos/devhost`). Never edit the catalog between the `i18n catalog` markers by hand.
- **Markdown files** (README, docs, changelog, CLAUDE.md, skills): **English**.
- **Talking with the user:** Italian.

## Rules

1. **Platform parity.** A new command or a logic bugfix goes into both scripts, unless it is platform-specific. If you don't, note it in the CHANGELOG.
2. **Atomic edits to `macos/devhost`.** Bash reads the script while running it: a running devhost command (`share`, `logs -f`) breaks if the file changes under it. Work on a copy, check with `bash -n`, then `mv` it over the original (see the `devhost-bugfix` skill).
3. **Bash 3.2:**
   - no associative arrays;
   - no `${v,,}`, `mapfile`, `readarray`, `|&`, `declare -n`;
   - no `local -A`;
   - `set -u` is on: every variable must be initialized.
4. **PowerShell 5.1:**
   - no `??`, `?:`, `&&`/`||` between pipelines;
   - save `devhost.ps1` as **UTF-8 with BOM and CRLF**;
   - no `"` inside arguments to external programs;
   - wrap results that must stay arrays in `@()`;
   - `"${var}:"`, not `"$var:"`;
   - no function named like a built-in alias (`H`, `rd`, `sc`…): the alias wins. Check with `Get-Alias <name>`.
5. **Keep the help up to date.**
   - macOS: `cmd_help` with `section`/`hcmd`;
   - Windows: `Cmd-Help` with `Write-Section`/`Help-Row`;
   - also update the command table in `README.md`.
6. **Don't touch user data:**
   - no writes outside devhost's block in `/etc/hosts`;
   - never overwrite a `.user.ini` that is not devhost's;
   - `remove` never deletes projects or databases.
7. **No personal data in the repository:** no client domains, no ngrok domain, no credentials. In examples use `negozio.local` / `shop.local` and `blog.local`.
8. **Out of scope:** OpenSearch, Redis, Docker. Don't add them without an explicit request.
9. **MCP server** (`mcp/devhost_mcp.py`): Python 3.9 standard library only. Tools call the devhost command (with `DEVHOST_LANG=en`), validate every argument, and destructive ones require `confirm=true`. Never expose `share` or `autostart`. A new command that is useful to an AI assistant gets a tool too.

## Working with the user

- **One terminal only:** don't open new terminal tabs. Commands that need `sudo` or are interactive go in chat, in a separate block, for the user to run; run the ones without sudo directly.
- **ngrok tunnels:** don't open public tunnels of client sites on your own initiative.
- **Tap trust:** `brew trust` and trusting taps is up to the user.

## Checks

```bash
bash -n macos/devhost
```

```bash
grep -nE 'declare -A|local -A|mapfile|readarray|\$\{[a-zA-Z_]+,,\}' macos/devhost
```

```bash
head -c 3 windows/devhost.ps1 | xxd
```

```bash
python3 tools/gen-i18n.py --check
```

- `bash -n` checks the syntax.
- The `grep` looks for constructs bash 3.2 doesn't support and must find nothing.
- `xxd` must show `efbbbf` (the BOM).
- `gen-i18n.py --check` lists the messages without an Italian translation and must find nothing.

To try `macos/devhost` without touching the real installation:

```bash
DEVHOST_HOME=$(mktemp -d) HOSTS_FILE=$(mktemp) macos/devhost init
```

PowerShell is not available on this Mac: the user tests the Windows version on Windows.

## Local installation (macOS)

`/opt/homebrew/bin/devhost` is a symlink to `macos/devhost` in this repository, so changes are live immediately. If autostart is on, after a change the user must run `devhost autostart on` again: it asks for sudo, so write the command in chat.

## Skills

- `devhost-bugfix`: diagnosing and fixing a bug.
- `devhost-feature`: new command or option on both platforms.
- `devhost-release`: version, changelog, commit.
