# frozen_string_literal: true

require 'rails_helper'

# Repairs the elements the pre-fix Repo::ReviewProcess#process stranded: the
# review history one step ahead of publications.state, which leaves the reviewer
# with a disabled button and the submitter with a 401.
describe Repo::ReviewHistoryRepair do
  let(:user) { create(:person) }
  let(:out) { StringIO.new }
  let(:submission_node) do
    { 'state' => 'submission', 'action' => 'submission', 'type' => 'submit',
      'username' => user.name, 'user_id' => user.id, 'timestamp' => '01-08-2026 10:00:00', 'comment' => '' }
  end
  let(:reviewing_node) { { 'action' => 'reviewing', 'type' => 'reviewed', 'state' => 'pending' } }
  let(:revising_node) { { 'action' => 'revising', 'type' => 'submit', 'state' => 'reviewed' } }

  def publication_with(state, trailing, extra = {})
    create(:publication, element: create(:sample, creator: user), state: state, published_by: user.id,
                         review: { 'history' => [submission_node, trailing] }.merge(extra))
  end

  # The reviewer reviewed, element_submit blew up, the state never followed.
  context 'when a pending publication carries a revising node' do
    let!(:publication) { publication_with(Publication::STATE_PENDING, revising_node) }

    it 'rewinds the trailing node to the reviewing placeholder' do
      described_class.new(dry_run: false, out: out).run

      expect(publication.reload.review['history'].last).to eq(reviewing_node)
    end

    it 'leaves the publication state alone' do
      described_class.new(dry_run: false, out: out).run

      expect(publication.reload.state).to eq(Publication::STATE_PENDING)
    end

    it 'keeps the earlier history' do
      described_class.new(dry_run: false, out: out).run

      expect(publication.reload.review['history'].first).to eq(submission_node)
    end

    it 'writes nothing on a dry run' do
      described_class.new(dry_run: true, out: out).run

      expect(publication.reload.review['history'].last).to eq(revising_node)
    end

    it 'reports the publication as repairable on a dry run' do
      findings = described_class.new(dry_run: true, out: out).run

      expect(findings.select(&:repairable?).map(&:publication_id)).to eq([publication.id])
    end

    it 'is idempotent' do
      2.times { described_class.new(dry_run: false, out: out).run }

      expect(publication.reload.review['history'].length).to eq(2)
    end
  end

  # The submitter resubmitted, element_submit blew up, the state stayed reviewed.
  context 'when a reviewed publication carries a reviewing node' do
    let!(:publication) { publication_with(Publication::STATE_REVIEWED, reviewing_node) }

    it 'rewinds the trailing node to the revising placeholder' do
      described_class.new(dry_run: false, out: out).run

      expect(publication.reload.review['history'].last).to eq(revising_node)
    end

    it 'preserves the other review keys' do
      publication.update!(review: publication.review.merge('reviewers' => [user.id], 'checklist' => { 'glr' => {} }))

      described_class.new(dry_run: false, out: out).run

      expect(publication.reload.review.keys).to include('reviewers', 'checklist')
    end

    it 'accepts any publication id in the tree' do
      child = create(:publication, element: create(:sample, creator: user), parent: publication,
                                   state: publication.state, published_by: user.id)

      described_class.new(publication_id: child.id, dry_run: false, out: out).run

      expect(publication.reload.review['history'].last).to eq(revising_node)
    end
  end

  # The pre-August-2025 Accept appended a revising placeholder after the accepted
  # node, which leaves Revert disabled.
  context 'when an accepted publication ends in a revising placeholder' do
    let(:accepted_node) do
      { 'action' => 'accepted', 'type' => 'reviewed', 'state' => 'accepted',
        'username' => user.name, 'userid' => user.id, 'timestamp' => '02-08-2026 10:00:00' }
    end
    let!(:publication) do
      create(:publication, element: create(:sample, creator: user), state: Publication::STATE_ACCEPTED,
                           published_by: user.id,
                           review: { 'history' => [submission_node, accepted_node, revising_node] })
    end

    it 'drops the placeholder so the accepted node trails' do
      described_class.new(dry_run: false, out: out).run

      expect(publication.reload.review['history']).to eq([submission_node, accepted_node])
    end

    it 'writes nothing on a dry run' do
      described_class.new(dry_run: true, out: out).run

      expect(publication.reload.review['history'].last).to eq(revising_node)
    end

    it 'reports the accepted node as the new trailing node' do
      described_class.new(dry_run: true, out: out).run

      expect(out.string).to include('revising/reviewed -> accepted/accepted')
    end

    it 'is idempotent' do
      2.times { described_class.new(dry_run: false, out: out).run }

      expect(publication.reload.review['history'].length).to eq(2)
    end
  end

  context 'when an accepted publication has no accepted node before the placeholder' do
    let!(:publication) { publication_with(Publication::STATE_ACCEPTED, revising_node) }

    it 'leaves the history alone' do
      described_class.new(dry_run: false, out: out).run

      expect(publication.reload.review['history'].last).to eq(revising_node)
    end

    it 'says why it was skipped' do
      findings = described_class.new(dry_run: false, out: out).run

      expect(findings.first.skip_reason).to match(/no accepted node/)
    end

    it 'names no node it would leave trailing' do
      findings = described_class.new(dry_run: true, out: out).run

      expect(findings.first.now).to be_nil
    end
  end

  context 'when another node carrying the accepted state precedes the placeholder' do
    let(:curation_node) do
      { 'type' => 'curation', 'action' => 'curation', 'state' => 'accepted',
        'username' => 'Data curation', 'userid' => nil, 'timestamp' => '03-08-2026 10:00:00' }
    end
    let!(:publication) do
      create(:publication, element: create(:sample, creator: user), state: Publication::STATE_ACCEPTED,
                           published_by: user.id,
                           review: { 'history' => [submission_node, curation_node, revising_node] })
    end

    it 'leaves the history alone' do
      described_class.new(dry_run: false, out: out).run

      expect(publication.reload.review['history'].last).to eq(revising_node)
    end

    it 'says why it was skipped' do
      findings = described_class.new(dry_run: true, out: out).run

      expect(findings.first.skip_reason).to match(/no accepted node/)
    end
  end

  context 'when an accepted publication ends in a reviewing placeholder' do
    let(:accepted_node) do
      { 'action' => 'accepted', 'type' => 'reviewed', 'state' => 'accepted',
        'username' => user.name, 'userid' => user.id, 'timestamp' => '02-08-2026 10:00:00' }
    end
    let!(:publication) do
      create(:publication, element: create(:sample, creator: user), state: Publication::STATE_ACCEPTED,
                           published_by: user.id,
                           review: { 'history' => [submission_node, accepted_node, reviewing_node] })
    end

    it 'drops it as well' do
      described_class.new(dry_run: false, out: out).run

      expect(publication.reload.review['history']).to eq([submission_node, accepted_node])
    end
  end

  context 'when a history node is not a JSON object' do
    let!(:pending) { publication_with(Publication::STATE_PENDING, nil) }
    let!(:accepted) do
      create(:publication, element: create(:sample, creator: user), state: Publication::STATE_ACCEPTED,
                           published_by: user.id,
                           review: { 'history' => [submission_node, nil, revising_node] })
    end

    it 'skips the publication whose trailing node it is' do
      findings = described_class.new(dry_run: true, out: out).run

      expect(findings.find { |f| f.publication_id == pending.id }.skip_reason).to match(/not a JSON object/)
    end

    it 'skips an accepted publication with one before the placeholder' do
      findings = described_class.new(dry_run: true, out: out).run

      expect(findings.find { |f| f.publication_id == accepted.id }.skip_reason).to match(/no accepted node/)
    end
  end

  context 'when the trailing node records a real action' do
    let(:stamped) { revising_node.merge('username' => user.name, 'timestamp' => '02-08-2026 10:00:00') }
    let!(:publication) { publication_with(Publication::STATE_PENDING, stamped) }

    it 'never overwrites it' do
      described_class.new(dry_run: false, out: out).run

      expect(publication.reload.review['history'].last).to eq(stamped)
    end

    it 'says why it was skipped' do
      findings = described_class.new(dry_run: false, out: out).run

      expect(findings.first.skip_reason).to match(/records an action/)
    end
  end

  context 'when the publication is past review' do
    let!(:publication) { publication_with(Publication::STATE_COMPLETED, revising_node) }

    it 'leaves the history alone' do
      described_class.new(dry_run: false, out: out).run

      expect(publication.reload.review['history'].last).to eq(revising_node)
    end

    it 'says why it was skipped' do
      findings = described_class.new(dry_run: false, out: out).run

      expect(findings.first.skip_reason).to match(/outside the review workflow/)
    end
  end

  context 'when the history agrees with the state' do
    before { publication_with(Publication::STATE_PENDING, reviewing_node) }

    it 'is not in scope at all' do
      expect(described_class.new(dry_run: false, out: out).run).to be_empty
    end
  end
end
