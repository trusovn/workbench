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

class ServerReadApiTest < Minitest::Test
  DIGEST = "sha256:#{'a' * 64}"

  def setup
    @workbench = Dir.mktmpdir("server-read-api-")
    FileUtils.mkdir_p([
      File.join(@workbench, "profiles"),
      File.join(@workbench, "repos", "alpha", ".agent"),
      File.join(@workbench, "repos", "zeta"),
    ])
    write_registry
    write_skill("example", "Example skill")
    write_profile
  end

  def teardown
    FileUtils.rm_rf(@workbench)
  end

  def test_catalog_is_deterministic_and_fresh
    with_server do |server|
      cookie = authenticate(server)
      first = get_json(server, "/api/v1/catalog", cookie)

      assert_equal 200, first[:status]
      assert_equal ["source"], first[:json].fetch("sources")
      assert_equal [{
        "source" => "source",
        "name" => "example",
        "description" => "Example skill",
        "enabled" => true,
        "diagnostics" => [],
      }], first[:json].fetch("skills")
      assert_equal [], first[:json].fetch("bundles")
      assert_equal [{
        "name" => "planning",
        "items" => [{ "source" => "source", "name" => "example" }],
        "bundle" => nil,
        "nested_names" => [],
        "enabled" => true,
        "diagnostics" => [],
      }], first[:json].fetch("groups")
      assert_equal [], first[:json].fetch("diagnostics")
      assert_match(/\Asha256:[0-9a-f]{64}\z/, first[:json].fetch("revision"))

      repeated = get_json(server, "/api/v1/catalog", cookie)
      assert_equal first[:json], repeated[:json]

      write_skill("second", "Second skill")
      refreshed = get_json(server, "/api/v1/catalog", cookie)
      assert_equal %w[example second], refreshed[:json].fetch("skills").map { |item| item.fetch("name") }
      refute_equal first[:json].fetch("revision"), refreshed[:json].fetch("revision")
    end
  end

  def test_projects_are_direct_contained_and_have_no_paths
    FileUtils.mkdir_p(File.join(@workbench, "repos", "alpha", "nested"))
    File.symlink(File.join(@workbench, "repos", "alpha"), File.join(@workbench, "repos", "linked"))

    with_server do |server|
      response = get_json(server, "/api/v1/projects", authenticate(server))

      assert_equal 200, response[:status]
      assert_equal [{ "id" => "alpha" }, { "id" => "zeta" }], response[:json].fetch("projects")
      refute_includes response[:body], @workbench
    end
  end

  def test_project_returns_saved_missing_and_lock_backed_state_without_writing
    project = File.join(@workbench, "repos", "alpha")
    File.write(File.join(project, ".agent", "skills.yaml"), <<~YAML)
      version: 1
      skills:
        - source: source
          name: example
        - source: source
          name: missing
      bundles: []
    YAML
    File.write(File.join(project, ".agent", "skills-lock.yaml"), <<~YAML)
      version: 1
      hash_algorithm: sha256
      manifest_version: 1
      entries:
        - kind: skill
          source: source
          name: example
          source_path: skills/example
          owned_paths:
            - .agents/skills/example
          source_digest: #{DIGEST}
          installed_digest: #{DIGEST}
    YAML
    before = filesystem_state(project)

    with_server do |server|
      response = get_json(server, "/api/v1/projects/alpha", authenticate(server))

      assert_equal 200, response[:status]
      assert_equal "alpha", response[:json].fetch("id")
      assert_equal [
        { "source" => "source", "name" => "example", "missing" => false },
        { "source" => "source", "name" => "missing", "missing" => true },
      ], response[:json].fetch("selections").fetch("skills")
      assert_equal [], response[:json].fetch("selections").fetch("bundles")
      assert_equal [{ "kind" => "skill", "source" => "source", "name" => "example" }],
        response[:json].fetch("installed")
      assert_equal [], response[:json].fetch("diagnostics")
      assert_equal false, response[:json].fetch("apply_blocked")
      assert_match(/\Asha256:[0-9a-f]{64}\z/, response[:json].fetch("catalog_revision"))
      assert_match(/\Asha256:[0-9a-f]{64}\z/, response[:json].fetch("revision"))
      assert_equal before, filesystem_state(project)
    end
  end

  def test_unknown_traversal_and_freshly_absent_projects_return_stable_404
    with_server do |server|
      cookie = authenticate(server)

      unknown = get_json(server, "/api/v1/projects/unknown", cookie)
      assert_error unknown, 404, "project_not_found"

      traversal = get_json(server, "/api/v1/projects/%2e%2e", cookie)
      assert_error traversal, 404, "project_not_found"

      assert_equal 200, get_json(server, "/api/v1/projects/alpha", cookie)[:status]
      FileUtils.rm_rf(File.join(@workbench, "repos", "alpha"))
      absent = get_json(server, "/api/v1/projects/alpha", cookie)
      assert_error absent, 404, "project_not_found"
    end
  end

  def test_invalid_project_inputs_are_returned_as_diagnostics
    File.write(File.join(@workbench, "repos", "alpha", ".agent", "skills.yaml"), <<~YAML)
      version: 2
      skills: []
      bundles: []
    YAML

    with_server do |server|
      response = get_json(server, "/api/v1/projects/alpha", authenticate(server))

      assert_equal 200, response[:status]
      assert_nil response[:json].fetch("selections")
      assert_equal true, response[:json].fetch("apply_blocked")
      diagnostic = response[:json].fetch("diagnostics").fetch(0)
      assert_equal "invalid_desired_state", diagnostic.fetch("code")
      assert_equal ".agent/skills.yaml", diagnostic.fetch("path")
      assert_equal true, diagnostic.fetch("blocks_apply")
    end
  end

  private

  def write_registry
    File.write(File.join(@workbench, "sources.yaml"), <<~YAML)
      sources:
        source:
          path: skill-sources/source
          kind: skill-collection
    YAML
  end

  def write_skill(name, description)
    directory = File.join(@workbench, "skill-sources", "source", "skills", name)
    FileUtils.mkdir_p(directory)
    File.write(File.join(directory, "SKILL.md"), <<~MARKDOWN)
      ---
      name: #{name}
      description: #{description}
      ---
      Instructions.
    MARKDOWN
  end

  def write_profile
    File.write(File.join(@workbench, "profiles", "planning.yaml"), <<~YAML)
      name: planning
      skills:
        - source: source
          include:
            - example
    YAML
  end

  def filesystem_state(root)
    paths = Dir.glob(File.join(root, "**", "*"), File::FNM_DOTMATCH).sort
      .reject { |path| [".", ".."].include?(File.basename(path)) }
    paths.to_h do |path|
      stat = File.lstat(path)
      value = stat.file? ? File.binread(path) : stat.ftype
      [path.delete_prefix(root), value]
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
    response = request(server, path, "Cookie" => cookie)
    response.merge(json: JSON.parse(response[:body]))
  end

  def assert_error(response, status, code)
    assert_equal status, response[:status]
    assert_equal "application/json; charset=utf-8", response[:headers]["content-type"]
    assert_equal code, response[:json].fetch("error").fetch("code")
  end

  def request(server, path, headers = {})
    socket = TCPSocket.new("127.0.0.1", server[:port])
    lines = ["GET #{path} HTTP/1.1", "Host: 127.0.0.1:#{server[:port]}", "Connection: close"]
    headers.each { |name, value| lines << "#{name}: #{value}" }
    socket.write(lines.join("\r\n") + "\r\n\r\n")

    head, body = socket.read.split("\r\n\r\n", 2)
    status_line, *header_lines = head.split("\r\n")
    parsed_headers = header_lines.to_h do |line|
      name, value = line.split(":", 2)
      [name.downcase, value.strip]
    end
    { status: Integer(status_line.split.fetch(1)), headers: parsed_headers, body: body.to_s }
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
        unless server[:wait_thread].alive?
          raise "server exited before listening: #{server[:stderr].read}"
        end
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
