# frozen_string_literal: true

FactoryBot.define do
  # Mirrors CollaborationAPI's ORCID lookup: a collaborator is an author record the
  # submitter attaches to a publication, so the handle is generated ("c<digits>")
  # rather than chosen and the row is confirmed without a mail round-trip.
  factory :collaborator, class: 'Collaborator', parent: :user do
    type { 'Collaborator' }
    first_name { 'Ada' }
    last_name { 'Lovelace' }
    sequence(:name_abbreviation) { |n| "c#{n}" }
    confirmed_at { Time.current }
  end
end
