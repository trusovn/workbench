require "json"
require "minitest/autorun"
require "open3"
require "rbconfig"
require "socket"
require "timeout"
require "tmpdir"
require "uri"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
RUBY = RbConfig.ruby unless defined?(RUBY)

class HttpHardeningTest < Minitest::Test
  CSP = "default-src 'none'; script-src 'self'; style-src 'self'; " \
    "connect-src 'self'; img-src 'self'; base-uri 'none'; " \
    "form-action 'none'; frame-ancestors 'none'"
  MAX_REQUEST_BODY_BYTES = 1024 * 1024

  def test_exact_host_security_headers_and_cors_absence
    with_server do |server|
      response = request(server, "/health")

      assert_equal 401, response[:status]
      assert_equal "no-referrer", response[:headers]["referrer-policy"]
      assert_equal "no-store", response[:headers]["cache-control"]
      assert_equal CSP, response[:headers]["content-security-policy"]
      refute response[:headers].key?("access-control-allow-origin")

      url = Timeout.timeout(3) { server[:stdout].gets }
      invalid = request(server, URI(url).request_uri, headers: { "Host" => "localhost:#{server[:port]}" })
      assert_policy_error invalid, 400, "invalid_host"

      valid = request(server, URI(url).request_uri)
      assert_equal 303, valid[:status]
    end
  end

  def test_mutation_guard_requires_exact_origin_and_json_content_type
    with_server do |server|
      cookie = authenticate(server)

      missing_origin = request(server, "/future", method: "POST", headers: {
        "Cookie" => cookie,
        "Content-Type" => "application/json"
      }, body: "{}")
      assert_policy_error missing_origin, 403, "invalid_origin"

      wrong_origin = request(server, "/future", method: "POST", headers: {
        "Cookie" => cookie,
        "Origin" => "http://localhost:#{server[:port]}",
        "Content-Type" => "application/json"
      }, body: "{}")
      assert_policy_error wrong_origin, 403, "invalid_origin"

      wrong_type = request(server, "/future", method: "POST", headers: {
        "Cookie" => cookie,
        "Origin" => origin(server),
        "Content-Type" => "text/plain"
      }, body: "{}")
      assert_policy_error wrong_type, 415, "invalid_content_type"

      valid_policy = request(server, "/future", method: "POST", headers: mutation_headers(server, cookie), body: "{}")
      assert_equal 404, valid_policy[:status]
      assert_equal "not_found", error_code(valid_policy)
    end
  end

  def test_mutation_guard_rejects_oversized_bodies
    with_server do |server|
      cookie = authenticate(server)
      response = request(
        server,
        "/future",
        method: "POST",
        headers: mutation_headers(server, cookie).merge(
          "Content-Length" => (MAX_REQUEST_BODY_BYTES + 1).to_s
        )
      )

      assert_policy_error response, 413, "request_body_too_large"
    end
  end

  def test_static_files_use_an_allowlist_and_fixed_content_types
    Dir.mktmpdir("workbench-web-") do |static_root|
      File.write(File.join(static_root, "index.html"), "<main>manager</main>\n")
      File.write(File.join(static_root, "app.css"), "main { color: black; }\n")
      File.write(File.join(static_root, "app.js"), "document.title = 'manager';\n")
      File.write(File.join(static_root, "secret.txt"), "must not be served\n")

      with_server(static_root: static_root) do |server|
        cookie = authenticate(server)

        index = request(server, "/", headers: { "Cookie" => cookie })
        assert_equal 200, index[:status]
        assert_equal "text/html; charset=utf-8", index[:headers]["content-type"]
        assert_equal "<main>manager</main>\n", index[:body]

        javascript = request(server, "/app.js", headers: { "Cookie" => cookie })
        assert_equal 200, javascript[:status]
        assert_equal "text/javascript; charset=utf-8", javascript[:headers]["content-type"]

        stylesheet = request(server, "/app.css", headers: { "Cookie" => cookie })
        assert_equal 200, stylesheet[:status]
        assert_equal "text/css; charset=utf-8", stylesheet[:headers]["content-type"]

        ["/secret.txt", "/lib/workbench/server.rb", "/app.js/../secret.txt"].each do |path|
          blocked = request(server, path, headers: { "Cookie" => cookie })
          refute_equal 200, blocked[:status], path
          refute_includes blocked[:body], "must not be served", path
          refute_includes blocked[:body], "class Server", path
        end
      end
    end
  end

  private

  def with_server(static_root: nil)
    server = spawn_server(static_root)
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

  def spawn_server(static_root)
    port = available_port
    initializer = static_root ?
      "Workbench::Server.new(port: Integer(ARGV.fetch(0)), static_root: ARGV.fetch(1))" :
      "Workbench::Server.new(port: Integer(ARGV.fetch(0)))"
    script = <<~RUBY
      require "./lib/workbench/server"
      #{initializer}.start
    RUBY
    arguments = [RUBY, "-Ilib", "-e", script, port.to_s]
    arguments << static_root if static_root
    stdin, stdout, stderr, wait_thread = Open3.popen3(*arguments, chdir: ROOT)
    { stdin: stdin, stdout: stdout, stderr: stderr, wait_thread: wait_thread, port: port }
  end

  def authenticate(server)
    url = Timeout.timeout(3) { server[:stdout].gets }
    response = request(server, URI(url).request_uri)
    assert_equal 303, response[:status]
    response[:headers].fetch("set-cookie").split(";", 2).first
  end

  def mutation_headers(server, cookie)
    {
      "Cookie" => cookie,
      "Origin" => origin(server),
      "Content-Type" => "application/json"
    }
  end

  def origin(server)
    "http://127.0.0.1:#{server[:port]}"
  end

  def assert_policy_error(response, status, code)
    assert_equal status, response[:status]
    assert_equal "application/json; charset=utf-8", response[:headers]["content-type"]
    assert_equal code, error_code(response)
  end

  def error_code(response)
    JSON.parse(response[:body]).fetch("error").fetch("code")
  end

  def request(server, path, method: "GET", headers: {}, body: nil)
    socket = TCPSocket.new("127.0.0.1", server[:port])
    host = headers.fetch("Host", "127.0.0.1:#{server[:port]}")
    lines = ["#{method} #{path} HTTP/1.1", "Host: #{host}", "Connection: close"]
    headers.each { |name, value| lines << "#{name}: #{value}" unless name == "Host" }
    lines << "Content-Length: #{body.bytesize}" if body
    begin
      socket.write(lines.join("\r\n") + "\r\n\r\n" + body.to_s)
    rescue Errno::EPIPE
      # A header-level rejection may close before the oversized body is sent.
    end

    head, response_body = socket.read.split("\r\n\r\n", 2)
    status_line, *header_lines = head.split("\r\n")
    parsed_headers = header_lines.to_h do |line|
      name, value = line.split(":", 2)
      [name.downcase, value.strip]
    end
    { status: Integer(status_line.split.fetch(1)), headers: parsed_headers, body: response_body.to_s }
  ensure
    socket&.close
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

  def stop_process(wait_thread)
    return unless wait_thread&.alive?
    Process.kill("KILL", wait_thread.pid)
    wait_thread.value
  end
end
