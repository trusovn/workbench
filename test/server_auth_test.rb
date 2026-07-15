require "minitest/autorun"
require "open3"
require "rbconfig"
require "socket"
require "timeout"
require "uri"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
RUBY = RbConfig.ruby unless defined?(RUBY)

class ServerAuthTest < Minitest::Test
  def test_startup_url_exchanges_once_for_a_protected_session
    with_server do |server|
      url = read_startup_url(server)
      token = URI(url).query.delete_prefix("token=")

      response = request(server[:port], URI(url).request_uri)
      assert_equal 303, response[:status]
      redirect = URI(response[:headers]["location"])
      assert_equal "/", redirect.path
      assert_nil redirect.query

      cookie = response[:headers]["set-cookie"]
      assert_match(/\Aworkbench_session=[A-Za-z0-9_-]+;/, cookie)
      assert_includes cookie, "HttpOnly"
      assert_includes cookie, "SameSite=Strict"
      refute_includes cookie, token

      response = request(server[:port], "/health", "Cookie" => cookie.split(";", 2).first)
      assert_equal 200, response[:status]
      assert_equal "ok\n", response[:body]

      reused = request(server[:port], URI(url).request_uri)
      assert_equal 401, reused[:status]
      refute_includes reused[:body], token
      refute reused[:headers].key?("set-cookie")
    end
  end

  def test_invalid_exchange_and_unauthenticated_access_reveal_no_credentials
    with_server do |server|
      url = read_startup_url(server)
      token = URI(url).query.delete_prefix("token=")

      invalid = request(server[:port], "/auth?token=invalid")
      assert_equal 401, invalid[:status]
      refute_includes invalid[:body], token
      refute_includes invalid[:body], "invalid"
      refute invalid[:headers].key?("set-cookie")

      unauthenticated = request(server[:port], "/health")
      assert_equal 401, unauthenticated[:status]
      refute_includes unauthenticated[:body], token

      valid = request(server[:port], URI(url).request_uri)
      assert_equal 303, valid[:status]

      combined_output = server[:stdout].read_nonblock(4096, exception: false).to_s +
        server[:stderr].read_nonblock(4096, exception: false).to_s
      refute_includes combined_output, token
      refute_includes combined_output, "invalid"
    end
  end

  def test_restart_invalidates_the_previous_startup_token_and_session
    old_url = nil
    old_cookie = nil

    with_server do |server|
      old_url = read_startup_url(server)
      exchange = request(server[:port], URI(old_url).request_uri)
      old_cookie = exchange[:headers].fetch("set-cookie").split(";", 2).first
    end

    with_server do |server|
      new_url = read_startup_url(server)
      refute_equal old_url, new_url

      old_token = URI(old_url).query.delete_prefix("token=")
      invalid = request(server[:port], "/auth?token=#{old_token}")
      assert_equal 401, invalid[:status]

      unauthorized = request(server[:port], "/health", "Cookie" => old_cookie)
      assert_equal 401, unauthorized[:status]
    end
  end

  private

  def with_server
    server = spawn_server
    wait_until_listening(server)
    yield server
  ensure
    if server && server[:wait_thread].alive?
      Process.kill("INT", server[:wait_thread].pid)
      Timeout.timeout(3) { server[:wait_thread].value }
    end
    stop_process(server && server[:wait_thread])
    [server && server[:stdin], server && server[:stdout], server && server[:stderr]].compact.each(&:close)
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
    { stdin: stdin, stdout: stdout, stderr: stderr, wait_thread: wait_thread, port: port }
  end

  def read_startup_url(server)
    line = Timeout.timeout(3) { server[:stdout].gets }
    refute_nil line, server[:stderr].read_nonblock(4096, exception: false).to_s
    assert_equal :wait_readable, server[:stdout].read_nonblock(4096, exception: false)

    url = line.strip
    uri = URI(url)
    assert_equal "http", uri.scheme
    assert_equal "127.0.0.1", uri.host
    assert_equal server[:port], uri.port
    assert_equal "/auth", uri.path
    assert_match(/\Atoken=[A-Za-z0-9_-]{32,}\z/, uri.query)
    url
  end

  def available_port
    socket = TCPServer.new("127.0.0.1", 0)
    socket.addr[1]
  ensure
    socket&.close
  end

  def wait_until_listening(server)
    Timeout.timeout(3) do
      loop do
        raise "server exited before listening" unless server[:wait_thread].alive?
        TCPSocket.new("127.0.0.1", server[:port]).close
        break
      rescue Errno::ECONNREFUSED
        sleep 0.01
      end
    end
  end

  def request(port, path, headers = {})
    socket = TCPSocket.new("127.0.0.1", port)
    lines = ["GET #{path} HTTP/1.1", "Host: 127.0.0.1:#{port}", "Connection: close"]
    headers.each { |name, value| lines << "#{name}: #{value}" }
    socket.write(lines.join("\r\n") + "\r\n\r\n")

    head, body = socket.read.split("\r\n\r\n", 2)
    status_line, *header_lines = head.split("\r\n")
    parsed_headers = header_lines.to_h do |line|
      name, value = line.split(":", 2)
      [name.downcase, value.strip]
    end
    { status: Integer(status_line.split.fetch(1)), headers: parsed_headers, body: body }
  ensure
    socket&.close
  end

  def stop_process(wait_thread)
    return unless wait_thread&.alive?
    Process.kill("KILL", wait_thread.pid)
    wait_thread.value
  end
end
