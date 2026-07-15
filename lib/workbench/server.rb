module Workbench
  require "digest"
  require "json"
  require "securerandom"

  class ServerError < StandardError; end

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

    def initialize(port: DEFAULT_PORT, static_root: nil)
      unless WEBRICK_AVAILABLE
        raise ServerError, "WEBrick is required; install it with: gem install webrick"
      end

      @bind_address = DEFAULT_BIND_ADDRESS
      @port = port
      @static_root = static_root || File.expand_path("../../web", __dir__)
      @startup_token = SecureRandom.urlsafe_base64(32)
      @session_token = SecureRandom.urlsafe_base64(32)
      @auth_mutex = Mutex.new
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

        if request.path == "/health"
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

    def policy_error(response, status, code, message)
      response.status = status
      response["Content-Type"] = "application/json; charset=utf-8"
      response.body = JSON.generate("error" => { "code" => code, "message" => message })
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
