# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('lib/secure_cookies')

RSpec.describe SecureCookies do
  describe '.enabled?' do
    def with_env(vars)
      original = ENV.to_hash.slice('PUBLIC_URL', 'SECURE_COOKIES')
      %w[PUBLIC_URL SECURE_COOKIES].each { |key| ENV.delete(key) }
      vars.each { |key, value| ENV[key] = value }
      yield
    ensure
      %w[PUBLIC_URL SECURE_COOKIES].each { |key| ENV.delete(key) }
      original.each { |key, value| ENV[key] = value }
    end

    it 'is on when the deployment serves https' do
      with_env('PUBLIC_URL' => 'https://eln.example.org') do
        expect(described_class).to be_enabled
      end
    end

    # A browser discards a Secure cookie that arrives over http, which would turn
    # every login into a silent redirect loop.
    it 'is off when the deployment serves plain http' do
      with_env('PUBLIC_URL' => 'http://sld.tld') do
        expect(described_class).not_to be_enabled
      end
    end

    it 'can be forced on behind a TLS-terminating proxy', :aggregate_failures do
      %w[true TRUE yes on 1].each do |value|
        with_env('PUBLIC_URL' => 'http://sld.tld', 'SECURE_COOKIES' => value) do
          expect(described_class).to be_enabled, "expected #{value.inspect} to enable"
        end
      end
    end

    it 'can be forced off', :aggregate_failures do
      %w[false FALSE no off 0].each do |value|
        with_env('PUBLIC_URL' => 'https://eln.example.org', 'SECURE_COOKIES' => value) do
          expect(described_class).not_to be_enabled, "expected #{value.inspect} to disable"
        end
      end
    end

    # An unrecognised value must not silently downgrade an HTTPS deployment.
    it 'falls back to detection on a value it does not recognise' do
      with_env('PUBLIC_URL' => 'https://eln.example.org', 'SECURE_COOKIES' => 'maybe') do
        expect(described_class).to be_enabled
      end
    end

    it 'is off when PUBLIC_URL is unset or unparseable', :aggregate_failures do
      with_env({}) { expect(described_class).not_to be_enabled }
      with_env('PUBLIC_URL' => 'not a url') { expect(described_class).not_to be_enabled }
    end
  end
end
