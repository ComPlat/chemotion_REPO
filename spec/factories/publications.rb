# frozen_string_literal: true

FactoryBot.define do
  # Minimal valid Publication. `belongs_to :element` (polymorphic) and
  # `belongs_to :doi` are both required.
  #
  # Callers use one of two forms:
  #   create(:publication, element: sample, ...)      # a concrete element
  #   create(:publication, element_type: 'Sample')    # just the type string
  # For the second form we attach a matching element so the record validates;
  # an unrecognised type (e.g. 'UnsupportedType') is left untouched on purpose,
  # so specs exercising the "unsupported" path still get their element_type.
  factory :publication do
    doi
    state { 'completed' }
    published_at { Time.current }
    taggable_data { {} }

    after(:build) do |publication|
      next if publication.element.present? || publication.element_id.present?

      element =
        case publication.element_type
        when 'Reaction' then FactoryBot.create(:reaction)
        when 'Container' then FactoryBot.create(:container)
        when 'Sample', nil, '' then FactoryBot.create(:sample)
        end
      publication.element = element if element
    end

    # `state` already defaults to completed; the trait lets a spec say so explicitly.
    trait :completed do
      state { 'completed' }
    end
  end
end
