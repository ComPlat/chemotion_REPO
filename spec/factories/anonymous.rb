# frozen_string_literal: true

FactoryBot.define do
  # Mirrors EmbargoHelpers#create_anonymous_user: the repository mints these itself to
  # hand an external reviewer access to one embargo bundle. The abbreviation is a
  # generated "e<digits>" handle rather than a human-chosen one, and the account is
  # confirmed on the spot because there is nobody to click a confirmation link.
  factory :anonymous, class: 'Anonymous', parent: :user do
    type { 'Anonymous' }
    first_name { 'External' }
    last_name { 'Chemotion' }
    sequence(:name_abbreviation) { |n| "e#{n}" }
    sequence(:email) { |n| "1.e#{n}@chemotion.net" }
    confirmed_at { Time.current }
  end
end
