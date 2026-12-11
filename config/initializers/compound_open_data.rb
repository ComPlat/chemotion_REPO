# frozen_string_literal: true

# allowed_uids lists the users who see the Compound Platform decoration
# (xvial_com). The data itself always comes from the local copy, see
# CompoundOpenData and RefreshCompoundOpenDataJob.
if File.exist? Rails.root.join('config', 'compound_open_data.yml')
  compound_opendata = Rails.application.config_for :compound_open_data

  Rails.application.configure do
    config.compound_opendata = ActiveSupport::OrderedOptions.new
    config.compound_opendata.allowed_uids = compound_opendata[:allowed_uids]
  end
else
  Rails.application.configure do
    config.compound_opendata = nil
  end
end
