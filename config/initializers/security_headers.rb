# frozen_string_literal: true

require Rails.root.join('lib/security_headers')

Rails.application.config.middleware.insert_before 0, SecurityHeaders
