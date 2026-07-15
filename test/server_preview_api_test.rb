require "fileutils"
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
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/server"

class ServerPreviewApiTest < Minitest::Test
  def setup
    @workbench = Dir.mktmpdir("server-preview-api-")
    FileUtils.mkdir_p([
      File.join(@workbench, "profiles"),
      File.join(@workbench, "repos", "alpha", ".agent"),
    ])
    File.write(File.join(@workbench, "sources.yaml"), <<~YAML)
      sources:
        source:
          path: skill-sources/source
          kind: skill-collection
    YAML
    write_skill("example", "canonical example\n")
  end

  def teardown
    FileUtils.rm_rf(@workbench)
  end

  def test_preview_returns_exact_read_only_domain_output_and_opaque_plan
    project = File.join(@workbench, "repos", "alpha")
    before = filesystem_state(project)

    with_server do |server|
      cookie = authenticate(server)
      current = get_json(server, "/api/v1/projects/alpha", cookie).fetch(:json)
      response = post_preview(server, cookie, preview_request(current))

      assert_equal 200, response[:status]
      assert_match(/\A[A-Za-z0-9_-]{43}\z/, response[:json].fetch("plan_id"))
      assert_equal({
        "before_yaml" => "---\nversion: 1\nskills: []\nbundles: []\n",
        "after_yaml" => <<~YAML,
          ---
          version: 1
          skills:
          - source: source
            name: example
          bundles: []
        YAML
      }, response[:json].fetch("yaml_diff"))
      assert_equal [{
        "kind" => "skill",
        "action" => "add",
        "source" => "source",
        "name" => "example",
        "destination" => ".agents/skills/example",
        "source_digest" => response[:json].dig("actions", 0, "source_digest"),
        "destination_digest" => nil,
        "reason" => "destination_absent",
        "lock_change" => "upsert",
      }], response[:json].fetch("actions")
      assert_match(/\Asha256:[0-9a-f]{64}\z/, response[:json].dig("actions", 0, "source_digest"))
      assert_equal [], response[:json].fetch("warnings")
      assert_equal current.fetch("catalog_revision"), response[:json].fetch("catalog_revision")
      assert_match(/\Asha256:[0-9a-f]{64}\z/, response[:json].fetch("project_revision"))
      refute_equal current.fetch("revision"), response[:json].fetch("project_revision")
      refute_includes response[:body], @workbench
    end

    assert_equal before, filesystem_state(project)
  end

  def test_preview_requires_guard_and_a_complete_strict_request
    with_server do |server|
      cookie = authenticate(server)
      current = get_json(server, "/api/v1/projects/alpha", cookie).fetch(:json)

      unguarded = request(
        server,
        "/api/v1/projects/alpha/preview",
        method: "POST",
        headers: { "Cookie" => cookie, "Content-Type" => "application/json" },
        body: JSON.generate(preview_request(current)),
      )
      assert_error unguarded, 403, "invalid_origin"

      malformed = post_json(server, cookie, "/api/v1/projects/alpha/preview", "{")
      assert_error malformed, 422, "invalid_preview"

      missing_revision = preview_request(current).tap { |body| body.delete("project_revision") }
      assert_error post_preview(server, cookie, missing_revision), 422, "invalid_preview"

      incomplete_draft = preview_request(current).merge("draft" => { "skills" => [], "bundles" => [] })
      assert_error post_preview(server, cookie, incomplete_draft), 422, "invalid_preview"

      extra_key = preview_request(current).merge("apply" => true)
      assert_error post_preview(server, cookie, extra_key), 422, "invalid_preview"
    end
  end

  def test_stale_catalog_and_project_revisions_return_conflict_without_a_plan
    with_server do |server|
      cookie = authenticate(server)
      current = get_json(server, "/api/v1/projects/alpha", cookie).fetch(:json)

      stale_catalog = preview_request(current).merge("catalog_revision" => "sha256:stale")
      response = post_preview(server, cookie, stale_catalog)
      assert_error response, 409, "stale_preview"
      assert_equal "catalog", response[:json].fetch("error").fetch("input")
      refute response[:json].key?("plan_id")

      stale_project = preview_request(current).merge("project_revision" => "sha256:stale")
      response = post_preview(server, cookie, stale_project)
      assert_error response, 409, "stale_preview"
      assert_equal "project", response[:json].fetch("error").fetch("input")
      refute response[:json].key?("plan_id")
    end
  end

  def test_missing_known_skill_is_returned_as_a_warning_without_an_action
    with_server do |server|
      cookie = authenticate(server)
      current = get_json(server, "/api/v1/projects/alpha", cookie).fetch(:json)
      input = preview_request(current)
      input.fetch("draft")["skills"] = [{ "source" => "source", "name" => "missing" }]

      response = post_preview(server, cookie, input)

      assert_equal 200, response[:status]
      assert_empty response[:json].fetch("actions")
      assert_equal [{
        "code" => "missing_skill",
        "message" => "source/missing is missing from the canonical catalog and cannot be installed",
        "source" => "source",
        "name" => "missing",
      }], response[:json].fetch("warnings")
    end
  end

  def test_invalid_draft_and_unknown_project_return_stable_errors
    with_server do |server|
      cookie = authenticate(server)
      current = get_json(server, "/api/v1/projects/alpha", cookie).fetch(:json)
      invalid = preview_request(current)
      invalid.fetch("draft").fetch("skills") << { "source" => "unknown", "name" => "example" }

      assert_error post_preview(server, cookie, invalid), 422, "invalid_preview"
      assert_error post_json(
        server,
        cookie,
        "/api/v1/projects/unknown/preview",
        JSON.generate(preview_request(current)),
      ), 404, "project_not_found"
      assert_error post_json(
        server,
        cookie,
        "/api/v1/projects/%2e%2e/preview",
        JSON.generate(preview_request(current)),
      ), 404, "project_not_found"
    end
  end

  def test_plan_store_binds_records_and_reports_expiry_as_410
    now = 100.0
    ids = ["a" * 43, "b" * 43]
    store = Workbench::PlanStore.new(
      ttl_seconds: 10,
      clock: -> { now },
      id_generator: -> { ids.shift },
    )
    preview = Object.new
    plan_id = store.put(session_id: "session-a", project_id: "alpha", preview: preview)

    assert_equal preview, store.fetch(plan_id: plan_id, session_id: "session-a", project_id: "alpha")
    assert_nil store.fetch(plan_id: plan_id, session_id: "session-b", project_id: "alpha")
    assert_nil store.fetch(plan_id: plan_id, session_id: "session-a", project_id: "beta")
    assert_nil store.fetch(plan_id: "unknown", session_id: "session-a", project_id: "alpha")

    now = 110.0
    error = assert_raises(Workbench::PlanExpiredError) do
      store.fetch(plan_id: plan_id, session_id: "session-a", project_id: "alpha")
    end
    assert_equal 410, error.http_status
    assert_equal "plan_expired", error.code

    restarted_store = Workbench::PlanStore.new
    assert_nil restarted_store.fetch(plan_id: plan_id, session_id: "session-a", project_id: "alpha")
  end

  private

  def write_skill(name, content)
    directory = File.join(@workbench, "skill-sources", "source", "skills", name)
    FileUtils.mkdir_p(directory)
    File.write(File.join(directory, "SKILL.md"), <<~MARKDOWN)
      ---
      name: #{name}
      description: Example skill
      ---
      #{content}
    MARKDOWN
  end

  def preview_request(current)
    {
      "draft" => {
        "version" => 1,
        "skills" => [{ "source" => "source", "name" => "example" }],
        "bundles" => [],
      },
      "catalog_revision" => current.fetch("catalog_revision"),
      "project_revision" => current.fetch("revision"),
    }
  end

  def filesystem_state(root)
    Dir.glob(File.join(root, "**", "*"), File::FNM_DOTMATCH).sort.each_with_object([]) do |path, result|
      next if [".", ".."].include?(File.basename(path))

      stat = File.lstat(path)
      result << [path.delete_prefix(root), stat.file? ? File.binread(path) : stat.ftype]
    end
  end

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
      Workbench::Server.new(port: Integer(ARGV.fetch(0)), root: ARGV.fetch(1)).start
    RUBY
    stdin, stdout, stderr, wait_thread = Open3.popen3(
      RUBY, "-Ilib", "-e", script, port.to_s, @workbench, chdir: ROOT
    )
    { stdin: stdin, stdout: stdout, stderr: stderr, wait_thread: wait_thread, port: port }
  end

  def authenticate(server)
    url = Timeout.timeout(3) { server[:stdout].gets }
    response = request(server, URI(url).request_uri)
    assert_equal 303, response[:status]
    response[:headers].fetch("set-cookie").split(";", 2).first
  end

  def get_json(server, path, cookie)
    response = request(server, path, headers: { "Cookie" => cookie })
    response.merge(json: JSON.parse(response[:body]))
  end

  def post_preview(server, cookie, body)
    post_json(server, cookie, "/api/v1/projects/alpha/preview", JSON.generate(body))
  end

  def post_json(server, cookie, path, body)
    response = request(
      server,
      path,
      method: "POST",
      headers: {
        "Cookie" => cookie,
        "Origin" => "http://127.0.0.1:#{server[:port]}",
        "Content-Type" => "application/json",
      },
      body: body,
    )
    response.merge(json: JSON.parse(response[:body]))
  end

  def assert_error(response, status, code)
    assert_equal status, response[:status]
    assert_equal "application/json; charset=utf-8", response[:headers]["content-type"]
    json = response[:json] || JSON.parse(response[:body])
    assert_equal code, json.fetch("error").fetch("code")
  end

  def request(server, path, method: "GET", headers: {}, body: nil)
    socket = TCPSocket.new("127.0.0.1", server[:port])
    lines = ["#{method} #{path} HTTP/1.1", "Host: 127.0.0.1:#{server[:port]}", "Connection: close"]
    headers.each { |name, value| lines << "#{name}: #{value}" }
    lines << "Content-Length: #{body.bytesize}" if body
    socket.write(lines.join("\r\n") + "\r\n\r\n" + body.to_s)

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
        raise "server exited before listening: #{server[:stderr].read}" unless server[:wait_thread].alive?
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
