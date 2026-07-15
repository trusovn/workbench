# frozen_string_literal: true

module Workbench
  Project = Struct.new(:id, :path, keyword_init: true)

  class ProjectDiscovery
    def initialize(root:)
      @repos_path = File.join(root, "repos")
    end

    def projects
      repos_real = File.realpath(@repos_path)

      Dir.children(@repos_path).sort.each_with_object([]) do |id, discovered|
        candidate = File.join(@repos_path, id)
        stat = File.lstat(candidate)
        next unless stat.directory? && !stat.symlink?

        candidate_real = File.realpath(candidate)
        next unless contained?(candidate_real, repos_real)

        final_stat = File.lstat(candidate)
        next unless final_stat.directory? && !final_stat.symlink?

        discovered << Project.new(id: id, path: candidate_real)
      rescue SystemCallError
        # A direct child may disappear or change type during a fresh scan.
        next
      end
    end

    def resolve(id)
      projects.find { |project| project.id == id }
    end

    private

    def contained?(path, root)
      path.start_with?(root + File::SEPARATOR)
    end
  end
end
