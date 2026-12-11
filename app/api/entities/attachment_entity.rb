# frozen_string_literal: true

module Entities
  class AttachmentEntity < ApplicationEntity
    expose :id, documentation: { type: 'Integer', desc: "unique id" }
    expose :filename, documentation: { type: 'String', desc: "filename" }
    expose :identifier, documentation: { type: 'String', desc: "identifier uuid" }
    expose :content_type, documentation: { type: 'String', desc: "content type" }
    expose :thumb, documentation: { type: 'String', desc: "thumbnail url" }
    expose :aasm_state, documentation: { type: 'String', desc: "processing state for analytics derivative" }
    expose :filesize, documentation: { type: 'Integer', desc: "filesize in bytes" }
    expose :edit_state, documentation: { type: 'String', desc: "edit state for external viewing/editing" }
    expose :updated_at_micros, documentation: {
      type: 'Integer', desc: 'updated_at in microseconds since the epoch, for ordering'
    }
    expose_timestamps

    # expose_timestamps formats to whole seconds, which cannot separate two
    # images written milliseconds apart - and that is exactly how a re-processed
    # spectrum differs from the original it was derived from. Expose the full
    # stored precision alongside it, so a client can order by it without
    # changing the timestamps it displays.
    def updated_at_micros
      object.updated_at&.strftime('%s%6N')&.to_i
    end
  end
end
