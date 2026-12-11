# frozen_string_literal: true

# Rebuilds attachment thumbnails smaller than the configured size; see ThumbnailRegeneration
# (app/services/thumbnail_regeneration.rb) for what is rebuilt and how. Reviewers can do the same for
# one publication with the Thumbnails button on its review or published page.
#
# Usage:
#   bundle exec rake attachments:regenerate_thumbnails                  # dry run, prints the plan
#   bundle exec rake 'attachments:regenerate_thumbnails[apply]'         # rebuild them all
#   bundle exec rake 'attachments:regenerate_thumbnails[apply,100]'     # rebuild at most 100
#   bundle exec rake 'attachments:regenerate_thumbnails[apply,,/path/to/record.txt]'
#
# One publication, by the id the repository shows (CRR-, CRS- or CRD-, prefix optional): a reaction
# with its products and all their analyses, a sample with its analyses, or a single analysis.
#   bundle exec rake 'attachments:regenerate_publication_thumbnails[CRR-9491]'        # dry run
#   bundle exec rake 'attachments:regenerate_publication_thumbnails[CRR-9491,apply]'
#
# Newest attachments go first. Each thumbnail's size is read from the file, so a run over all of them
# takes a while; a second run skips what the first one rebuilt. Every attachment the run would rebuild
# or could not handle is recorded in a tab-separated file under log/, or wherever the third argument
# points. log/ is not on a persisted volume in production, so point it under /chemotion/data there.
namespace :attachments do
  desc 'Rebuild thumbnails smaller than the configured size (dry run unless [apply])'
  task :regenerate_thumbnails, %i[mode limit out] => :environment do |_task, args|
    ThumbnailRegenerationTask.run(
      apply: args[:mode].to_s.casecmp('apply').zero?,
      limit: args[:limit].presence&.to_i,
      out: args[:out].presence,
    )
  end

  desc 'Rebuild the old thumbnails of one publication and its analyses (dry run unless [apply])'
  task :regenerate_publication_thumbnails, %i[publication mode out] => :environment do |_task, args|
    id = args[:publication].to_s[/\d+/] or abort 'Give a publication id, e.g. [9491] or [CRR-9491]'
    ThumbnailRegenerationTask.run(
      apply: args[:mode].to_s.casecmp('apply').zero?,
      out: args[:out].presence,
      attachments: ThumbnailRegeneration.publication_attachments(id),
      verbose: true,
    )
  end
end

# What the tasks above run: ThumbnailRegeneration over many attachments, with a record file and a
# report on the console. Namespaced so the rake file does not leak helper methods into Object.
module ThumbnailRegenerationTask
  # A run over the whole store prints how far it got this often.
  PROGRESS_EVERY = 1000

  module_function

  # verbose prints every attachment, up to date or not; meant for a handful of them.
  def run(apply:, limit: nil, out: nil, attachments: Attachment.all, verbose: false)
    size = Thumbnailer.config.thumbnail_size
    path = out || Rails.root.join('log', "regenerate_thumbnails_#{Time.current.strftime('%Y%m%d%H%M%S')}.txt")
    counts = Hash.new(0)
    File.open(path, 'w') do |record|
      # A killed run keeps the record of what it already did.
      record.sync = true
      record.puts "# #{apply ? 'applied' : 'dry run'}\tattachment_id\tfilename\told_size\taction"
      attachments.where(thumb: true).find_each(order: :desc) do |attachment|
        break if limit && (counts[:rebuilt] + counts[:would_rebuild]) >= limit

        counts[process(attachment, size: size, apply: apply, record: record, verbose: verbose)] += 1
        report_progress(counts)
      end
    end
    puts "#{apply ? 'Done' : 'Dry run'}: #{counts.inspect}. Record: #{path}"
    counts
  end

  def report_progress(counts)
    checked = counts.values.sum
    puts "#{checked} checked: #{counts.inspect}" if (checked % PROGRESS_EVERY).zero?
  end

  def process(attachment, size:, apply:, record:, verbose:)
    action, old_size, problem = ThumbnailRegeneration.regenerate(attachment, size: size, apply: apply)
    puts problem if problem
    line = [attachment.id, attachment.filename, old_size, action].join("\t")
    record.puts "\t#{line}" unless action == :current
    puts line if verbose
    action
  end
end
