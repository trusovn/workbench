require "minitest/autorun"
require "open3"
require "rbconfig"
require "socket"
require "timeout"
require "uri"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
RUBY = RbConfig.ruby unless defined?(RUBY)

class ServerStaticAssetsTest < Minitest::Test
  def test_authenticated_ui_shell_is_served_from_the_default_web_root
    with_server do |server|
      cookie = authenticate(server)

      index = request(server, "/", cookie)
      assert_equal 200, index[:status]
      assert_equal "text/html; charset=utf-8", index[:headers]["content-type"]
      assert_includes index[:body], 'id="project-select"'
      assert_includes index[:body], 'id="refresh-button"'
      assert_includes index[:body], 'id="status"'
      assert_includes index[:body], "aria-live="
      assert_includes index[:body], 'id="preview-results"'
      assert_includes index[:body], 'id="preview-actions"'
      assert_includes index[:body], 'id="apply-results"'
      assert_includes index[:body], 'id="completed-actions"'
      assert_includes index[:body], 'data-focus-key="apply-results"'
      assert_match(/id="preview-button"[^>]*disabled/, index[:body])
      assert_match(/id="apply-button"[^>]*disabled/, index[:body])

      stylesheet = request(server, "/app.css", cookie)
      assert_equal 200, stylesheet[:status]
      assert_equal "text/css; charset=utf-8", stylesheet[:headers]["content-type"]
      refute_empty stylesheet[:body]

      javascript = request(server, "/app.js", cookie)
      assert_equal 200, javascript[:status]
      assert_equal "text/javascript; charset=utf-8", javascript[:headers]["content-type"]
      assert_includes javascript[:body], '"/api/v1/catalog"'
      assert_includes javascript[:body], '"/api/v1/projects"'
      assert_includes javascript[:body], '/preview`'
      assert_includes javascript[:body], 'method: "POST"'
      assert_includes javascript[:body], "catalog_revision: state.catalog.revision"
      assert_includes javascript[:body], "project_revision: state.project.revision"
      assert_includes javascript[:body], "({ source: item.source, name: item.name })"
      assert_includes javascript[:body], '/apply`'
      assert_includes javascript[:body], "{ plan_id: planId }"
      assert_includes javascript[:body], "state.applyPending = true"
      assert_includes javascript[:body], "state.applyPending = false"
      assert_includes javascript[:body], "case \"stale_plan\""
      assert_includes javascript[:body], "case \"plan_expired\""
      assert_includes javascript[:body], "case \"invalid_apply\""
      assert_includes javascript[:body], "case \"project_locked\""
      assert_includes javascript[:body], "refreshAfterApply"
      assert_includes javascript[:body], ".textContent"
      refute_includes javascript[:body], ".innerHTML"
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

  def authenticate(server)
    url = Timeout.timeout(3) { server[:stdout].gets }
    response = request(server, URI(url).request_uri)
    assert_equal 303, response[:status]
    response[:headers].fetch("set-cookie").split(";", 2).first
  end

  def request(server, path, cookie = nil)
    socket = TCPSocket.new("127.0.0.1", server[:port])
    lines = ["GET #{path} HTTP/1.1", "Host: 127.0.0.1:#{server[:port]}", "Connection: close"]
    lines << "Cookie: #{cookie}" if cookie
    socket.write(lines.join("\r\n") + "\r\n\r\n")

    head, body = socket.read.split("\r\n\r\n", 2)
    status_line, *header_lines = head.split("\r\n")
    headers = header_lines.to_h do |line|
      name, value = line.split(":", 2)
      [name.downcase, value.strip]
    end
    { status: Integer(status_line.split.fetch(1)), headers: headers, body: body.to_s }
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
