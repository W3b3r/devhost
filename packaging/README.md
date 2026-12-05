# Packages

Templates for installing devhost with a package manager. They point to the release archives that GitHub creates for each tag.

| File | Copy to | Users install with |
|---|---|---|
| `homebrew/Formula/devhost.rb` | `Formula/devhost.rb` in the `W3b3r/homebrew-devhost` repository | `brew install w3b3r/devhost/devhost` |
| `scoop/devhost.json` | `bucket/devhost.json` in the `W3b3r/scoop-devhost` repository | `scoop bucket add devhost https://github.com/W3b3r/scoop-devhost` then `scoop install devhost/devhost` |

Homebrew requires the tap repository to be named `homebrew-<name>`. Scoop accepts any name; `bucket/` is the usual folder.

## At every release

Update the URL and the hash in both files (the steps are in the `devhost-release` skill), then copy them to the two repositories.

The Scoop manifest also has `checkver` and `autoupdate`: in the bucket, Scoop's `checkver.ps1 -Update` can update it by itself.

## Notes

- **Homebrew:** the formula installs `macos/` and `mcp/` in `libexec` and links `devhost` into `bin`. PHP is not a dependency: it comes from the `shivammathur/php` tap, which the caveats explain.
- **Scoop:** the `devhost` command is the `devhost.cmd` launcher, which runs the script with `-ExecutionPolicy Bypass`, so it works without changing the execution policy. Apache, mkcert, Mailpit and PHP are suggested, not installed.
- **Data:** both keep the configuration in `~/.devhost` (`%USERPROFILE%\.devhost`), so updating or reinstalling the package does not touch sites and settings.
