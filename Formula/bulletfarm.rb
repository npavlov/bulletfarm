class Bulletfarm < Formula
  desc "Multi-agent software production line powered by Gas City"
  homepage "https://github.com/npavlov/bulletfarm"
  license "MIT"

  # stable release: begin (written by tools/release.sh formula, see docs/release.md)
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
