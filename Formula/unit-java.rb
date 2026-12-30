class UnitJava < Formula
  desc "Java module for Unit application server"
  homepage "https://docs.freeunit.org"
  url "https://github.com/freeunitorg/freeunit.git",
      tag:      "1.37.3",
      revision: "b8796ec7f3f4049a14469d75fccdbf42de347487"

  head "https://github.com/freeunitorg/freeunit.git", branch: "master"

  livecheck do
    url :stable
    regex(/^(\d+(?:\.\d+)+)$/i)
  end

  depends_on "openjdk@21"
  # The openssl formula of homebrew-core is the version 4. The whole stack
  # must use one OpenSSL version, so the paths point at the version 3.
  depends_on "openssl@3"
  depends_on "unit@1.37.3"

  def install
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
              "--cc-opt=-I#{formula_opt_include("openssl@3")}",
              "--ld-opt=-L#{formula_opt_lib("openssl@3")}"

    inreplace "build/autoconf.data",
        "NXT_MODULESDIR='#{HOMEBREW_PREFIX}/lib/unit/modules'",
        "NXT_MODULESDIR='#{lib}/unit/modules'"

    inreplace "auto/modules/java",
         "$NXT_JAVAC -version 2>&1", "$NXT_JAVAC -version 2>/dev/null"

    system "./configure", "java"
    system "make", "java"
    system "make", "java-install"
  end

  test do
    require "socket"

    server = TCPServer.new(0)
    port = server.addr[1]
    server.close

    expected_output = "Hello world!"
    (testpath/"unit.conf").write <<~EOS
      {
        "listeners": { "*:#{port}": { "pass": "applications/test" } },
        "applications": {
          "test": { "type": "java", "webapp": "#{testpath}" }
        }
      }
    EOS
    (testpath/"index.jsp").write <<~EOS
      <%@ page contentType="text/plain"%>#{expected_output}
    EOS
    (testpath/"state/certs").mkpath

    system "#{HOMEBREW_PREFIX}/bin/unitd", "--log", "#{testpath}/unit.log",
                        "--control", "unix:#{testpath}/control.sock",
                        "--pid", "#{testpath}/unit.pid",
                        "--statedir", "#{testpath}/state"
    sleep 3

    pid = File.open(testpath/"unit.pid") { |f| f.gets.chop.to_i }

    # "brew test" stops the whole test after 300 seconds, so both requests
    # share one deadline. The start of the JVM takes more than 120 seconds
    # on a macOS runner with a cold cache.
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 270
    left = -> { [deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 1].max.ceil }

    system "curl", "-sS", "--fail-with-body", "--max-time", left.call.to_s,
                    "--unix-socket", "#{testpath}/control.sock",
                    "-X", "PUT",
                    "-d", "@#{testpath}/unit.conf", "127.0.0.1/config"

    assert_match expected_output,
                 shell_output("curl -sS --fail --retry 10 --retry-connrefused " \
                              "--max-time #{left.call} 127.0.0.1:#{port}")
  rescue => e
    # The log of the server tells why the application did not start.
    warn shell_output("tail -20 \"#{testpath}/unit.log\"") if (testpath/"unit.log").exist?
    raise e
  ensure
    Process.kill("TERM", pid) if pid
  end
end
