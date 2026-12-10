class Gtok < Formula
  desc "Inject GPG-encrypted Keychain tokens into a single command"
  homepage "https://github.com/sheatsley/gtok"
  url "https://github.com/sheatsley/gtok/archive/refs/tags/v0.1.0.tar.gz"
  sha256 "d4e0482dca902d8cf2078e0e0659a5ecf414961432ede06efae6a0593cf84e1c"
  license "MIT"

  depends_on arch: :arm64
  depends_on macos: :ventura
  depends_on "gnupg"

  def install
    system "scripts/build.sh", "--disable-sandbox"
    bin.install ".build/release/gtok"
  end

  test do
    assert_equal "gtok #{version}", shell_output("#{bin}/gtok --version").strip
    assert_match "(runtime)", shell_output("codesign --display --verbose #{bin}/gtok 2>&1")
  end
end
