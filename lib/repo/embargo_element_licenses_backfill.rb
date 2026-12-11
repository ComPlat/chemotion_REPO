# frozen_string_literal: true

module Repo
  # Stores taggable_data['element_licenses'] on embargo bundles that have not been
  # refreshed since it was added, so the Info. and DOIs modal can list each submission's
  # label and licence. Only that key is written (Publication#backfill_embargo_element_licenses!):
  # a released bundle's authors, DataCite XML and JSON-LD stay as they were released.
  class EmbargoElementLicensesBackfill
    def initialize(publication_id: nil, dry_run: true, out: $stdout)
      @publication_id = publication_id
      @dry_run = dry_run
      @out = out
    end

    # Returns the ids of the bundles that failed.
    def run
      failed = []
      scope.find_each do |pub|
        report(pub, @dry_run ? nil : pub.backfill_embargo_element_licenses!)
      rescue StandardError => e
        failed << pub.id
        @out.puts "#{pub.id}: #{e.class}: #{e.message}"
      end
      @out.puts summary(failed)
      failed
    end

    private

    def bundles
      Publication.where(element_type: 'Collection', ancestry: '/')
    end

    def missing
      bundles.where("NOT (taggable_data ? 'element_licenses')")
    end

    def scope
      @publication_id ? bundles.where(id: @publication_id) : missing
    end

    def report(pub, licenses)
      tag = pub.taggable_data || {}
      line = "#{pub.id}\t#{tag['label']}\t#{pub.state}\tlicence: #{tag['license'] || '-'}"
      line += "\t#{licenses.nil? ? 'skipped (no collection)' : "#{licenses.size} submission(s)"}" unless @dry_run
      @out.puts line
    end

    def summary(failed)
      return "#{scope.count} bundle(s) to backfill" if @dry_run

      "done; #{missing.count} bundle(s) still without element_licenses, #{failed.size} failed" \
        "#{": #{failed.join(', ')}" if failed.any?}"
    end
  end
end
