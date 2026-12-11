# frozen_string_literal: true

# JSON-LD files go to public/zip/jsonld (JsonLdFile), and any spec that
# publishes or refreshes metadata writes one, so every example writes into a
# directory of its own outside the checkout.
RSpec.configure do |config|
  config.around do |example|
    Dir.mktmpdir('public') do |dir|
      @json_ld_public_dir = Pathname.new(dir)
      example.run
    end
  end

  config.before { allow(JsonLdFile).to receive(:public_dir).and_return(@json_ld_public_dir) }

  # The OLS pause is kept per process, so a timeout in one example would pause OLS for the next.
  config.before { JsonLd::BaseJsonLdService.ols_down_until = nil }
end
