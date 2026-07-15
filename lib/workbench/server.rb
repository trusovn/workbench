module Workbench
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

    attr_reader :bind_address, :port

    def initialize(port: DEFAULT_PORT)
      unless WEBRICK_AVAILABLE
        raise ServerError, "WEBrick is required; install it with: gem install webrick"
      end

      @bind_address = DEFAULT_BIND_ADDRESS
      @port = port
    end

    def start
      http_server = build_http_server
      previous_interrupt = Signal.trap("INT") { http_server.shutdown }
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
        if request.path == "/health"
          response.status = 200
          response.body = "ok\n"
        else
          response.status = 404
          response.body = "not found\n"
        end
      end

      server
    end
  end
end
