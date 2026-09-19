# frozen_string_literal: true

require "fileutils"
require "tmpdir"

module GitStub
  def self.environment
    { "PATH" => "#{directory}:#{ENV.fetch('PATH')}" }
  end

  def self.directory
    @directory ||= begin
      path = Dir.mktmpdir("workbench-git-stub-")
      executable = File.join(path, "git")
      File.write(executable, <<~'RUBY')
        #!/usr/bin/env ruby
        arguments = ARGV.dup
        exit 1 unless arguments.shift == "-C"

        directory = arguments.shift
        case arguments
        when ["rev-parse", "--show-toplevel"]
          exit 1 unless File.directory?(File.join(directory, ".git"))

          puts File.realpath(directory)
        when ->(value) { value[0, 3] == ["check-ignore", "-q", "--"] && value[3].is_a?(String) }
          relative_path = arguments.last
          exit(relative_path.start_with?("repos/", "skill-sources/") ? 0 : 1)
        else
          exit 1
        end
      RUBY
      File.chmod(0o755, executable)
      at_exit { FileUtils.rm_rf(path) }
      path
    end
  end
end
