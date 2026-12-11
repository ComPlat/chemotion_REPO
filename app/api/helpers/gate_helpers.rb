module GateHelpers
  extend Grape::API::Helpers

  def prepare_for_receiving(request)
    http_token = (request.headers['Authorization'].split(' ').last if request.headers['Authorization'].present?) # rubocop: disable Style/RedundantArgument
    error!('Unauthorized, token not found', 401) unless http_token
    secret = Rails.application.secrets.secret_key_base
    begin
      @auth_token = ActiveSupport::HashWithIndifferentAccess.new(
        JWT.decode(http_token, secret)[0],
      )
    rescue JWT::VerificationError, JWT::DecodeError, JWT::ExpiredSignature => e
      log_exception('prepare_for_receiving-JWT::Error', e)
      error!("#{e}", 401)
    end
    @user = Person.find_by(email: @auth_token[:iss])
    error!('Unauthorized, user not found', 401) unless @user
    @collection = Collection.find_by(
      id: @auth_token[:collection], user_id: @user.id, is_shared: false,
    )
    error!('Unauthorized, can not access to collection', 401) unless @collection
    @origin = @auth_token["origin"]
    [@user, @collection, @origin]
  rescue StandardError => e
    log_exception('prepare_for_receiving', e, @user&.id)
    raise e
  end

  def save_chunk(user_id, col_id, params)
    FileUtils.mkdir_p(Rails.root.join('tmp/uploads', 'chunks'))
    filename = Rails.root.join('tmp', 'uploads', 'chunks', "#{user_id}_#{@collection.id}_#{params[:uuid]}")
    tempfile = params[:chunk]&.fetch('tempfile', nil)
    if tempfile
      File.open(filename, 'ab') { |file| file.write(tempfile.read) }
    end
    filename
  rescue StandardError => e
    log_exception('save_chunk', e, user_id)
    raise e
  ensure
    tempfile&.close
    tempfile&.unlink
  end


  # Hand a zip received from an ELN to the import job, and tell the user it is being
  # processed. Shared by /gate/receiving_zip (single request) and /gate/received
  # (end of a chunked upload). Requires @user, @collection and @origin, as set by
  # prepare_for_receiving.
  #
  # Always enqueues, never runs inline: a transfer can take minutes, and the sending
  # ELN is waiting on this response. Only the enqueue is covered by the rescue below;
  # failures during the import itself are reported by the job, on the same channel.
  def enqueue_gate_import(att)
    ImportCollectionsJob
      .set(queue: "gate_receiving_#{@user.id}")
      .perform_later(att, @user.id, true, @collection.id, @origin)
    notify_gate_transfer(
      'We have received the data transfer from ELN and is currently being processed. ' \
      "You will receive another message once the processing is completed. JobID: [#{att&.id}]",
    )
  rescue StandardError => e
    log_exception('enqueue_gate_import', e, @user&.id)
    notify_gate_transfer("Data received from ELN failed to be processed. Please try again. Job ID: [#{att&.id}]")
    raise e
  end

  def notify_gate_transfer(content)
    Message.create_msg_notification(
      channel_id: Channel.find_by(subject: Channel::GATE_TRANSFER_NOTIFICATION)&.id,
      message_from: @user&.id,
      autoDismiss: 5,
      message_content: { data: content },
    )
  end

  def log_exception(func_name, exception, user_id = nil)
    transfer_logger.error("[#{DateTime.now}] [#{func_name}] user: [#{user_id}] \n Exception: #{exception.message}")
    transfer_logger.error(exception.backtrace.join("\n"))
  end

  def transfer_logger
    @@transfer_logger ||= Logger.new(File.join(Rails.root, 'log', 'transfering.log'))
  end
end

