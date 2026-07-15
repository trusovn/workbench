module Workbench
  require "digest"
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
    SESSION_COOKIE = "workbench_session"

    attr_reader :bind_address, :port

    def initialize(port: DEFAULT_PORT)
      unless WEBRICK_AVAILABLE
        raise ServerError, "WEBrick is required; install it with: gem install webrick"
      end

      @bind_address = DEFAULT_BIND_ADDRESS
      @port = port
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
        response["Content-Type"] = "text/plain; charset=utf-8"
        if request.path == "/auth"
          exchange_token(request, response)
        elsif !authenticated?(request)
          response.status = 401
          response.body = "unauthorized\n"
        elsif request.path == "/health"
          response.status = 200
          response.body = "ok\n"
        else
          response.status = 404
          response.body = "not found\n"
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
