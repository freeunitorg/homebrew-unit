class Unit < Formula
  desc "Dynamic web and application server"
  homepage "https://docs.freeunit.org"
  url "https://github.com/freeunitorg/freeunit.git",
      tag:      "1.37.4",
      revision: "f57ad67ed4a6863517263e9ff886a78af47799ea"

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
    ctl_version = "1.37.4"
    if OS.mac? && Hardware::CPU.intel?
      url "#{src_repo}/releases/download/unitctl/#{ctl_version}/unitctl-#{ctl_version}-x86_64-apple-darwin"
      sha256 "a34a26a0be299872dc37a6a15d9f52cc963c6b52653e6c364382b044b63fb9c9"
    elsif OS.mac? && Hardware::CPU.arm?
      url "#{src_repo}/releases/download/unitctl/#{ctl_version}/unitctl-#{ctl_version}-aarch64-apple-darwin"
      sha256 "a77193ec95ba38bb4f863c920db32d856cb780413ff319eeb73d92f9d8b15186"
    elsif OS.linux? && Hardware::CPU.intel?
      url "#{src_repo}/releases/download/unitctl/#{ctl_version}/unitctl-#{ctl_version}-x86_64-unknown-linux-gnu"
      sha256 "bdb0d51a767f53091580164ecb76381c26f67da35614b584e7cf7fd21bf9f718"
    elsif OS.linux? && Hardware::CPU.arm? && Hardware::CPU.is_64_bit?
      url "#{src_repo}/releases/download/unitctl/#{ctl_version}/unitctl-#{ctl_version}-aarch64-unknown-linux-gnu"
      sha256 "3fa52e28abb953dc4d24c38a4554d08bbff73953e8d5de7159df9f7021c59a64"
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
    mkdir_p "unit/modules", base: :lib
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
