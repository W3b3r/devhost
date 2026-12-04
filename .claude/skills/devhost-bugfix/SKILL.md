---
name: devhost-bugfix
description: Diagnose and fix a devhost bug (macos/devhost or windows/devhost.ps1). Use it when the user reports a devhost error, a site that won't load, a 500, a failing command or wrong output.
---

# Fixing a devhost bug

## 1. Understand before touching anything

1. Read `docs/DECISIONS.md`: the problem may already be known (OPcache on PHP < 7.4, `php_value` in `.htaccess`, base URL in the database with `share`…).
2. Gather facts with read-only commands, running them yourself (no sudo):

   ```bash
   devhost doctor
   ```

   ```bash
   devhost status
   ```

   ```bash
   devhost info <domain>
   ```

   ```bash
   devhost logs <domain>
   ```

   ```bash
   devhost logs php@X.Y
   ```

   ```bash
   devhost logs apache
   ```

   Generated files are in `~/.devhost/generated/` (httpd.conf, vhosts, php-fpm) and in `$(brew --prefix)/etc/php/X.Y/conf.d/99-devhost.ini`.
3. Tell the causes apart:
   - **devhost bug**: it generates a wrong configuration, or a command misbehaves;
   - **application problem**: incompatible PHP version, `.htaccess`, base URL;
   - **environment problem**: broken brew formula, missing library, port in use.

   Only the first is fixed in the script. For the others, explain to the user what to do, with ready-to-run commands.
4. Don't blame the user without evidence. If some data looks wrong (an odd alias, a missing file), first check whether devhost produced it.

## 2. Fix `macos/devhost` atomically

The script may be running right now (`share`, `logs -f`). Never edit it in place with Edit:

```bash
cp macos/devhost "$TMPDIR/devhost.new"
# edit "$TMPDIR/devhost.new" with Edit or with a python script in a file
bash -n "$TMPDIR/devhost.new" && chmod 755 "$TMPDIR/devhost.new" && mv "$TMPDIR/devhost.new" macos/devhost
```

- For long changes write a python script in a file (`patch_x.py`), with a `rep(a, b)` function that uses `assert` to check the text to replace exists. Don't use heredocs that contain `EOF`.
- If `bash -n` fails, the original stays intact.

## 3. Fix `windows/devhost.ps1`

Edit is fine, because the script isn't running on this Mac. Then check:
- BOM present: `head -c 3 windows/devhost.ps1 | xxd` must show `efbbbf`. If it is missing, rewrite the file with python, `encoding='utf-8-sig'` and `newline='\r\n'`.
- The PowerShell 5.1 rules listed in `CLAUDE.md`.

If the fix changes or adds a message, update `i18n/it.txt` and run `python3 tools/gen-i18n.py`.

## 4. Same fix on the other platform

If the bug is in shared logic (vhost generation, levels, hosts, db, share), find the matching function in the table at the end of `docs/ARCHITECTURE.md` and fix it there too.

## 5. Verify

```bash
bash -n macos/devhost
```

```bash
DEVHOST_HOME=$(mktemp -d) HOSTS_FILE=$(mktemp) macos/devhost init
```

- Try the fixed command in the isolated environment created by `init` when possible.
- On the real installation run only commands that don't need sudo, and write the ones that do in chat.
- The Windows version can't be tested here: tell the user.

## 6. Wrap up

- If the bug is not trivial, add a row to the "Known issues already fixed" table in `docs/DECISIONS.md`.
- Add an entry in `CHANGELOG.md` under "Unreleased".
- If autostart is on, remind the user: `devhost autostart on`.
