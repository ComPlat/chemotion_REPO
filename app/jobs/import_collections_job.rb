# frozen_string_literal: true

class ImportCollectionsJob < ApplicationJob
  include ActiveJob::Status

  queue_as :import_collections

  after_perform do
    if @success
      col_labels = @created_collection_labels.is_a?(Array) ? @created_collection_labels.join(', ') : ''
      Message.create_msg_notification(
        channel_subject: Channel::COLLECTION_ZIP,
        message_from: @user_id,
        data_args: { col_labels: col_labels, operation: operation_name, expires_at: nil },
        url: @log_file_path,
        autoDismiss: 5,
      )
    end
  rescue StandardError => e
    Delayed::Worker.logger.error e
  end

  # `gate`, `col_id` and `origin` are set for a transfer from an ELN via /gate/received
  # or /gate/receiving_zip: the data then lands in the collection named by the JWT (the
  # sender's "ELN Gate"), not in the "Imported Data" collection a manual import uses.
  # rubocop:disable Style/OptionalBooleanParameter
  def perform(att, current_user_id, gate = false, col_id = nil, origin = nil)
    @att_id = att&.id
    @user_id = current_user_id
    @gate = gate
    @success = true
    @created_collection_labels = []

    begin
      import = Import::ImportCollections.new(att, current_user_id, gate, col_id, origin)
      import.extract
      import.import!
      @log_file_path = import.log_file_path
      @created_collection_labels = import.created_collection_labels
    rescue StandardError => e
      Delayed::Worker.logger.error e
      notify_failure(e, import)
      @success = false
    ensure
      att&.destroy!
    end
  end
  # rubocop:enable Style/OptionalBooleanParameter

  def max_attempts
    1
  end

  private

  # Extension point: the Chemotion Repository override names the reason and links the import log.
  def notify_failure(_error, _import)
    Message.create_msg_notification(
      channel_subject: Channel::COLLECTION_ZIP_FAIL,
      message_from: @user_id,
      data_args: { col_labels: '', operation: operation_name },
      autoDismiss: 5,
    )
  end

  # Distinguishes the two callers in the user-facing notification.
  def operation_name
    @gate ? "transfer, JobID: [#{@att_id}]" : 'import'
  end
end

# Chemotion Repository additions (gate zip archive, failure reasons) live in
# app/jobs/repo_import_collections_job.rb.
ImportCollectionsJob.prepend(RepoImportCollectionsJob)
