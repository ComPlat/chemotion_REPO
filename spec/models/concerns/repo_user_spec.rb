# frozen_string_literal: true

require 'rails_helper'

# The repository mints `Anonymous` accounts itself (EmbargoHelpers#create_anonymous_user)
# so an external reviewer can open one embargo bundle. The shared ELN `User` model knows
# nothing about them: it activates only `Person`, and sizes name abbreviations for a
# human-chosen handle. Both gaps are closed here, in the repository's own concern.
RSpec.describe RepoUser do
  describe 'Anonymous account activation' do
    it 'activates the account on creation' do
      expect(create(:anonymous).account_active).to be true
    end

    # The regression this guards: with `account_active` left NULL,
    # `active_for_authentication?` ("super && account_active") returns nil and Devise
    # rejects the login with "Your account is not activated yet." -- the reviewer is
    # locked out of the bundle they were just mailed credentials for.
    it 'never leaves account_active NULL' do
      expect(create(:anonymous).reload.account_active).not_to be_nil
    end

    it 'lets a freshly minted account authenticate' do
      expect(create(:anonymous).active_for_authentication?).to be true
    end

    context 'when new accounts default to inactive' do
      before do
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with('DEVISE_NEW_ACCOUNT_INACTIVE').and_return('true')
      end

      # DEVISE_NEW_ACCOUNT_INACTIVE parks self-registered accounts until an admin
      # approves them. An Anonymous account was issued by the system a moment ago and
      # its password has already been mailed out, so there is nothing left to approve.
      it 'still activates an Anonymous account' do
        expect(create(:anonymous).account_active).to be true
      end

      it 'leaves a self-registered Person inactive' do
        expect(create(:person).account_active).to be false
      end
    end
  end

  describe 'generated name abbreviation length' do
    # `create_anonymous_user` builds "e#{SecureRandom.random_number(9999)}", so the
    # handle runs from "e0" to "e9998" -- 2 to 5 characters.
    let(:reviewer) { build(:anonymous, name_abbreviation: 'e116') }

    context 'with no length configured' do
      before { allow(reviewer).to receive(:name_abbr_config).and_return({}) }

      it 'accepts a generated 4-character handle' do
        expect(reviewer).to be_valid
      end

      it 'accepts the longest generated handle' do
        reviewer.name_abbreviation = 'e9998'

        expect(reviewer).to be_valid
      end

      it 'rejects a handle past the 5-character bound' do
        reviewer.name_abbreviation = 'e12345'

        expect(reviewer).not_to be_valid
        expect(reviewer.errors[:name_abbreviation]).to include('has to be 2 to 5 characters long')
      end
    end

    context 'with length_anonymous configured' do
      before { allow(reviewer).to receive(:name_abbr_config).and_return({ length_anonymous: [2, 4] }) }

      it 'honours the configured bounds' do
        reviewer.name_abbreviation = 'e9998'

        expect(reviewer).not_to be_valid
        expect(reviewer.errors[:name_abbreviation]).to include('has to be 2 to 4 characters long')
      end
    end

    # A Collaborator is an author record whose handle CollaborationAPI generates as
    # "c#{SecureRandom.random_number(9999)}" -- the same 2-to-5 shape as a reviewer's.
    context 'with a Collaborator' do
      let(:author) { build(:collaborator, name_abbreviation: 'c116') }

      it 'accepts a generated 4-character handle' do
        allow(author).to receive(:name_abbr_config).and_return({})

        expect(author).to be_valid
      end

      it 'reads its bounds from length_collaborator' do
        allow(author).to receive(:name_abbr_config).and_return({ length_collaborator: [2, 3] })

        expect(author).not_to be_valid
        expect(author.errors[:name_abbreviation]).to include('has to be 2 to 3 characters long')
      end

      # The key it used to borrow must no longer have any say over author handles.
      it 'ignores length_device' do
        allow(author).to receive(:name_abbr_config).and_return({ length_device: [2, 3] })

        expect(author).to be_valid
      end
    end

    # Only the generated handles are re-sized; every other type keeps the ELN's bounds.
    it 'leaves a Person on the default bounds' do
      person = build(:person, name_abbreviation: 'abcd')
      allow(person).to receive(:name_abbr_config).and_return({})

      expect(person).not_to be_valid
      expect(person.errors[:name_abbreviation]).to include('has to be 2 to 3 characters long')
    end
  end
end
