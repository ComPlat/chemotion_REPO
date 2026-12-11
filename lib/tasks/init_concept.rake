# frozen_string_literal: true

# Gives every publication made before versioning a concept. Run it once after turning
# REPO_VERSIONING on, then mint the concept DOIs with publications:mint_concept_dois.
#
# Usage:
#   REPO_VERSIONING=true bundle exec rake publications:init_concept
#
# It writes database rows only (concepts and their DOI rows); DataCite is not called. Each root
# publication is committed on its own, so a failure is logged and skipped, and re-running only
# picks up the publications that still have no concept. The log goes to log/init_concept_*.log.
namespace :publications do
  desc 'Create concepts for publications made before versioning (needs REPO_VERSIONING=true)'
  task init_concept: :environment do
    log_path = Repo::ConceptHandler.default_log_path
    puts "log: #{log_path}"
    summary = Repo::ConceptHandler.init_concept(log_path: log_path)
    puts "done: #{summary.map { |k, v| "#{k}=#{v}" }.join(' ')}"
    failed = summary[:roots_failed]
    abort "#{failed} root publication(s) failed, see the log; re-run to retry." if failed.positive?
  end
end
