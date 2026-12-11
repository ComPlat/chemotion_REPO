# frozen_string_literal: true

require 'rails_helper'

# The chemical inventory is the submitter's own bookkeeping: a label handed out by
# an inventory collection they own, and the flag that puts an Inventory tab on the
# sample. Neither means anything once the sample is copied into the repository, and
# both used to ride along on `sample.dup`.
describe Repo::SubmissionApis do
  describe '.strip_inventory_fields' do
    let(:sample) do
      create(:sample, inventory_sample: true,
                      xref: { 'inventory_label' => 'CHEM-42', 'cas' => '50-00-0' })
    end

    let(:copy) { described_class.strip_inventory_fields(sample.dup) }

    it 'drops the inventory label from the copy' do
      expect(copy.xref).not_to have_key('inventory_label')
    end

    it 'keeps the rest of xref, which is sample data rather than inventory data' do
      expect(copy.xref['cas']).to eq('50-00-0')
    end

    it 'clears the inventory flag, so the copy shows no Inventory tab' do
      expect(copy.inventory_sample).to be false
    end

    it 'keeps the copy out of the label-assigning path' do
      expect(copy.skip_inventory_label_update).to be true
    end

    it 'leaves the submitted original untouched' do
      copy

      expect(sample.reload.xref['inventory_label']).to eq('CHEM-42')
      expect(sample.inventory_sample).to be true
    end

    it 'copes with a sample that has no xref at all' do
      blank = sample.dup
      blank.xref = nil

      expect(described_class.strip_inventory_fields(blank).xref).to eq({})
    end
  end

  # duplicate_sample is what a Sample submission -- and every sample of a Reaction
  # submission -- actually copies into the pending/review collections.
  describe 'the copy Repo::Submission#duplicate_sample writes' do
    let(:user) { create(:person) }
    let(:sample) do
      create(:sample, creator: user, inventory_sample: true,
                      xref: { 'inventory_label' => 'CHEM-42', 'cas' => '50-00-0' })
    end

    let(:submission) do
      Repo::Submission.new(
        user_id: user.id,
        type: 'Sample',
        id: sample.id,
        author_ids: [user.id],
        analyses_ids: [],
        license: 'CC BY-SA',
      )
    end

    let(:new_sample) { submission.send(:duplicate_sample, sample, Container.none) }

    # pending_collection is shared from the system user, and the sharing only happens
    # for users created once that user exists -- so seed it before `user` is built.
    before { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }

    it 'carries no inventory label' do
      expect(new_sample.reload.xref).not_to have_key('inventory_label')
    end

    it 'is not an inventory sample' do
      expect(new_sample.reload.inventory_sample).to be false
    end

    it 'leaves the original in the submitter collection with its inventory intact' do
      new_sample

      expect(sample.reload.xref['inventory_label']).to eq('CHEM-42')
      expect(sample.inventory_sample).to be true
    end
  end
end
