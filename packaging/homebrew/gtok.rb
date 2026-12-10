class Gtok < Formula
  desc "Inject GPG-encrypted Keychain tokens into a single command"
  homepage "https://github.com/sheatsley/gtok"
  url "https://github.com/sheatsley/gtok/archive/refs/tags/v@VERSION@.tar.gz"
  sha256 "@SHA256@"
  license "MIT"

  depends_on arch: :arm64
  depends_on "gnupg"
  depends_on macos: :ventura

  def install
    system "scripts/build.sh", "--disable-sandbox"
    bin.install ".build/release/gtok"
  end

  test do
    assert_equal "gtok #{version}", shell_output("#{bin}/gtok --version").strip
    assert_match "(runtime)", shell_output("codesign --display --verbose #{bin}/gtok 2>&1")
  end
end
