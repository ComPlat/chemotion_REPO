# frozen_string_literal: true

FactoryBot.define do
  # A minimal, persistable DOI. Publications require one (`belongs_to :doi`).
  # Set a unique `inchikey` (not `suffix`): `align_suffix` derives the suffix from
  # it via `build_suffix`, keeping `dois.suffix` unique across the publications an
  # example creates. Setting `suffix` directly would instead hit the private
  # `split_suffix` path.
  factory :doi do
    sequence(:inchikey) { |n| "FACTORYINCHIKEY#{n}" }
  end
end
