# frozen_string_literal: true

# Chemotion Repository additions to ImportCollectionsJob, prepended at the bottom of
# app/jobs/import_collections_job.rb so upstream syncs of that file stay conflict-free:
#
# 1. Every zip, received through the ELN gate or uploaded for a manual import, is
#    archived before the import, so it can be investigated after the job has
#    deleted its attachment. The file name tells the two apart:
#      20261014_101500_gate_att12_user3_col45.zip    gate transfer into collection 45
#      20261014_101500_import_att12_user3.zip        manual import
# 2. The failure notification names the reason when the zip is at fault, and links
#    the import log.
module RepoImportCollectionsJob
  GATE_ARCHIVE_DIR = ENV['GATE_TRANSFER_ARCHIVE_DIR'].presence || Rails.root.join('log/gate_transfers').to_s
  GATE_ARCHIVE_RETENTION_DAYS = 90
  # Disk budget of the archive; the oldest zips go first when it is exceeded.
  GATE_ARCHIVE_MAX_MB = 10_240
  # Only zips named by archive_zip are pruned; other files in the directory stay.
  GATE_ARCHIVE_NAME = /\A\d{8}_\d{6}_(gate_att\d+_user\d*_col\d*|import_att\d+_user\d*)\.zip\z/.freeze

  def self.prepended(job)
    job.after_perform { log_info("imported (log: #{@log_file_path})") if @success }
  end

  # Same arguments as ImportCollectionsJob#perform: att, current_user_id, gate, col_id, origin.
  def perform(*args)
    att, @user_id, @gate, col_id, origin = args
    @gate ||= false # upstream's default when a manual import omits the argument
    @att_id = att&.id
    archive_zip(att, col_id, origin)
    super
  end

  private

  def log_info(text)
    Delayed::Worker.logger.info("ImportCollectionsJob att=#{@att_id} user=#{@user_id} gate=#{@gate}: #{text}")
  end

  # Never lets an archiving problem stop the import itself.
  def archive_zip(att, col_id, origin)
    file = att&.attachment_attacher&.file
    return if file.nil?

    FileUtils.mkdir_p(GATE_ARCHIVE_DIR)
    path = File.join(GATE_ARCHIVE_DIR, archive_name(att, col_id))
    # Streamed, as a transfer can be hundreds of MB. An already opened file may
    # sit at its end, and stream copies from the current position.
    file.rewind if file.opened?
    file.stream(path)
    log_info("archived #{File.size(path)} bytes from #{origin || 'an upload'} to #{path}")
    prune_archive
  rescue StandardError => e
    log_info("could not archive the zip: #{e.class}: #{e.message}")
  end

  def archive_name(att, col_id)
    kind = @gate ? "gate_att#{att.id}_user#{@user_id}_col#{col_id}" : "import_att#{att.id}_user#{@user_id}"
    "#{Time.current.strftime('%Y%m%d_%H%M%S')}_#{kind}.zip"
  end

  # Deletes zips past the retention period, then the oldest ones beyond the disk
  # budget. The newest zip, the one just archived, is always kept.
  def prune_archive
    cutoff = GATE_ARCHIVE_RETENTION_DAYS.days.ago
    budget = GATE_ARCHIVE_MAX_MB.megabytes
    archived_zips.sort_by { |_file, stat| -stat.mtime.to_f }.each_with_index do |(file, stat), index|
      budget -= stat.size
      FileUtils.rm_f(file) if index.positive? && (stat.mtime < cutoff || budget.negative?)
    end
  rescue StandardError => e
    log_info("could not prune the archive: #{e.class}: #{e.message}")
  end

  # [path, File::Stat] of the zips archive_zip wrote. A zip that another job pruned
  # since the glob is skipped.
  def archived_zips
    Dir.glob(File.join(GATE_ARCHIVE_DIR, '*.zip')).filter_map do |file|
      next unless GATE_ARCHIVE_NAME.match?(File.basename(file))

      [file, File.stat(file)]
    rescue Errno::ENOENT
      nil
    end
  end

  # Names the reason when the zip itself is at fault; other errors stay generic, as
  # their messages are internal. Either way the notification links the import log.
  def notify_failure(error, import)
    log_info("failed: #{error.class}: #{error.message} (export.json: #{import&.data_summary})")
    reason = error.message if error.is_a?(Import::RepoImportCollections::InvalidZipError)
    Message.create_msg_notification(
      channel_subject: Channel::COLLECTION_ZIP_FAIL,
      message_from: @user_id,
      data_args: { col_labels: '', operation: operation_name },
      url: import&.log_file_path,
      urlTitle: [reason, 'See the import log.'].compact.join(' '),
      autoDismiss: 5,
    )
  end
end
