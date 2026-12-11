# frozen_string_literal: true

require 'rails_helper'

# Scheme-only submissions made before the dialog could send analyses get the
# analyses of their original reaction copied onto the submitted copy.
describe Repo::SchemeOnlyAnalysesBackfill do
  let(:user) { create(:person) }
  let(:original) { create(:reaction, creator: user) }
  let(:copy) { create(:reaction, creator: user) }
  let(:product) { create(:sample, creator: user) }
  let(:product_copy) { create(:sample, creator: user) }
  let(:scheme_only) { true }
  let(:state) { Publication::STATE_PENDING }
  let!(:publication) do
    create(:publication, element: copy, original_element: original, published_by: user.id, state: state,
                         taggable_data: { 'scheme_only' => scheme_only })
  end
  let(:review_process) { instance_double(Repo::ReviewProcess, element_submit: nil) }

  def add_analysis(sample, kind: 'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)',
                   status: 'Confirmed', dataset: true)
    analyses = sample.container.children.find_by(container_type: 'analyses')
    analyses.children.create!(container_type: 'analysis', name: kind,
                              extended_metadata: { 'kind' => kind, 'status' => status }).tap do |ana|
      ana.children.create!(container_type: 'dataset', name: 'raw') if dataset
    end
  end

  def run(dry_run: false)
    described_class.new(published_by: user.id, dry_run: dry_run, out: StringIO.new).run
  end

  def copy_analyses
    product_copy.reload.analyses
  end

  before do
    # the factories give every element a default analysis
    Container.where(id: [original, copy, product, product_copy].flat_map { |el| el.analyses.ids }).delete_all
    ReactionsProductSample.create!(reaction: original, sample: product)
    ReactionsProductSample.create!(reaction: copy, sample: product_copy)
    product.tag.update!(taggable_data: (product.tag.taggable_data || {}).merge('public_sample' => product_copy.id))
    allow(Usecases::Attachments::Copy).to receive(:execute!)
    allow(Repo::ReviewProcess).to receive(:new).and_return(review_process)
  end

  context 'with an analysis a submission would accept' do
    let!(:analysis) { add_analysis(product) }

    it 'copies it onto the product of the submitted reaction' do
      run

      expect(copy_analyses.map { |a| a.extended_metadata['kind'] }).to eq([analysis.extended_metadata['kind']])
      expect(copy_analyses.first.children.where(container_type: 'dataset').count).to eq(1)
    end

    it 'has the review flow publish it with a reserved DOI' do
      run

      expect(Repo::ReviewProcess).to have_received(:new).with({ type: 'reaction', id: copy.id }, user.id)
      expect(review_process).to have_received(:element_submit).with(publication)
    end

    it 'marks the original as published, so a second run adds nothing' do
      run

      expect(analysis.reload.extended_metadata['public_analysis']).to eq(copy_analyses.first.id.to_s)
      expect(run.first.copied).to eq(0)
      expect(copy_analyses.size).to eq(1)
    end

    it 'writes nothing in a dry run' do
      rows = run(dry_run: true)

      expect(rows.first.copied).to eq(1)
      expect(copy_analyses).to be_empty
      expect(review_process).not_to have_received(:element_submit)
    end

    context 'when the submission is already accepted into an embargo' do
      let(:state) { Publication::STATE_ACCEPTED }

      before do
        publication.update_columns(accepted_at: 1.day.ago) # rubocop:disable Rails/SkipsModelValidations
        allow(review_process).to receive(:element_submit) do |root|
          create(:publication, element: product_copy, parent: root, state: Publication::STATE_PENDING)
        end
      end

      # The embargo release only moves publications that are accepted.
      it 'brings the new publications to the state of the reaction' do
        run

        child = publication.reload.descendants.first
        expect(child.state).to eq(Publication::STATE_ACCEPTED)
        expect(child.accepted_at).to be_within(1.second).of(publication.accepted_at)
      end
    end

    context 'when the submission is not scheme-only' do
      let(:scheme_only) { false }

      it 'leaves it alone' do
        expect(run).to be_empty
        expect(copy_analyses).to be_empty
      end
    end

    context 'when the submission is already published' do
      let(:state) { Publication::STATE_COMPLETED }

      it 'leaves it alone' do
        expect(run).to be_empty
      end
    end
  end

  context "when a later submission overwrote the original's link to its copy" do
    let(:product_copy) { create(:sample, creator: user, molecule: product.molecule) }

    before do
      add_analysis(product)
      product.tag.update!(taggable_data: product.tag.taggable_data.merge('public_sample' => 0))
    end

    it 'finds the copy by its molecule' do
      run

      expect(copy_analyses.size).to eq(1)
    end

    it 'reports a product it cannot match' do
      product_copy.update_columns(molecule_id: create(:molecule).id) # rubocop:disable Rails/SkipsModelValidations

      expect(run.first.note).to eq("nothing to add (no copy found for product #{product.id})")
    end
  end

  # Another batch of the same compound, added to the original reaction after it was
  # submitted: its data is not the submitted product's.
  context 'when the product was added to the original after the submission' do
    let(:product_copy) { create(:sample, creator: user, molecule: product.molecule) }

    before do
      add_analysis(product)
      product.tag.update!(taggable_data: product.tag.taggable_data.except('public_sample'))
    end

    it 'does not put its analyses on the copy of another product' do
      expect(run.first.note).to eq("nothing to add (no copy found for product #{product.id})")
      expect(copy_analyses).to be_empty
    end
  end

  it 'copies a reaction analysis that only has an ontology term, as the dialog would' do
    add_analysis(original, status: 'Unconfirmed', dataset: false)
    run

    expect(copy.reload.analyses.size).to eq(1)
  end

  it 'skips analyses a submission would refuse' do
    add_analysis(product, kind: '1H NMR')
    add_analysis(product, status: 'Unconfirmed')
    add_analysis(product, dataset: false)

    expect(run.first.note).to eq('nothing to add')
    expect(copy_analyses).to be_empty
  end
end
