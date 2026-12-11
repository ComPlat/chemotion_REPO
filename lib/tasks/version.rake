# frozen_string_literal: true

# Keeps the dependency keys of VERSION honest. `version:update` regenerates them from their
# real sources, `version:check` is the CI drift gate. Neither needs the Rails environment:
# the Rakefile already loads config/application.rb, so Rails.root is available.
require_relative '../chemotion/version_sources'

# rubocop:disable Rails/RakeEnvironment -- these tasks only read files; booting the app would
# make the CI drift gate depend on initializers and a database it has no use for.
namespace :version do
  desc 'Regenerate the dependency versions in VERSION from their real sources'
  task :update do
    sources = Chemotion::VersionSources.new
    updated = sources.version_file_content

    if File.read(sources.version_file_path) == updated
      puts '[version:update] VERSION is already up to date'
    else
      File.write(sources.version_file_path, updated)
      puts "[version:update] rewrote #{sources.version_file_path}"
      sources.versions.each { |key, value| puts "  #{key}: #{value}" }
    end
  end

  desc 'Fail if VERSION drifted from its dependency sources'
  task :check do
    sources = Chemotion::VersionSources.new

    if File.read(sources.version_file_path) == sources.version_file_content
      puts '[version:check] VERSION matches its dependency sources'
    else
      sources.drift.each do |key, (current, expected)|
        warn "[version:check] #{key}: #{current || '(missing)'} -> #{expected}"
      end
      warn '[version:check] VERSION is out of date. Run `bundle exec rake version:update` and commit the result.'
      exit 1
    end
  end
end
# rubocop:enable Rails/RakeEnvironment
