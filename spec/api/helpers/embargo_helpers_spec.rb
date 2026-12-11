# frozen_string_literal: true

require 'rails_helper'

# `create_anonymous_user` is the only path that mints an Anonymous account: the submitter
# asks for external review of an embargo bundle and the repository issues a throwaway
# login for the reviewer, then mails out the password. Everything in here fails silently
# in production -- the method rescues StandardError and only logs -- so the submitter is
# told "A temporary account has been created" either way and the reviewer finds out at
# the login form. These examples assert on the account itself, not on the return value.
describe EmbargoHelpers do
  let(:helper) { Class.new { include EmbargoHelpers }.new }
  let(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }
  let(:submitter) { create(:person) }
  let(:embargo_collection) { create(:collection, user_id: chemotion.id, label: 'ALO_2026-09-03') }

  # The system user has to exist first: the reviewer's collections are shared *from* it.
  before do
    chemotion
    Collection.public_collection || create(:collection, user_id: chemotion.id, label: ENV.fetch('PUBLIC_COLL', nil))
  end

  def reviewer
    Anonymous.where('email LIKE ?', "#{embargo_collection.id}.%@chemotion.net").order(:id).last
  end

  it 'creates one account' do
    expect { helper.create_anonymous_user(embargo_collection, submitter) }
      .to change(Anonymous, :count).by(1)
  end

  it 'reports success to the submitter' do
    expect(helper.create_anonymous_user(embargo_collection, submitter))
      .to eq(message: 'A temporary account has been created')
  end

  it 'creates an account the reviewer can log in with' do
    helper.create_anonymous_user(embargo_collection, submitter)

    expect(reviewer.account_active).to be true
    expect(reviewer).to be_active_for_authentication
  end

  it 'shares the embargo bundle with the reviewer' do
    helper.create_anonymous_user(embargo_collection, submitter)

    expect(SyncCollectionsUser.where(user_id: reviewer.id, collection_id: embargo_collection.id)).to exist
  end

  # SecureRandom.random_number(9999) yields a 1- to 4-digit suffix, so the handle runs
  # from "e0" to "e9998". A 4-digit draw is the common case and the one the ELN's
  # 2-3 character `length_default` used to reject, aborting the whole method.
  context 'when the generated handle is at its longest' do
    before { allow(SecureRandom).to receive(:random_number).with(9999).and_return(9998) }

    it 'still creates an active account' do
      helper.create_anonymous_user(embargo_collection, submitter)

      expect(reviewer.name_abbreviation).to eq('e9998')
      expect(reviewer.account_active).to be true
    end
  end
end
