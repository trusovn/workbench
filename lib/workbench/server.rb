module Workbench
  require "digest"
  require "json"
  require "securerandom"
  require_relative "apply_orchestration"
  require_relative "catalog"
  require_relative "preview_model"
  require_relative "project_discovery"
  require_relative "project_snapshot"

  class ServerError < StandardError; end

  class PlanExpiredError < ServerError
    attr_reader :http_status, :code

    def initialize
      @http_status = 410
      @code = "plan_expired"
      super("Preview plan has expired")
    end
  end

  class PlanStore
    DEFAULT_TTL_SECONDS = 5 * 60
    Record = Struct.new(:session_id, :project_id, :preview, :expires_at, keyword_init: true)

    def initialize(ttl_seconds: DEFAULT_TTL_SECONDS, clock: nil, id_generator: nil)
      @ttl_seconds = ttl_seconds
      @clock = clock || -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
      @id_generator = id_generator || -> { SecureRandom.urlsafe_base64(32) }
      @records = {}
      @mutex = Mutex.new
    end

    def put(session_id:, project_id:, preview:)
      @mutex.synchronize do
        plan_id = @id_generator.call while !plan_id || @records.key?(plan_id)
        @records[plan_id] = Record.new(
          session_id: session_id,
          project_id: project_id,
          preview: preview,
          expires_at: @clock.call + @ttl_seconds,
        ).freeze
        plan_id
      end
    end

    def fetch(plan_id:, session_id:, project_id:)
      @mutex.synchronize do
        record = @records[plan_id]
        return nil unless record
        return nil unless record.session_id == session_id && record.project_id == project_id
        if @clock.call >= record.expires_at
          @records.delete(plan_id)
          raise PlanExpiredError
        end

        record.preview
      end
    end

    def consume(plan_id:, session_id:, project_id:)
      @mutex.synchronize do
        record = @records[plan_id]
        return nil unless record
        return nil unless record.session_id == session_id && record.project_id == project_id

        @records.delete(plan_id)
        raise PlanExpiredError if @clock.call >= record.expires_at

        record.preview
      end
    end
  end

  class ProjectMutationLocks
    def initialize
      @active = {}
      @mutex = Mutex.new
    end

    def try_synchronize(project_id)
      acquired = @mutex.synchronize do
        next false if @active.key?(project_id)

        @active[project_id] = true
      end
      return false unless acquired

      begin
        yield
      ensure
        @mutex.synchronize { @active.delete(project_id) }
      end
      true
    end
  end

  WEBRICK_AVAILABLE = begin
    require "webrick"
    true
  rescue LoadError
    false
  end

  class Server
    DEFAULT_BIND_ADDRESS = "127.0.0.1"
    DEFAULT_PORT = 7331
    MAX_REQUEST_BODY_BYTES = 1024 * 1024
    SESSION_COOKIE = "workbench_session"
    CONTENT_SECURITY_POLICY = [
      "default-src 'none'",
      "script-src 'self'",
      "style-src 'self'",
      "connect-src 'self'",
      "img-src 'self'",
      "base-uri 'none'",
      "form-action 'none'",
      "frame-ancestors 'none'"
    ].join("; ")
    STATIC_ASSETS = {
      "/" => ["index.html", "text/html; charset=utf-8"],
      "/index.html" => ["index.html", "text/html; charset=utf-8"],
      "/app.css" => ["app.css", "text/css; charset=utf-8"],
      "/app.js" => ["app.js", "text/javascript; charset=utf-8"]
    }.freeze

    attr_reader :bind_address, :port

    def initialize(port: DEFAULT_PORT, static_root: nil, root: nil)
      unless WEBRICK_AVAILABLE
        raise ServerError, "WEBrick is required; install it with: gem install webrick"
      end

      @bind_address = DEFAULT_BIND_ADDRESS
      @port = port
      @root = root || File.expand_path("../..", __dir__)
      @static_root = static_root || File.expand_path("../../web", __dir__)
      @startup_token = SecureRandom.urlsafe_base64(32)
      @session_token = SecureRandom.urlsafe_base64(32)
      @auth_mutex = Mutex.new
      @plan_store = PlanStore.new
      @project_mutation_locks = ProjectMutationLocks.new
    end

    def start
      http_server = build_http_server
      previous_interrupt = Signal.trap("INT") { http_server.shutdown }
      $stdout.puts "http://#{@bind_address}:#{@port}/auth?token=#{@startup_token}"
      $stdout.flush
      http_server.start
    rescue Errno::EADDRINUSE
      raise ServerError, "manager address #{@bind_address}:#{@port} is already in use"
    ensure
      Signal.trap("INT", previous_interrupt) if previous_interrupt
      http_server&.shutdown
    end

    private

    def build_http_server
      server = WEBrick::HTTPServer.new(
        BindAddress: @bind_address,
        Port: @port,
        Logger: WEBrick::Log.new($stderr, WEBrick::Log::WARN),
        AccessLog: []
      )

      server.mount_proc("/") do |request, response|
        set_security_headers(response)

        unless valid_host?(request)
          policy_error(response, 400, "invalid_host", "Host header is not allowed")
          next
        end

        if request.path == "/auth"
          exchange_token(request, response)
          next
        end

        unless authenticated?(request)
          response["Content-Type"] = "text/plain; charset=utf-8"
          response.status = 401
          response.body = "unauthorized\n"
          next
        end

        if mutating?(request)
          request_body = guard_mutation_request(request, response)
          next unless request_body
        end

        if request.request_method == "POST" && serve_mutation_api(request, response, request_body)
          next
        elsif request.request_method == "GET" && serve_read_api(request, response)
          next
        elsif request.path == "/health"
          response["Content-Type"] = "text/plain; charset=utf-8"
          response.status = 200
          response.body = "ok\n"
        elsif serve_static(request, response)
          next
        else
          policy_error(response, 404, "not_found", "Resource not found")
        end
      end

      server
    end

    def exchange_token(request, response)
      accepted = @auth_mutex.synchronize do
        next false unless @startup_token
        next false unless secure_compare(request.query["token"].to_s, @startup_token)

        @startup_token = nil
        true
      end

      unless accepted
        response["Content-Type"] = "text/plain; charset=utf-8"
        response.status = 401
        response.body = "unauthorized\n"
        return
      end

      response.status = 303
      response["Location"] = "/"
      response["Set-Cookie"] =
        "#{SESSION_COOKIE}=#{@session_token}; Path=/; HttpOnly; SameSite=Strict"
      response.body = ""
    end

    def set_security_headers(response)
      response["Referrer-Policy"] = "no-referrer"
      response["Cache-Control"] = "no-store"
      response["Content-Security-Policy"] = CONTENT_SECURITY_POLICY
    end

    def valid_host?(request)
      request["host"] == "#{@bind_address}:#{@port}"
    end

    def mutating?(request)
      !["GET", "HEAD"].include?(request.request_method)
    end

    def guard_mutation_request(request, response)
      unless request["origin"] == "http://#{@bind_address}:#{@port}"
        policy_error(response, 403, "invalid_origin", "Origin header is not allowed")
        return nil
      end

      media_type = request["content-type"].to_s.split(";", 2).first.strip.downcase
      unless media_type == "application/json"
        policy_error(response, 415, "invalid_content_type", "Content-Type must be application/json")
        return nil
      end

      content_length = Integer(request["content-length"].to_s, exception: false)
      if content_length && content_length > MAX_REQUEST_BODY_BYTES
        policy_error(response, 413, "request_body_too_large", "Request body is too large")
        return nil
      end

      body = +"".b
      request.body do |chunk|
        body << chunk
        break if body.bytesize > MAX_REQUEST_BODY_BYTES
      end
      if body.bytesize > MAX_REQUEST_BODY_BYTES
        policy_error(response, 413, "request_body_too_large", "Request body is too large")
        return nil
      end

      body
    end

    def serve_static(request, response)
      return false unless ["GET", "HEAD"].include?(request.request_method)

      asset = STATIC_ASSETS[request.path]
      return false unless asset

      filename, content_type = asset
      path = File.join(@static_root, filename)
      return false unless File.file?(path)

      response.status = 200
      response["Content-Type"] = content_type
      response.body = File.binread(path)
      true
    end

    def serve_read_api(request, response)
      case request.path
      when "/api/v1/catalog"
        render_json(response, catalog_payload(fresh_catalog))
      when "/api/v1/projects"
        projects = fresh_projects.map { |project| { "id" => project.id } }
        render_json(response, "projects" => projects)
      when %r{\A/api/v1/projects/([^/]+)\z}
        project = fresh_projects.find { |candidate| candidate.id == Regexp.last_match(1) }
        unless project
          policy_error(response, 404, "project_not_found", "Project not found")
          return true
        end

        catalog = fresh_catalog
        snapshot = Workbench.build_project_snapshot(project_root: project.path, catalog: catalog)
        render_json(response, project_payload(project, snapshot))
      else
        raw_path = request.unparsed_uri.to_s.split("?", 2).first
        return false unless raw_path.start_with?("/api/v1/projects/")

        policy_error(response, 404, "project_not_found", "Project not found")
      end
      true
    end

    def serve_mutation_api(request, response, request_body)
      match = %r{\A/api/v1/projects/([^/]+)/(preview|apply)\z}.match(request.path)
      unless match
        raw_path = request.unparsed_uri.to_s.split("?", 2).first
        return false unless raw_path.start_with?("/api/v1/projects/")

        policy_error(response, 404, "project_not_found", "Project not found")
        return true
      end

      project = fresh_projects.find { |candidate| candidate.id == match[1] }
      unless project
        policy_error(response, 404, "project_not_found", "Project not found")
        return true
      end

      if match[2] == "apply"
        serve_apply_api(project, response, request_body)
      else
        serve_preview_api(project, response, request_body)
      end
      true
    end

    def serve_preview_api(project, response, request_body)
      input = parse_preview_request(request_body)
      catalog = fresh_catalog
      preview = Workbench.preview_project(
        project_root: project.path,
        catalog: catalog,
        draft: input.fetch("draft"),
        expected_catalog_revision: input.fetch("catalog_revision"),
        expected_project_revision: input.fetch("project_revision"),
      )
      plan_id = @plan_store.put(
        session_id: @session_token,
        project_id: project.id,
        preview: preview,
      )
      render_json(response, preview_payload(preview, plan_id))
    rescue JSON::ParserError, DesiredStateError => error
      policy_error(response, 422, "invalid_preview", error.message)
    rescue PreviewInputError => error
      render_error(
        response,
        422,
        "invalid_preview",
        error.message,
        "diagnostics" => error.diagnostics.map { |diagnostic| snapshot_diagnostic_payload(diagnostic) },
      )
    rescue PreviewStaleError => error
      render_error(
        response,
        409,
        "stale_preview",
        error.message,
        "input" => error.input,
        "expected_revision" => error.expected_revision,
        "actual_revision" => error.actual_revision,
      )
    end

    def serve_apply_api(project, response, request_body)
      input = parse_apply_request(request_body)
      acquired = @project_mutation_locks.try_synchronize(project.id) do
        preview = @plan_store.consume(
          plan_id: input.fetch("plan_id"),
          session_id: @session_token,
          project_id: project.id,
        )
        unless preview
          policy_error(response, 404, "plan_not_found", "Preview plan not found")
          next
        end

        result = Workbench.apply_preview(
          project_root: project.path,
          catalog: fresh_catalog,
          preview: preview,
        )
        render_json(response, apply_payload(result))
      end
      policy_error(response, 423, "project_locked", "Apply is already active for this project") unless acquired
    rescue JSON::ParserError => error
      policy_error(response, 422, "invalid_apply", error.message)
    rescue PlanExpiredError => error
      policy_error(response, error.http_status, error.code, error.message)
    rescue PreviewInputError => error
      render_error(
        response,
        422,
        "invalid_apply",
        error.message,
        "diagnostics" => error.diagnostics.map { |diagnostic| snapshot_diagnostic_payload(diagnostic) },
      )
    rescue ApplyInputError, DesiredStateError => error
      policy_error(response, 422, "invalid_apply", error.message)
    rescue PreviewStaleError => error
      render_error(
        response,
        409,
        "stale_plan",
        error.message,
        "input" => error.input,
        "expected_revision" => error.expected_revision,
        "actual_revision" => error.actual_revision,
      )
    end

    def parse_preview_request(request_body)
      input = JSON.parse(request_body)
      unless input.is_a?(Hash) && input.keys.sort == %w[catalog_revision draft project_revision] &&
          input["draft"].is_a?(Hash) &&
          nonempty_string?(input["catalog_revision"]) && nonempty_string?(input["project_revision"])
        raise JSON::ParserError, "Preview request must contain draft, catalog_revision, and project_revision"
      end

      input
    end

    def parse_apply_request(request_body)
      input = JSON.parse(request_body)
      unless input.is_a?(Hash) && input.keys == ["plan_id"] && nonempty_string?(input["plan_id"])
        raise JSON::ParserError, "Apply request must contain only plan_id"
      end

      input
    end

    def nonempty_string?(value)
      value.is_a?(String) && !value.empty?
    end

    def preview_payload(preview, plan_id)
      {
        "plan_id" => plan_id,
        "yaml_diff" => {
          "before_yaml" => preview.yaml_diff.before_yaml,
          "after_yaml" => preview.yaml_diff.after_yaml,
        },
        "actions" => preview.actions.map { |action| preview_action_payload(action) },
        "warnings" => preview.warnings.map { |warning| preview_warning_payload(warning) },
        "catalog_revision" => preview.catalog_revision,
        "project_revision" => preview.project_revision,
      }
    end

    def apply_payload(result)
      {
        "status" => result.failure ? "failed" : "completed",
        "completed_actions" => result.completed_actions.map { |action| preview_action_payload(action) },
        "failure" => result.failure && apply_failure_payload(result.failure),
      }
    end

    def apply_failure_payload(failure)
      {
        "action" => preview_action_payload(failure.action),
        "stage" => failure.stage,
        "error_class" => failure.error_class,
        "message" => failure.message,
      }
    end

    def preview_action_payload(action)
      {
        "kind" => action.respond_to?(:materializer) ? "bundle" : "skill",
        "action" => action.action,
        "source" => action.source,
        "name" => action.name,
        "destination" => action.destination,
        "source_digest" => action.source_digest,
        "destination_digest" => action.destination_digest,
        "reason" => action.reason,
        "lock_change" => preview_lock_change(action),
      }
    end

    def preview_lock_change(action)
      return action.lock_change if action.respond_to?(:lock_change)
      return "remove" if action.action == "remove"
      return "none" if action.action == "unchanged"

      "upsert"
    end

    def preview_warning_payload(warning)
      {
        "code" => warning.code,
        "message" => warning.message,
        "source" => warning.source,
        "name" => warning.name,
      }
    end

    def fresh_catalog
      Workbench.build_catalog(root: @root, registry_path: File.join(@root, "sources.yaml"))
    end

    def fresh_projects
      ProjectDiscovery.new(root: @root).projects
    end

    def catalog_payload(catalog)
      {
        "sources" => catalog_sources(catalog),
        "skills" => catalog.skills.map { |skill| skill_payload(skill) },
        "bundles" => catalog.bundles.map { |bundle| bundle_payload(bundle) },
        "groups" => catalog.groups.map { |group| group_payload(group) },
        "diagnostics" => catalog.diagnostics.map { |diagnostic| catalog_diagnostic_payload(diagnostic) },
        "revision" => catalog.revision,
      }
    end

    def catalog_sources(catalog)
      entries = catalog.skills + catalog.bundles
      (entries.map(&:source) + catalog.diagnostics.map(&:source).compact).uniq.sort
    end

    def skill_payload(skill)
      {
        "source" => skill.source,
        "name" => skill.name,
        "description" => skill.description,
        "enabled" => skill.enabled,
        "diagnostics" => skill.diagnostics.map { |diagnostic| catalog_diagnostic_payload(diagnostic) },
      }
    end

    def bundle_payload(bundle)
      {
        "source" => bundle.source,
        "name" => bundle.name,
        "enabled" => bundle.enabled,
        "diagnostics" => bundle.diagnostics.map { |diagnostic| catalog_diagnostic_payload(diagnostic) },
      }
    end

    def group_payload(group)
      {
        "name" => group.name,
        "items" => group.items.map { |item| identity_payload(item) },
        "bundle" => group.bundle && identity_payload(group.bundle),
        "nested_names" => group.nested_names,
        "enabled" => group.enabled,
        "diagnostics" => group.diagnostics.map { |diagnostic| catalog_diagnostic_payload(diagnostic) },
      }
    end

    def catalog_diagnostic_payload(diagnostic)
      {
        "code" => diagnostic.code,
        "message" => diagnostic.message,
        "path" => relative_diagnostic_path(diagnostic.path),
        "severity" => diagnostic.severity,
        "source" => diagnostic.source,
        "item" => diagnostic.item,
      }
    end

    def project_payload(project, snapshot)
      {
        "id" => project.id,
        "selections" => selections_payload(snapshot.desired_state),
        "installed" => installed_payload(snapshot.lock_state),
        "diagnostics" => snapshot.diagnostics.map { |diagnostic| snapshot_diagnostic_payload(diagnostic) },
        "apply_blocked" => snapshot.apply_blocked,
        "catalog_revision" => snapshot.catalog_revision,
        "revision" => snapshot.revision,
      }
    end

    def selections_payload(desired_state)
      return nil unless desired_state

      {
        "skills" => desired_state.skills.map { |item| selection_payload(item) },
        "bundles" => desired_state.bundles.map { |item| selection_payload(item) },
      }
    end

    def selection_payload(item)
      identity_payload(item).merge("missing" => item.missing)
    end

    def installed_payload(lock_state)
      return [] unless lock_state

      lock_state.entries.map do |entry|
        { "kind" => entry.kind, "source" => entry.source, "name" => entry.name }
      end
    end

    def identity_payload(item)
      { "source" => item.source, "name" => item.name }
    end

    def snapshot_diagnostic_payload(diagnostic)
      {
        "code" => diagnostic.code,
        "message" => diagnostic.message,
        "path" => diagnostic.path,
        "severity" => diagnostic.severity,
        "blocks_apply" => diagnostic.blocks_apply,
      }
    end

    def relative_diagnostic_path(path)
      return nil unless path

      root = File.expand_path(@root)
      expanded = File.expand_path(path)
      return "." if expanded == root
      return expanded.delete_prefix(root + File::SEPARATOR) if expanded.start_with?(root + File::SEPARATOR)

      expanded
    end

    def render_json(response, payload)
      response.status = 200
      response["Content-Type"] = "application/json; charset=utf-8"
      response.body = JSON.generate(payload)
    end

    def policy_error(response, status, code, message)
      render_error(response, status, code, message)
    end

    def render_error(response, status, code, message, details = {})
      response.status = status
      response["Content-Type"] = "application/json; charset=utf-8"
      response.body = JSON.generate("error" => { "code" => code, "message" => message }.merge(details))
    end

    def authenticated?(request)
      cookie = request.cookies.find { |candidate| candidate.name == SESSION_COOKIE }
      cookie && secure_compare(cookie.value, @session_token)
    end

    def secure_compare(left, right)
      left_digest = Digest::SHA256.digest(left)
      right_digest = Digest::SHA256.digest(right)
      difference = 0
      left_digest.bytes.zip(right_digest.bytes) do |left_byte, right_byte|
        difference |= left_byte ^ right_byte
      end
      difference.zero?
    end
  end
end
