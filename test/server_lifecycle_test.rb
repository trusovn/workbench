require "minitest/autorun"
require "open3"
require "rbconfig"
require "socket"
require "timeout"
require "tmpdir"

ROOT = File.expand_path("..", __dir__)
WORK = File.join(ROOT, "bin", "work")
RUBY = RbConfig.ruby

require File.join(ROOT, "lib", "workbench", "server")

class ServerLifecycleTest < Minitest::Test
  def test_production_defaults_are_loopback_only
    server = Workbench::Server.new

    assert_equal "127.0.0.1", server.bind_address
    assert_equal 7331, server.port
  end

  def test_existing_routes_require_authentication
    with_server do |port|
      status, body = request(port, "/health")
      assert_equal 401, status
      assert_equal "unauthorized\n", body

      status, body = request(port, "/not-yet-a-route")
      assert_equal 401, status
      assert_equal "unauthorized\n", body
    end
  end

  def test_ctrl_c_stops_cleanly
    stdin, stdout, stderr, wait_thread, port = spawn_server
    wait_until_listening(port, wait_thread)

    Process.kill("INT", wait_thread.pid)
    status = Timeout.timeout(3) { wait_thread.value }

    assert status.success?, stderr.read
  ensure
    stop_process(wait_thread)
    [stdin, stdout, stderr].compact.each(&:close)
  end

  def test_occupied_port_fails_clearly
    listener = TCPServer.new("127.0.0.1", 0)
    port = listener.addr[1]
    script = <<~RUBY
      require "./lib/workbench/server"
      begin
        Workbench::Server.new(port: Integer(ARGV.fetch(0))).start
      rescue Workbench::ServerError => e
        warn e.message
        exit 1
      end
    RUBY

    _stdout, stderr, status = Open3.capture3(
      RUBY, "-Ilib", "-e", script, port.to_s, chdir: ROOT
    )

    refute status.success?
    assert_match(/127\.0\.0\.1:#{port}.*already in use/i, stderr)
  ensure
    listener&.close
  end

  def test_manager_reports_how_to_install_missing_webrick
    Dir.mktmpdir("missing-webrick-") do |directory|
      File.write(File.join(directory, "webrick.rb"), "raise LoadError, 'hidden for test'\n")
      env = { "RUBYLIB" => directory }

      _stdout, stderr, status = Open3.capture3(env, RUBY, WORK, "manager", chdir: ROOT)

      refute status.success?
      assert_match(/WEBrick is required/, stderr)
      assert_match(/gem install webrick/, stderr)
    end
  end

  def test_usage_and_makefile_expose_manager_command
    stdout, stderr, status = Open3.capture3(RUBY, WORK, "help", chdir: ROOT)
    assert status.success?, stderr
    assert_match(/^\s+work manager$/, stdout)

    stdout, stderr, status = Open3.capture3("make", "-n", "manager", chdir: ROOT)
    assert status.success?, stderr
    assert_match(%r{\./bin/work manager}, stdout)
  end

  private

  def with_server
    stdin, stdout, stderr, wait_thread, port = spawn_server
    wait_until_listening(port, wait_thread)
    yield port
  ensure
    if wait_thread&.alive?
      Process.kill("INT", wait_thread.pid)
      Timeout.timeout(3) { wait_thread.value }
    end
    stop_process(wait_thread)
    [stdin, stdout, stderr].compact.each(&:close)
  end

  def spawn_server
    port = available_port
    script = <<~RUBY
      require "./lib/workbench/server"
      Workbench::Server.new(port: Integer(ARGV.fetch(0))).start
    RUBY
    stdin, stdout, stderr, wait_thread = Open3.popen3(
      RUBY, "-Ilib", "-e", script, port.to_s, chdir: ROOT
    )
    [stdin, stdout, stderr, wait_thread, port]
  end

  def available_port
    socket = TCPServer.new("127.0.0.1", 0)
    socket.addr[1]
  ensure
    socket&.close
  end

  def wait_until_listening(port, wait_thread)
    Timeout.timeout(3) do
      loop do
        raise "server exited before listening" unless wait_thread.alive?
        TCPSocket.new("127.0.0.1", port).close
        break
      rescue Errno::ECONNREFUSED
        sleep 0.01
      end
    end
  end

  def request(port, path)
    socket = TCPSocket.new("127.0.0.1", port)
    socket.write("GET #{path} HTTP/1.1\r\nHost: 127.0.0.1:#{port}\r\nConnection: close\r\n\r\n")
    response = socket.read
    head, body = response.split("\r\n\r\n", 2)
    [Integer(head.split.fetch(1)), body]
  ensure
    socket&.close
  end

  def stop_process(wait_thread)
    return unless wait_thread&.alive?
    Process.kill("KILL", wait_thread.pid)
    wait_thread.value
  end
end
