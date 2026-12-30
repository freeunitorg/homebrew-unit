class Unit < Formula
  desc "Dynamic web and application server"
  homepage "https://docs.freeunit.org"
  url "https://github.com/freeunitorg/freeunit.git",
      tag:      "1.37.3",
      revision: "b8796ec7f3f4049a14469d75fccdbf42de347487"

  head "https://github.com/freeunitorg/freeunit.git", branch: "master"

  livecheck do
    url :stable
    regex(/^(\d+(?:\.\d+)+)$/i)
  end

  depends_on "rust" => :build
  depends_on "libedit"
  # The openssl formula of homebrew-core is the version 4. The whole stack
  # must use one OpenSSL version, so the paths point at the version 3.
  depends_on "openssl@3"
  depends_on "pcre2"
  depends_on "pkg-config"

  resource "njs" do
    url "https://github.com/freeunitorg/njs.git",
        tag:      "1.0.2",
        revision: "10d6f68480b6be67ba2b0c5213702006cc4d4d74"
  end

  resource "unitctl" do
    src_repo = "https://github.com/freeunitorg/freeunit"
    # The unitctl release is a separate release series. The binary of the
    # matching version is published with the release of the server.
    ctl_version = "1.37.3"
    if OS.mac? && Hardware::CPU.intel?
      url "#{src_repo}/releases/download/unitctl/#{ctl_version}/unitctl-#{ctl_version}-x86_64-apple-darwin"
      sha256 "fec671f6e7836465dd0443c01ce52cc40b31e9e37e91491a149ce30db04fa277"
    elsif OS.mac? && Hardware::CPU.arm?
      url "#{src_repo}/releases/download/unitctl/#{ctl_version}/unitctl-#{ctl_version}-aarch64-apple-darwin"
      sha256 "3b55add3e0e96abfb1ededf303493547ce45dfc1933c8d23d8fee64b6a91d46c"
    elsif OS.linux? && Hardware::CPU.intel?
      url "#{src_repo}/releases/download/unitctl/#{ctl_version}/unitctl-#{ctl_version}-x86_64-unknown-linux-gnu"
      sha256 "6ce1a2603038cf73a4f6b3dc271c8c672655fc95b7f8d4f6174fced850753d6d"
    elsif OS.linux? && Hardware::CPU.arm? && Hardware::CPU.is_64_bit?
      url "#{src_repo}/releases/download/unitctl/#{ctl_version}/unitctl-#{ctl_version}-aarch64-unknown-linux-gnu"
      sha256 "3e932d7fb1c1cdf680b497e53cae37c1d809167ebcb19c55bfb4582d09124a69"
    else
      odie "Unsupported architecture"
    end
  end

  def install
    resource("unitctl").stage buildpath/"unitctl"
    cd "unitctl" do
      bin.install Dir.glob("unitctl-*").first => "unitctl"
    end

    resource("njs").stage buildpath/"njs"
    cd "njs" do
      system "./configure", "--no-libxml2", "--no-zlib", "--no-openssl", "--no-quickjs"
      system "make", "libnjs", "njs"
      bin.install "build/njs" => "njs-unit"
    end

    ENV.prepend_path "PKG_CONFIG_PATH", buildpath/"njs/build"
    system "./configure",
              "--prefix=#{prefix}",
              "--sbindir=#{bin}",
              "--logdir=#{var}/log",
              "--log=#{var}/log/unit/unit.log",
              "--runstatedir=#{var}/run",
              "--pid=#{var}/run/unit/unit.pid",
              "--control=unix:#{var}/run/unit/control.sock",
              "--modulesdir=#{HOMEBREW_PREFIX}/lib/unit/modules",
              "--statedir=#{var}/state/unit",
              "--tmpdir=/tmp",
              "--openssl",
              "--njs",
              "--otel",
              "--cc-opt=-I#{formula_opt_include("openssl@3")}",
              "--ld-opt=-L#{formula_opt_lib("openssl@3")}"

    system "make"
    system "make", "install", "libunit-install"
    bin.install "tools/setup-unit"
    bin.install "tools/unitc"
  end

  post_install_steps do
    mkdir_p "lib/unit/modules"
    mkdir_p "log/unit", base: :var
    mkdir_p "run/unit", base: :var
    mkdir_p "state/unit/certs", base: :var
  end

  service do
    run [opt_bin/"unitd", "--no-daemon"]
    run_type :immediate
  end

  test do
    require "socket"

    server = TCPServer.new(0)
    port = server.addr[1]
    server.close

    expected_output = "Hello world!"
    (testpath/"index.html").write expected_output
    assert_match version.to_s, shell_output("#{bin}/unitctl --version") unless build.head?
    (testpath/"unit.conf").write <<~EOS
      {
        "routes": [ { "action": { "share": "#{testpath}/$uri" } } ],
        "listeners": { "*:#{port}": { "pass": "routes" } }
      }
    EOS
    # The server stores the configuration in the state directory, and the
    # directory has to exist before the server starts.
    (testpath/"state").mkpath

    system bin/"unitd", "--log", "#{testpath}/unit.log",
                        "--control", "unix:#{testpath}/control.sock",
                        "--pid", "#{testpath}/unit.pid",
                        "--statedir", "#{testpath}/state"
    sleep 3

    pid = File.open(testpath/"unit.pid") { |f| f.gets.chop.to_i }

    system "curl", "-s", "--max-time", "120", "--unix-socket", "#{testpath}/control.sock",
                    "-X", "PUT",
                    "-d", "@#{testpath}/unit.conf", "127.0.0.1/config"

    assert_match expected_output,
                 shell_output("curl -s --max-time 120 127.0.0.1:#{port}")
  rescue => e
    # The log of the server tells why the application did not start.
    warn shell_output("tail -20 \"#{testpath}/unit.log\"") if (testpath/"unit.log").exist?
    raise e
  ensure
    Process.kill("TERM", pid) if pid
  end
end
