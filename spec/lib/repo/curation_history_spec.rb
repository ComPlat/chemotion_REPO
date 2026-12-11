# frozen_string_literal: true

require 'rails_helper'

describe Repo::CurationHistory do
  let(:user) { create(:person) }
  let(:reviewer) { create(:person) }
  let(:reaction) { create(:reaction, creator: user) }
  let(:product) { create(:sample, creator: user) }
  let(:nmr) { analysis_of(product, 'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)') }
  let(:ms) { analysis_of(product, 'CHMO:0000470 | mass spectrometry (MS)') }
  let(:open_round) { { 'action' => 'reviewing', 'type' => 'reviewed', 'state' => 'pending' } }
  let(:submission) { { 'action' => 'submission', 'type' => 'submit', 'comment' => '' } }
  let(:agents) do
    {
      'iupac' => { 'status' => 'ok', 'consistent' => true, 'abstained' => false, 'reason' => 'fine' },
      'ms' => { 'status' => 'ok', 'consistent' => true, 'abstained' => false, 'reason' => 'x', 'error' => 'no MS' },
      'nmr' => { 'status' => 'ok', 'consistent' => false, 'abstained' => false, 'reason' => 'peak 4' },
      'description' => { 'status' => 'ok', 'consistent' => true, 'abstained' => true, 'reason' => 'no text' },
      'amount' => { 'status' => 'ok', 'consistent' => false, 'abstained' => false, 'reason' => 'volume' },
    }
  end
  let!(:publication) do
    create(:publication, element: reaction, state: Publication::STATE_PENDING, published_by: user.id,
                         taggable_data: {},
                         review: { 'history' => [submission, open_round],
                                   'curation' => { 'runs' => [{ 'run' => 1, 'record_id' => 'CRR-1',
                                                                'status' => 'done', 'agents' => agents }] } })
  end

  def analysis_of(sample, kind)
    Container.create_root_container(containable: sample) unless sample.container
    parent = Container.analyses_container(sample.reload.container.id).first
    create(:analysis_container, parent: parent).tap do |analysis|
      analysis.update!(extended_metadata: analysis.extended_metadata.merge('kind' => kind))
    end
  end

  before do
    create(:reactions_product_sample, reaction: reaction, sample: product)
    nmr
    ms
    allow(User).to receive(:reviewer_ids).and_return([reviewer.id])
  end

  def history
    publication.reload.review['history']
  end

  # what Repo::Curation.refresh does with a finished run
  def add_entry
    node = described_class.new(publication, Repo::Curation.run(publication.reload, 1)).node
    Repo::Curation.update(publication) { |_curation, review| described_class.insert(review, node) if node }
  end

  describe '.insert' do
    it 'puts an entry of its own before the open review round' do
      add_entry

      expect(history.map { |h| h['type'] }).to eq(%w[submit curation reviewed])
      expect(history.last).to eq(open_round)
    end

    it 'gives the verdict of every check in the entry comment' do
      add_entry

      expect(history[1]['comment'].lines.map { |l| l.split(' - ').first.strip })
        .to contain_exactly('iupac: clean', 'ms: error', 'nmr: flagged', 'description: abstained', 'amount: flagged')
    end

    it 'leaves the field of a clean check alone' do
      agents['description'] = { 'status' => 'ok', 'consistent' => true, 'abstained' => false, 'reason' => 'Fine' }
      Repo::Curation.update_run(publication, 1, 'agents' => agents)

      add_entry

      expect(history[1]['comments']).not_to have_key('Description')
      expect(history[1]['comment']).to include('description: clean - Fine')
    end

    it 'comments on the description, the reaction table and every MS and NMR analysis' do
      add_entry
      analysis_fields = product.reload.analyses.map { |a| "Analysis_#{a.id}" } # the factory adds a 13C NMR one

      expect(history[1]['comments'].keys).to contain_exactly('Description', 'Reaction Table', *analysis_fields)
    end

    it 'says the check, its verdict and why' do
      add_entry
      comments = history[1]['comments'].transform_values { |c| c['comment'] }

      expect(comments).to include("Analysis_#{nmr.id}" => a_string_including('nmr: flagged - peak 4'),
                                  "Analysis_#{ms.id}" => a_string_including('ms: error - no MS'),
                                  'Description' => a_string_including('description: abstained'),
                                  'Reaction Table' => a_string_including('amount: flagged - volume'))
    end

    it 'puts an NMR finding only on the analysis it is about' do
      agents['nmr']['details'] = { 'analyses' => [{ 'analysis_id' => nmr.id, 'consistent' => false,
                                                    'notes' => ['161.4 ppm: multiplicity missing'] }] }
      Repo::Curation.update_run(publication, 1, 'agents' => agents)

      add_entry
      nmr_fields = history[1]['comments'].keys.grep(/Analysis_/) - ["Analysis_#{ms.id}"]

      expect(nmr_fields).to eq(["Analysis_#{nmr.id}"])
      expect(history[1]['comments']["Analysis_#{nmr.id}"]['comment']).to include('- 161.4 ppm: multiplicity missing')
    end

    it 'adds a run only once' do
      2.times { add_entry }

      expect(history.count { |h| h['type'] == 'curation' }).to eq(1)
    end

    context 'when every check is clean' do
      before do
        clean = agents.transform_values do
          { 'status' => 'ok', 'consistent' => true, 'abstained' => false, 'reason' => 'Consistent' }
        end
        Repo::Curation.update_run(publication, 1, 'agents' => clean)
        add_entry
      end

      it 'still adds the entry' do
        expect(history.map { |h| h['type'] }).to eq(%w[submit curation reviewed])
      end

      it 'says so in the entry comment' do
        expect(history[1]['comment'].lines.map { |l| l.split(' - ').first.strip })
          .to contain_exactly('iupac: clean', 'ms: clean', 'nmr: clean', 'description: clean', 'amount: clean')
      end

      it 'leaves the fields without a comment' do
        expect(history[1]['comments']).to eq({})
      end
    end
  end

  describe 'visibility' do
    before { add_entry }

    it 'is kept for a reviewer' do
      expect(Repo::Curation.strip(publication.reload.review, reviewer.id)['history'].size).to eq(3)
    end

    it 'is taken out for anyone else' do
      stripped = Repo::Curation.strip(publication.reload.review, user.id)

      expect(stripped['history']).to eq([submission, open_round])
    end
  end
end
