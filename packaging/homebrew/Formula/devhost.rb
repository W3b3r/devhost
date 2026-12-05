# Homebrew formula for devhost. Copy it to Formula/devhost.rb in the W3b3r/homebrew-devhost tap.
# At every release: update url and sha256 (see the devhost-release skill).
class Devhost < Formula
  desc "Local PHP development environment: Apache, PHP per site, mkcert, MySQL, Mailpit"
  homepage "https://github.com/W3b3r/devhost"
  url "https://github.com/W3b3r/devhost/archive/refs/tags/v0.3.5.tar.gz"
  sha256 "b9dc8b0e242ce6bd80f04efd3443aca2d70873ba5d3e613b6d0134ed54cbd579"
  license "MIT"

  depends_on "httpd"
  depends_on "mailpit"
  depends_on "mkcert"
  depends_on "nss" # mkcert certificates trusted by Firefox
  depends_on :macos

  def install
    # the script finds the MCP server in ../mcp next to its real path
    libexec.install "macos", "mcp"
    bin.install_symlink libexec/"macos/devhost"
  end

  def caveats
    <<~EOS
      devhost needs at least one PHP version from the shivammathur/php tap:
        brew tap shivammathur/php
        brew install shivammathur/php/php@8.3

      Then:
        devhost init
        devhost ssl setup
        devhost doctor

      Moving from MAMP PRO: devhost import-mamp --dry-run
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/devhost version")
  end
end
