# frozen_string_literal: true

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

class ServerApplyApiTest < Minitest::Test
  def setup
    @workbench = Dir.mktmpdir("server-apply-api-")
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
    write_skill("alpha", "canonical alpha\n")
    write_skill("beta", "canonical beta\n")
  end

  def teardown
    FileUtils.rm_rf(@workbench)
  end

  def test_apply_runs_synchronously_returns_completed_actions_and_consumes_the_plan
    with_server do |server|
      cookie = authenticate(server)
      plan_id = preview(server, cookie, %w[alpha]).fetch("plan_id")

      response = post_apply(server, cookie, plan_id)

      assert_equal 200, response[:status]
      assert_equal "completed", response[:json].fetch("status")
      assert_nil response[:json].fetch("failure")
      assert_equal [["alpha", "add"]], response[:json].fetch("completed_actions").map { |item| [item["name"], item["action"]] }
      assert_equal "canonical alpha\n", File.read(File.join(project_root, ".agents", "skills", "alpha", "SKILL.md")).lines.last
      assert_includes File.read(File.join(project_root, ".agent", "skills.yaml")), "name: alpha"
      assert_includes File.read(File.join(project_root, ".agent", "skills-lock.yaml")), "name: alpha"

      assert_error post_apply(server, cookie, plan_id), 404, "plan_not_found"
    end
  end

  def test_apply_recomputes_every_input_and_rejects_changes_without_writing
    scenarios = {
      "catalog/source" => lambda { File.write(skill_file("alpha"), skill_contents("alpha", "changed source\n")) },
      "saved selection" => lambda do
        File.write(File.join(project_root, ".agent", "skills.yaml"), "---\nversion: 1\nskills:\n- source: source\n  name: beta\nbundles: []\n")
      end,
      "lock" => lambda { File.write(File.join(project_root, ".agent", "skills-lock.yaml"), "invalid lock\n") },
      "destination" => lambda do
        FileUtils.mkdir_p(File.join(project_root, ".agents", "skills", "alpha"))
        File.write(File.join(project_root, ".agents", "skills", "alpha", "local"), "changed\n")
      end,
    }

    scenarios.each do |label, mutate|
      reset_project
      File.write(skill_file("alpha"), skill_contents("alpha", "canonical alpha\n"))
      with_server do |server|
        cookie = authenticate(server)
        plan_id = preview(server, cookie, %w[alpha]).fetch("plan_id")
        mutate.call
        state_after_external_change = filesystem_state(project_root)

        response = post_apply(server, cookie, plan_id)

        assert_equal 409, response[:status], label
        assert_equal "stale_plan", response[:json].fetch("error").fetch("code"), label
        assert_equal state_after_external_change, filesystem_state(project_root), label
        assert_error post_apply(server, cookie, plan_id), 404, "plan_not_found"
      end
    end
  end

  def test_apply_request_is_strict_and_expired_or_unknown_plans_have_stable_errors
    with_server(plan_ttl: 0) do |server|
      cookie = authenticate(server)
      plan_id = preview(server, cookie, %w[alpha]).fetch("plan_id")
      assert_error post_apply(server, cookie, plan_id), 410, "plan_expired"
    end

    with_server do |server|
      cookie = authenticate(server)
      assert_error post_json(server, cookie, "/api/v1/projects/alpha/apply", "{"), 422, "invalid_apply"
      assert_error post_json(server, cookie, "/api/v1/projects/alpha/apply", JSON.generate("plan_id" => "missing", "extra" => true)), 422, "invalid_apply"
      assert_error post_apply(server, cookie, "unknown"), 404, "plan_not_found"
      assert_error post_json(server, cookie, "/api/v1/projects/unknown/apply", JSON.generate("plan_id" => "unknown")), 404, "project_not_found"
    end
  end

  def test_partial_failure_returns_honest_completed_actions_and_first_failure
    injection = <<~RUBY
      class Workbench::OrdinaryInstall
        alias_method :install_without_task_27_failure, :install
        def install(action)
          raise Workbench::OrdinaryInstallError, "injected beta failure" if action.name == "beta"
          install_without_task_27_failure(action)
        end
      end
    RUBY
    with_server(injection: injection) do |server|
      cookie = authenticate(server)
      plan_id = preview(server, cookie, %w[alpha beta]).fetch("plan_id")

      response = post_apply(server, cookie, plan_id)

      assert_equal 200, response[:status]
      assert_equal "failed", response[:json].fetch("status")
      assert_equal ["alpha"], response[:json].fetch("completed_actions").map { |item| item.fetch("name") }
      assert_equal "beta", response[:json].dig("failure", "action", "name")
      assert_equal "materialize", response[:json].dig("failure", "stage")
      assert_equal "Workbench::OrdinaryInstallError", response[:json].dig("failure", "error_class")
      assert_match "injected beta failure", response[:json].dig("failure", "message")
      assert File.exist?(File.join(project_root, ".agents", "skills", "alpha"))
      refute File.exist?(File.join(project_root, ".agents", "skills", "beta"))
      assert_includes File.read(File.join(project_root, ".agent", "skills.yaml")), "name: beta"
    end
  end

  def test_concurrent_apply_returns_locked_without_consuming_the_rejected_plan
    hold = File.join(@workbench, "hold-apply")
    entered = File.join(@workbench, "apply-entered")
    File.write(hold, "hold")
    injection = <<~RUBY
      module Workbench
        class << self
          alias_method :apply_preview_without_task_27_hold, :apply_preview
          def apply_preview(**arguments)
            unless @task_27_held_once
              @task_27_held_once = true
              File.write(#{entered.dump}, "entered")
              sleep 0.01 while File.exist?(#{hold.dump})
            end
            apply_preview_without_task_27_hold(**arguments)
          end
        end
      end
    RUBY

    with_server(injection: injection) do |server|
      cookie = authenticate(server)
      first_plan = preview(server, cookie, %w[alpha]).fetch("plan_id")
      second_plan = preview(server, cookie, %w[beta]).fetch("plan_id")
      first_response = nil
      thread = Thread.new { first_response = post_apply(server, cookie, first_plan) }
      Timeout.timeout(3) { sleep 0.01 until File.exist?(entered) }

      assert_error post_apply(server, cookie, second_plan), 423, "project_locked"

      FileUtils.rm_f(hold)
      thread.join
      assert_equal "completed", first_response[:json].fetch("status")
      assert_error post_apply(server, cookie, second_plan), 409, "stale_plan"
    ensure
      FileUtils.rm_f(hold)
      thread&.join
    end
  end

  def test_plan_store_consumes_only_matching_live_records
    now = 100.0
    store = Workbench::PlanStore.new(ttl_seconds: 10, clock: -> { now }, id_generator: -> { "p" * 43 })
    preview = Object.new
    plan_id = store.put(session_id: "session-a", project_id: "alpha", preview: preview)

    assert_nil store.consume(plan_id: plan_id, session_id: "session-b", project_id: "alpha")
    assert_nil store.consume(plan_id: plan_id, session_id: "session-a", project_id: "beta")
    assert_equal preview, store.consume(plan_id: plan_id, session_id: "session-a", project_id: "alpha")
    assert_nil store.consume(plan_id: plan_id, session_id: "session-a", project_id: "alpha")
  end

  private

  def project_root
    File.join(@workbench, "repos", "alpha")
  end

  def write_skill(name, body)
    FileUtils.mkdir_p(File.dirname(skill_file(name)))
    File.write(skill_file(name), skill_contents(name, body))
  end

  def skill_file(name)
    File.join(@workbench, "skill-sources", "source", "skills", name, "SKILL.md")
  end

  def skill_contents(name, body)
    "---\nname: #{name}\ndescription: Example skill\n---\n#{body}"
  end

  def reset_project
    FileUtils.rm_rf(project_root)
    FileUtils.mkdir_p(File.join(project_root, ".agent"))
  end

  def preview(server, cookie, names)
    current = get_json(server, "/api/v1/projects/alpha", cookie).fetch(:json)
    request = {
      "draft" => {
        "version" => 1,
        "skills" => names.map { |name| { "source" => "source", "name" => name } },
        "bundles" => [],
      },
      "catalog_revision" => current.fetch("catalog_revision"),
      "project_revision" => current.fetch("revision"),
    }
    post_json(server, cookie, "/api/v1/projects/alpha/preview", JSON.generate(request)).fetch(:json)
  end

  def post_apply(server, cookie, plan_id)
    post_json(server, cookie, "/api/v1/projects/alpha/apply", JSON.generate("plan_id" => plan_id))
  end

  def filesystem_state(root)
    Dir.glob(File.join(root, "**", "*"), File::FNM_DOTMATCH).sort.each_with_object([]) do |path, result|
      next if [".", ".."].include?(File.basename(path))
      stat = File.lstat(path)
      result << [path.delete_prefix(root), stat.file? ? File.binread(path) : stat.ftype]
    end
  end

  def with_server(plan_ttl: nil, injection: "")
    server = spawn_server(plan_ttl: plan_ttl, injection: injection)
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

  def spawn_server(plan_ttl:, injection:)
    port = available_port
    plan_store = plan_ttl.nil? ? "" : "server.instance_variable_set(:@plan_store, Workbench::PlanStore.new(ttl_seconds: #{plan_ttl}))"
    script = <<~RUBY
      require "./lib/workbench/server"
      #{injection}
      server = Workbench::Server.new(port: Integer(ARGV.fetch(0)), root: ARGV.fetch(1))
      #{plan_store}
      server.start
    RUBY
    stdin, stdout, stderr, wait_thread = Open3.popen3(RUBY, "-Ilib", "-e", script, port.to_s, @workbench, chdir: ROOT)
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

  def post_json(server, cookie, path, body)
    response = request(server, path, method: "POST", headers: {
      "Cookie" => cookie,
      "Origin" => "http://127.0.0.1:#{server[:port]}",
      "Content-Type" => "application/json",
    }, body: body)
    response.merge(json: JSON.parse(response[:body]))
  end

  def assert_error(response, status, code)
    assert_equal status, response[:status]
    assert_equal code, response[:json].fetch("error").fetch("code")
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
