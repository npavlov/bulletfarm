class Bulletfarm < Formula
  desc "Multi-agent software production line powered by Gas City"
  homepage "https://github.com/npavlov/bulletfarm"
  head "https://github.com/npavlov/bulletfarm.git", branch: "main"
  license "MIT"

  depends_on "go" => :build
  depends_on "node" => :build
  depends_on "pnpm" => :build
  depends_on "jq"
  depends_on "ruby"
  depends_on "tmux"

  def install
    system "bash", "tools/install.sh", "--prefix", prefix
  end

  test do
    assert_match "preflight", shell_output("#{bin}/bulletfarm --help")
    assert_match "bulletfarm-cc", shell_output("#{bin}/bulletfarm-cc version")
  end
end
