# frozen_string_literal: true

require 'rails_helper'

describe AffiliationChangeMailer do
  let(:user) do
    create(:person, first_name: 'Ada', last_name: 'Lovelace', email: 'ada@example.org', confirmed_at: Time.current)
  end
  let(:admin) { create(:person, first_name: 'Repo', last_name: 'Admin', email: 'admin@example.org') }

  describe '.describe' do
    let(:affiliation) { Affiliation.create!(organization: 'KIT', department: 'IBCS', country: 'Germany') }

    it 'names the affiliation and its period' do
      user_affiliation = UserAffiliation.new(affiliation: affiliation, from: Date.new(2024, 3, 1),
                                             to: Date.new(2025, 12, 31))

      expect(described_class.describe(user_affiliation)).to eq 'IBCS, KIT, Germany (2024-03 to 2025-12)'
    end

    it 'calls a missing end date present' do
      user_affiliation = UserAffiliation.new(affiliation: affiliation, from: Date.new(2024, 3, 1))

      expect(described_class.describe(user_affiliation)).to eq 'IBCS, KIT, Germany (2024-03 to present)'
    end

    it 'leaves out a period without dates' do
      expect(described_class.describe(UserAffiliation.new(affiliation: affiliation))).to eq 'IBCS, KIT, Germany'
    end
  end

  describe '.notify?' do
    it 'mails a person with a confirmed address' do
      expect(described_class.notify?(user, admin)).to be true
    end

    it 'skips a collaborator, whose address is a placeholder' do
      expect(described_class.notify?(create(:collaborator), admin)).to be false
    end

    # Built, not created: User confirms a new Person on create unless DEVISE_ALLOW_UNCONFIRMED is set.
    it 'skips an unconfirmed address' do
      expect(described_class.notify?(build(:person, confirmed_at: nil), admin)).to be false
    end

    it "skips the admin's own affiliations" do
      expect(described_class.notify?(user, user)).to be false
    end
  end

  describe '#changed_by_admin' do
    let(:mail) do
      described_class.changed_by_admin(user, admin, 'updated', before: 'IBCS, KIT, Germany', after: 'IOC, KIT, Germany')
    end

    it 'comes from the default sender, goes to the user, and takes replies on the list' do
      expect(mail).to have_attributes(
        from: [ApplicationMailer.default[:from]],
        to: ['ada@example.org'],
        reply_to: ['chemotion-repository@lists.kit.edu'],
        subject: 'Chemotion Repository: an administrator updated one of your affiliations',
      )
    end

    it 'names the admin and both versions in the text and the HTML part' do
      [mail.text_part, mail.html_part].each do |part|
        expect(part.body.decoded).to include('Repo Admin', 'IBCS, KIT, Germany', 'IOC, KIT, Germany')
      end
    end

    it 'escapes names and affiliations in the HTML part' do
      user.update!(first_name: '<i>Ada</i>')
      html = described_class.changed_by_admin(user, admin, 'added', after: '<b>Lab</b>, KIT').html_part.body.decoded

      expect(html).to include('&lt;i&gt;Ada&lt;/i&gt;', '&lt;b&gt;Lab&lt;/b&gt;, KIT')
    end

    it 'refuses an unknown action' do
      expect { described_class.changed_by_admin(user, admin, 'renamed').message }.to raise_error(ArgumentError)
    end
  end
end
