# frozen_string_literal: true

# Repairs attachment derivatives that Shrine cannot load.
#
# Some TIFFs uploaded between 2019 and 2023 carry a preview conversion recorded as
#
#   "conversion": {"id": "/14/<uuid>.conversion.png"}
#
# with no `storage` key and a leading slash on the id. Shrine loads the derivatives together with
# the file, so every `attachment` call on such a row raises "isn't valid uploaded file data". For a
# published analysis that took down its landing page and its JSON-LD record, both of which list
# the analysis' files.
#
# Each broken derivative is pointed at the store when its file is there (slash dropped), and
# removed otherwise: it is only a preview, and the file itself is untouched either way.
#
# Usage:
#   bundle exec rake attachments:repair_broken_derivatives              # dry run, prints the plan
#   bundle exec rake 'attachments:repair_broken_derivatives[apply]'     # write the changes
#   bundle exec rake 'attachments:repair_broken_derivatives[apply,/path/to/record.txt]'
#
# Every row the run touches is recorded in a tab-separated file under log/, or wherever the second
# argument points, with its attachment_data as it was before the write. log/ is not on a persisted
# volume in production, so point the second argument under /chemotion/data there. The row's logidze
# history (attachments.log_data) keeps the previous attachment_data as well.
namespace :attachments do
  desc 'Repair attachment derivatives without a storage key (dry run unless [apply])'
  task :repair_broken_derivatives, %i[mode out] => :environment do |_task, args|
    apply = args[:mode].to_s.casecmp('apply').zero?
    BrokenDerivativeRepair.run(apply: apply, out: args[:out].presence)
  end
end

# Namespaced so the rake file does not leak helper methods into Object.
module BrokenDerivativeRepair
  BROKEN = <<~SQL.squish
    jsonb_typeof(attachments.attachment_data->'derivatives') = 'object'
    AND EXISTS (
      SELECT 1 FROM jsonb_each(attachments.attachment_data->'derivatives') d
      WHERE jsonb_typeof(d.value) = 'object' AND NOT jsonb_exists(d.value, 'storage')
    )
  SQL

  module_function

  # `unscoped` so a soft-deleted attachment is repaired too: restoring it would bring the error back.
  def candidates
    Attachment.unscoped.where(BROKEN)
  end

  def run(apply:, out: nil, store: Shrine.storages[:store])
    path = out || Rails.root.join('log', "repair_broken_derivatives_#{Time.current.strftime('%Y%m%d%H%M%S')}.txt")
    counts = Hash.new(0)
    File.open(path, 'w') do |record|
      record.puts "# #{apply ? 'applied' : 'dry run'}\tattachment_id\tderivative\taction\told_attachment_data"
      candidates.find_each do |attachment|
        repair(attachment, apply: apply, store: store, record: record, counts: counts)
      end
    end
    puts "#{apply ? 'Repaired' : 'Would repair'}: #{counts.inspect}. Record: #{path}"
    counts
  end

  def repair(attachment, apply:, store:, record:, counts:)
    data = attachment.attachment_data.deep_dup
    data['derivatives'].each do |name, derivative|
      next unless derivative.is_a?(Hash) && !derivative.key?('storage')

      action = fix(data['derivatives'], name, derivative, store)
      counts[action] += 1
      record.puts ['', attachment.id, name, action, attachment.attachment_data.to_json].join("\t")
      puts "attachment #{attachment.id} (#{attachment.filename}): #{name} -> #{action}"
    end
    attachment.update_column(:attachment_data, data) if apply # rubocop:disable Rails/SkipsModelValidations
  end

  def fix(derivatives, name, derivative, store)
    id = derivative['id'].to_s.delete_prefix('/')
    if id.present? && store.exists?(id)
      derivatives[name] = derivative.merge('id' => id, 'storage' => 'store')
      'relinked'
    else
      derivatives.delete(name)
      'removed'
    end
  end
end
