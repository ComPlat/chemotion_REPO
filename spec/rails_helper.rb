# frozen_string_literal: true

require 'simplecov'
require 'simplecov-lcov'
require "simplecov-html"

SimpleCov::Formatter::LcovFormatter.config.report_with_single_file = true
SimpleCov.formatters = SimpleCov::Formatter::MultiFormatter.new([
  SimpleCov::Formatter::HTMLFormatter,
  SimpleCov::Formatter::LcovFormatter,
])

SimpleCov.start 'rails' do
  add_group 'GraphQL', 'app/graphql'
  add_group 'REST API', 'app/api'
  add_filter 'app/graphql/chemotion_schema.rb'
  add_filter 'app/channels'
end

# This file is copied to spec/ when you run 'rails generate rspec:install'
ENV['RAILS_ENV'] ||= 'test'
require 'spec_helper'
require File.expand_path('../config/environment', __dir__)
require 'rspec/rails'

# The public-repo / archive specs seed a "system" user and public collection
# whose identity is read from ENV by the app under test (User.chemotion_user
# finds by SYS_EMAIL; Collection.public_collection finds by PUBLIC_COLL). CI
# rebuilds .env from a secret that omits these, leaving them nil -- so
# create(:person, email: nil) fails validation and every dependent example
# errors. dotenv/.env still win when they set a real value; these are just
# last-resort defaults (blank? covers both an unset var and an explicit empty
# string) so the test environment is always self-consistent.
ENV['SYS_EMAIL'] = 'mail@chemotion.net' if ENV['SYS_EMAIL'].blank?
ENV['PUBLIC_COLL'] = 'chemotion' if ENV['PUBLIC_COLL'].blank?
# require 'capybara/rails'
require 'database_cleaner'
# let_it_be: build a group's heavy fixtures once (in a transaction rolled back after
# the group) instead of re-creating them in a per-example before hook. Works with the
# transaction-based DatabaseCleaner strategy above via nested savepoints.
require 'test_prof/recipes/rspec/let_it_be'

require 'devise'
# Add additional requires below this line. Rails is not loaded until this point!

# Requires supporting ruby files with custom matchers and macros, etc, in
# spec/support/ and its subdirectories. Files matching `spec/**/*_spec.rb` are
# run as spec files by default. This means that files in spec/support that end
# in _spec.rb will both be required and run as specs, causing the specs to be
# run twice. It is recommended that you do not name files matching this glob to
# end with _spec.rb. You can configure this pattern with the --pattern
# option on the command line or in ~/.rspec, .rspec or `.rspec-local`.
#
# The following line is provided for convenience purposes. It has the downside
# of increasing the boot-up time by auto-requiring all files in the support
# directory. Alternatively, in the individual `*_spec.rb` files, manually
# require only the support files necessary.
#
Dir[Rails.root.join('spec/support/**/*.rb')].each { |f| require f }

ActiveRecord::Migration.maintain_test_schema!

RSpec.configure do |config|
  config.include RSpec::Rails::RequestExampleGroup,
                 type: :request, file_path: %r{ spec/api }
  config.use_transactional_fixtures = false

  config.infer_spec_type_from_file_location!

  # config.include Devise::TestHelpers, type: :controller
  # config.extend ControllerMacros, type: :controller
  config.include ControllerHelpers, type: :controller
  config.include Devise::Test::ControllerHelpers, type: :controller
  config.include LoginMacros
  config.include CapybaraHelpers
  config.include ReportHelpers
  config.include PubchemHelpers
  config.include ActiveSupport::Testing::TimeHelpers
  config.include SbmmSpecHelpers

  config.file_fixture_path = 'spec/fixtures'
end
