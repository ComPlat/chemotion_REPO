# frozen_string_literal: true

require 'json'
require 'pathname'

module Chemotion
  # Derives the dependency versions of the VERSION file from their canonical sources
  # (Gemfile.lock, package.json/yarn.lock, .service-dependencies) and renders the file.
  #
  # VERSION has to stay flat, comment-free and `key: value`: it has two independent readers,
  # config/application.rb (real YAML) and Publication#read_version_file (a hand-rolled line
  # parser). The snake_case keys are an API contract - ui_api.rb emits them, UIFetcher.js
  # camelizes them and repo/chemrepo/AppInfo.js reads the camelCase names.
  class VersionSources
    class SourceError < StandardError; end

    VERSION_FILE = 'VERSION'
    GEMFILE = 'Gemfile'
    GEMFILE_LOCK = 'Gemfile.lock'
    PACKAGE_JSON = 'package.json'
    YARN_LOCK = 'yarn.lock'
    SERVICE_DEPENDENCIES = '.service-dependencies'

    SPECTRA_PACKAGE = '@complat/react-spectra-editor'
    GENERIC_UI_PACKAGE = 'chem-generic-ui'

    def initialize(root: nil)
      @root = Pathname.new((root || default_root).to_s)
    end

    def version_file_path
      @root.join(VERSION_FILE)
    end

    # @return [Hash{String=>String}] VERSION key => normalised, v-prefixed version
    def versions
      {
        'labimotion_version' => normalise(labimotion_version),
        'spectra_version' => normalise(npm_version(SPECTRA_PACKAGE)),
        'generic_ui_version' => normalise(npm_version(GENERIC_UI_PACKAGE)),
        'spectra_backend_version' => normalise(service_version('SPECTRA')),
        # 'converter_version' => normalise(service_version('CONVERTER')),
      }
    end

    # @return [String] the VERSION file with only its dependency keys rewritten
    def version_file_content
      render(read_source(VERSION_FILE))
    end

    # Rewrites only the dependency keys, preserving line 1, the existing key order and the
    # flat format. Keys that are not in the file yet are appended.
    def render(current_content)
      resolved = versions
      seen = []
      lines = current_content.each_line.map do |line|
        key = line.split(':', 2).first.to_s.strip
        next line.rstrip unless resolved.key?(key)

        seen << key
        "#{key}: #{resolved[key]}"
      end
      lines += (resolved.keys - seen).map { |key| "#{key}: #{resolved[key]}" }
      "#{lines.join("\n")}\n"
    end

    # @return [Hash{String=>Array(String, String)}] drifted key => [current, expected]
    def drift
      current = parse_version_file
      versions.reject { |key, expected| current[key] == expected }
              .each_with_object({}) { |(key, expected), acc| acc[key] = [current[key], expected] }
    end

    # Mirrors Publication#read_version_file - the flat, non-YAML reader of the same file.
    def parse_version_file
      read_source(VERSION_FILE).each_line.with_object({}) do |line, hash|
        key, value = line.strip.split(':', 2)
        hash[key.strip] = value.strip if key && value
      end
    end

    private

    # Sources are inconsistent (`SPECTRA=...@v1.4.0` vs `CONVERTER=...@1.8.0`); VERSION
    # always carries exactly one leading `v`.
    def normalise(version)
      "v#{version.strip.delete_prefix('v')}"
    end

    # Gemfile.lock is the source of truth: it holds the resolved version and survives the
    # Gemfile pin becoming a range. The specs section is indented by four spaces, which
    # keeps the two-space `labimotion (= 2.1.1)` DEPENDENCIES entry out of the match.
    def labimotion_version
      locked = optional_source(GEMFILE_LOCK)&.[](/^ {4}labimotion \((\d[^)]*)\)/, 1)
      return locked if locked

      read_source(GEMFILE)[/^\s*gem\s+['"]labimotion['"]\s*,\s*['"]v?(\d[^'"]*)['"]/, 1] ||
        raise(SourceError, "no labimotion version in #{GEMFILE_LOCK} or #{GEMFILE}")
    end

    def npm_version(name)
      spec = package_json_dependency(name)
      return spec if spec.match?(/\A\d/) # an exact pin needs no lockfile lookup

      yarn_lock_version(name, spec)
    end

    def package_json_dependency(name)
      package_json = JSON.parse(read_source(PACKAGE_JSON))
      spec = package_json.fetch('dependencies', {})[name] || package_json.fetch('devDependencies', {})[name]
      spec || raise(SourceError, "#{name} is not a dependency of #{PACKAGE_JSON}")
    end

    # Resolves a range (e.g. `^2.2.2`) through yarn.lock. It matches the entry whose
    # descriptor list contains exactly `name@spec`, so the direct dependency wins over
    # transitive entries of the same package - yarn.lock holds react-spectra-editor twice.
    def yarn_lock_version(name, spec)
      descriptor = "#{name}@#{spec}"
      lines = read_source(YARN_LOCK).lines
      header = lines.index { |line| entry_descriptors(line).include?(descriptor) }
      raise SourceError, "no #{descriptor} entry in #{YARN_LOCK}" if header.nil?

      block = lines[(header + 1)..].take_while { |line| line.start_with?(' ', "\t") }
      block.filter_map { |line| line[/^\s+version\s+"([^"]+)"/, 1] }.first ||
        raise(SourceError, "#{descriptor} has no resolved version in #{YARN_LOCK}")
    end

    # yarn.lock entry headers are unindented, optionally quoted, and may list several
    # comma-separated descriptors: `"@babel/core@^7.0.0, @babel/core@^7.1.0":`
    def entry_descriptors(line)
      header = line.rstrip
      return [] if header.empty? || header.start_with?(' ', "\t", '#') || !header.end_with?(':')

      header.chomp(':').split(',').map { |descriptor| descriptor.strip.delete('"') }
    end

    # Matches `^KEY=` exactly: .service-dependencies also holds a branch ref
    # (`KETCHER=...@main`) and a Docker `:tag` (`IMG_INDIGO=...:1.35.0-rc.2`).
    def service_version(key)
      line = read_source(SERVICE_DEPENDENCIES).each_line.find { |candidate| candidate.start_with?("#{key}=") }
      raise SourceError, "no #{key}= entry in #{SERVICE_DEPENDENCIES}" if line.nil?

      reference = line.strip.split('=', 2).last.to_s
      version = reference.split('@', 2)[1].to_s
      raise SourceError, "#{key} in #{SERVICE_DEPENDENCIES} has no @version: #{reference}" if version.empty?

      version
    end

    def read_source(name)
      path = @root.join(name)
      raise SourceError, "missing version source: #{path}" unless File.exist?(path)

      File.read(path)
    end

    def optional_source(name)
      path = @root.join(name)
      File.exist?(path) ? File.read(path) : nil
    end

    def default_root
      return Rails.root if defined?(Rails) && Rails.respond_to?(:root) && Rails.root

      Dir.pwd
    end
  end
end
