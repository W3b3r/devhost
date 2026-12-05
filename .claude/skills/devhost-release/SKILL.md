---
name: devhost-release
description: Prepare a new devhost version: version number, changelog, checks, commit and tag. Use it when the user asks for a release or to bump the devhost version.
---

# Releasing a devhost version

## 1. Version number

Semver, starting from the current version in `macos/devhost` (`DEVHOST_VERSION="X.Y.Z"`):
- **patch** (0.2.1): bugfixes only;
- **minor** (0.3.0): new commands or options;
- **major**: incompatible change to the format of `~/.devhost/config` or the site files.

Update the version in two places:
- `macos/devhost`: `DEVHOST_VERSION="X.Y.Z"`, with the atomic procedure;
- `windows/devhost.ps1`: `$DevhostVersion = 'X.Y.Z-win'`, keeping BOM and CRLF;
- `mcp/devhost_mcp.py`: `SERVER_VERSION = "X.Y.Z"`.

## 2. Changelog

In `CHANGELOG.md` rename "Unreleased" to `## X.Y.Z — YYYY-MM-DD`, with macOS and Windows sections. Entries are in English and describe what changes for devhost users, not how the code is built.

## 3. Checks

Run the checks described in `CLAUDE.md`:
- syntax;
- constructs bash 3.2 doesn't support;
- BOM of `devhost.ps1`;
- translations: `python3 tools/gen-i18n.py --check`;
- `init` in a temporary `DEVHOST_HOME`.

Also:
- check that no personal data ended up in the repository:

  ```bash
  git grep -nE 'ngrok-free\.dev|@[a-z0-9-]+\.(it|com)|password='
  ```

  Review the results by hand: only generic text and placeholders may appear.
- check that the help of both versions lists the new commands.

## 4. Commit and tag

Only if the user asks:

```bash
git add -A
git commit -m "devhost X.Y.Z"
git tag vX.Y.Z
```

Pushing is up to the user.

## 5. Packages (after the tag is on GitHub)

The Homebrew formula and the Scoop manifest live in `packaging/` and are copied to the `W3b3r/homebrew-devhost` and `W3b3r/scoop-devhost` repositories (see `packaging/README.md`).

1. Download the release archives and compute their hashes:

   ```bash
   curl -sSfL -o /tmp/d.tar.gz https://github.com/W3b3r/devhost/archive/refs/tags/vX.Y.Z.tar.gz && shasum -a 256 /tmp/d.tar.gz
   curl -sSfL -o /tmp/d.zip https://github.com/W3b3r/devhost/archive/refs/tags/vX.Y.Z.zip && shasum -a 256 /tmp/d.zip
   ```

2. `packaging/homebrew/Formula/devhost.rb`: `url` and `sha256` (of the tar.gz).
3. `packaging/scoop/devhost.json`: `version`, `url`, `hash` (of the zip), `extract_dir` (`devhost-X.Y.Z`).
4. Commit, then give the user the two files to copy into the tap and the bucket. Pushing is up to the user.

## 6. Install

- **macOS:** `/opt/homebrew/bin/devhost` points to `macos/devhost` in the repository, so the new version is already live. If autostart is on, write in chat that the user must run `devhost autostart on`, which asks for sudo.
- **Windows:** the user updates the folder with `git pull` (or copies the files) on the Windows machine.
