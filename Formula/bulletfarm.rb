class Bulletfarm < Formula
  desc "Multi-agent software production line powered by Gas City"
  homepage "https://github.com/npavlov/bulletfarm"
  license "MIT"

  # stable release: begin (written by tools/release.sh formula, see docs/release.md)
  version "0.1.0"
  on_macos do
    on_arm do
      url "https://github.com/npavlov/bulletfarm/releases/download/v0.1.0/bulletfarm-0.1.0-darwin-arm64.tar.gz"
      sha256 "5bc7f5cfbcbf8ec77ce96634f58c82a4f5b273084d1cc7bf9c0a12e19383de33"
    end
    on_intel do
      url "https://github.com/npavlov/bulletfarm/releases/download/v0.1.0/bulletfarm-0.1.0-darwin-amd64.tar.gz"
      sha256 "4dd5284e99de943b934b91f4ec20592c8ee66f441c148216698c1321361f680a"
    end
  end
  on_linux do
    on_arm do
      url "https://github.com/npavlov/bulletfarm/releases/download/v0.1.0/bulletfarm-0.1.0-linux-arm64.tar.gz"
      sha256 "743763f70dc1acf8c4e3d4f3294c1190be90a4ac925ec27c7223143c1ec29362"
    end
    on_intel do
      url "https://github.com/npavlov/bulletfarm/releases/download/v0.1.0/bulletfarm-0.1.0-linux-amd64.tar.gz"
      sha256 "6c4764e2928ee72cc43ea563facd5de4ca5e2ad9c4357f8ded756302abea162b"
    end
  end
  # stable release: end

  # The development version builds from source. A stable release installs the
  # prebuilt archive and needs none of these.
  head do
    url "https://github.com/npavlov/bulletfarm.git", branch: "main"

    depends_on "go" => :build
    depends_on "node" => :build
    depends_on "pnpm" => :build
  end

  depends_on "jq"
  depends_on "ruby"
  depends_on "tmux"

  def install
    system "bash", "tools/install.sh", "--prefix", prefix
  end

  def caveats
    <<~EOS
      After an upgrade, run for each city:
        bulletfarm --city CITY upgrade-city

      Let runs finish before you upgrade: Homebrew removes the old version,
      so a gate that is checking work at that moment fails its attempt.
    EOS
  end

  test do
    assert_match "preflight", shell_output("#{bin}/bulletfarm --help")
    assert_match "bulletfarm-cc", shell_output("#{bin}/bulletfarm-cc version")
  end
end
