# frozen_string_literal: true

require 'rails_helper'
require 'rake'

Rails.application.load_tasks unless Rake::Task.task_defined?('publications:remove_duplicate_analysis_publications')

describe DuplicateAnalysisPublications do
  let(:record_path) { Rails.root.join('tmp', "duplicate_analysis_pubs_spec_#{SecureRandom.hex(4)}.tsv") }
  let(:reaction) { create(:reaction) }
  let(:product) { create(:sample) }
  let(:analysis) do
    Container.create_root_container(containable: product) unless product.container
    Container.analyses_container(product.reload.container.id).first.children.create!(container_type: 'analysis')
  end
  let(:doi) { create(:doi) }
  let!(:reaction_pub) { create(:publication, element: reaction) }
  let!(:product_pub) { create(:publication, element: product, parent: reaction_pub) }
  # The shape left behind in April 2025: the same analysis published under the reaction and again
  # under the product, on one DOI.
  let!(:stray) { create(:publication, element: analysis, doi: doi, parent: reaction_pub) }
  let!(:correct) { create(:publication, element: analysis, doi: doi, parent: product_pub) }

  after { FileUtils.rm_f(record_path) }

  def run(apply: true)
    described_class::Runner.new(apply: apply, out: record_path.to_s).run
  end

  it 'soft-deletes the copy outside the product publication and keeps the analysis', :aggregate_failures do
    expect(run[:removed]).to eq(1)

    expect(Publication.find_by(id: stray.id)).to be_nil
    expect(Publication.with_deleted.find(stray.id).deleted_at).to be_present
    expect(correct.reload.deleted_at).to be_nil
    expect(Container.find_by(id: analysis.id)).to be_present
  end

  it 'changes nothing in a dry run' do
    expect { run(apply: false) }.not_to change(Publication, :count)
  end

  it 'finds nothing left on a second run' do
    run

    expect(run[:removed]).to eq(0)
  end

  it 'moves a concept only the removed copy had onto the kept copy' do
    concept = Concept.create!(doi: create(:doi, suffix: "#{doi.suffix}/concept"))
    stray.update!(concept_id: concept.id)

    run

    expect(correct.reload.concept_id).to eq(concept.id)
  end

  context 'when the copies are on different DOIs' do
    before { correct.update!(doi: create(:doi)) }

    it 'leaves both alone' do
      expect(run[:skipped]).to eq(1)
      expect(stray.reload.deleted_at).to be_nil
    end
  end

  context 'when the copies are in different states' do
    before { correct.update!(state: Publication::STATE_PENDING) }

    it 'leaves both alone', :aggregate_failures do
      expect(run[:skipped]).to eq(1)
      expect(stray.reload.deleted_at).to be_nil
    end
  end

  context 'when no copy is under the product publication' do
    before { correct.update!(parent: reaction_pub) }

    it 'leaves both alone' do
      expect(run[:skipped]).to eq(1)
    end
  end
end
