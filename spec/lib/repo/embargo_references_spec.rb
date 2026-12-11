# frozen_string_literal: true

require 'rails_helper'

describe Repo::EmbargoReferences do
  let!(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }
  let(:submitter) { create(:person) }
  let(:reviewer) { create(:person) }

  let(:collection) { create(:collection, user_id: chemotion.id, label: 'SV_2026-09-11') }
  let!(:collection_publication) do
    create(:publication, element: collection, element_type: 'Collection', state: 'pending',
                         published_by: submitter.id, taggable_data: { 'label' => collection.label })
  end

  let(:sample) { create(:sample) }
  let(:reaction) { create(:reaction) }
  let(:product) { create(:sample) }
  let(:reaction_pub) do
    create(:publication, element: reaction, element_type: 'Reaction', state: 'accepted', published_by: submitter.id)
  end

  let(:paper) { Literature.create!(title: 'The paper', doi: '10.1000/paper') }

  before do
    create(:publication, element: sample, element_type: 'Sample', state: 'pending', published_by: submitter.id)
    # A product under the reaction: its references show on the reaction page already.
    create(:publication, element: product, element_type: 'Sample', state: 'accepted', parent: reaction_pub,
                         published_by: submitter.id)
    CollectionsSample.create!(collection: collection, sample: sample)
    CollectionsReaction.create!(collection: collection, reaction: reaction)
  end

  def service
    described_class.new(collection, reviewer)
  end

  def cite(element, literature = paper, litype: 'citedOwn', category: 'detail')
    Literal.create!(literature: literature, element: element, user: submitter, litype: litype, category: category)
  end

  def litypes_of(element, literature = paper)
    Literal.where(element: element, literature: literature).pluck(:litype)
  end

  describe '#list' do
    it 'lists every reference with the submissions that cite it' do
      cite(sample)

      refs = service.list[:references]
      expect(refs.size).to eq(1)
      ref = refs.first
      expect(ref).to include(id: paper.id, title: 'The paper', litypes: ['citedOwn'])
      expect(ref[:elements]).to eq([{ id: sample.id, type: 'Sample', litypes: ['citedOwn'] }])
    end

    it 'lists the submissions, so the page can tell which ones a reference is missing from' do
      expect(service.list[:submissions].map { |el| [el[:type], el[:id], el[:editable]] })
        .to contain_exactly(['Sample', sample.id, true], ['Reaction', reaction.id, true])
    end

    it 'counts references filed as public next to the ones under review' do
      cite(sample, category: 'public')

      expect(service.list[:references].map { |ref| ref[:id] }).to eq([paper.id])
    end

    it 'leaves out the references of the products under a reaction' do
      cite(product)

      expect(service.list[:references]).to be_empty
    end

    it 'leaves out a soft-deleted reference' do
      cite(sample)
      paper.destroy

      expect(service.list[:references]).to be_empty
    end
  end

  describe '#apply' do
    it 'puts a new reference on every submission of the bundle' do
      service.apply(litype: 'citedOwn', doi: '10.1000/new', title: 'New paper', url: '', isbn: '')

      literature = Literature.find_by(doi: '10.1000/new')
      expect(litypes_of(sample, literature)).to eq(['citedOwn'])
      expect(litypes_of(reaction, literature)).to eq(['citedOwn'])
    end

    it 'reports the submissions it wrote' do
      result = service.apply(id: paper.id, litype: 'citedOwn')

      expect(result[:error]).to be_nil
      expect(result[:updated].map { |el| el[:id] }).to contain_exactly(sample.id, reaction.id)
    end

    it 'records who added it and files it under review' do
      service.apply(id: paper.id, litype: 'citedOwn')

      expect(Literal.find_by(element: sample, literature: paper))
        .to have_attributes(user_id: reviewer.id, category: 'detail')
    end

    it 'does not write the products under a reaction' do
      service.apply(id: paper.id, litype: 'citedOwn')

      expect(litypes_of(product)).to be_empty
    end

    it 'extends a reference some submissions already cite to the others' do
      cite(sample)

      result = service.apply(id: paper.id, litype: 'citedOwn')

      expect(litypes_of(reaction)).to eq(['citedOwn'])
      expect(result[:unchanged].map { |el| el[:id] }).to eq([sample.id])
      expect(result[:updated].map { |el| el[:id] }).to eq([reaction.id])
    end

    it 'reuses the entry a DOI already has in the bundle instead of adding a twin' do
      cite(sample)

      service.apply(litype: 'citedOwn', doi: 'https://doi.org/10.1000/PAPER', title: 'Other title')

      expect(litypes_of(reaction)).to eq(['citedOwn'])
      expect(service.list[:references].size).to eq(1)
    end

    it 'gives the reference one citation type across the bundle' do
      cite(sample, litype: 'referTo')
      cite(sample, litype: 'citedRef')

      service.apply(id: paper.id, litype: 'citedOwn')

      expect(litypes_of(sample)).to eq(['citedOwn'])
    end

    it 'keeps the other references of a submission' do
      own = Literature.create!(title: 'Source of this sample', url: 'https://example.org')
      cite(sample, own, litype: 'referTo')

      service.apply(id: paper.id, litype: 'citedOwn')

      expect(litypes_of(sample, own)).to eq(['referTo'])
    end

    it 'fills in the citation text of a new reference' do
      service.apply(litype: 'citedOwn', doi: '10.1000/new', title: 'New paper',
                    refs: { bibtex: '@article{x}', bibliography: nil })

      expect(Literature.find_by(doi: '10.1000/new').refs).to eq('bibtex' => '@article{x}')
    end

    it 'never overwrites the citation text of a shared reference' do
      paper.update!(refs: { 'bibtex' => '@article{original}' })

      service.apply(litype: 'citedOwn', doi: '10.1000/paper', title: 'The paper',
                    refs: { bibtex: '@article{changed}' })

      expect(paper.reload.refs).to eq('bibtex' => '@article{original}')
    end

    it 'skips a submission whose DataCite metadata is already registered' do
      reaction_pub.update!(state: Publication::STATE_DC_METADATA_UPLOADED)

      result = service.apply(id: paper.id, litype: 'citedOwn')

      expect(result[:skipped].map { |el| el[:id] }).to eq([reaction.id])
      expect(litypes_of(reaction)).to be_empty
      expect(result[:message]).to match(/1 skipped/)
    end

    it 'refuses a released bundle' do
      collection_publication.update!(state: Publication::STATE_COMPLETED)

      expect(service.apply(id: paper.id, litype: 'citedOwn')[:error]).to match(/has been released/)
    end

    it 'refuses a reference without a DOI, a title or a URL' do
      expect(service.apply(litype: 'citedOwn', isbn: '978-3')[:error]).to match(/needs a DOI/)
    end

    it 'refuses an unknown reference' do
      expect(service.apply(id: 0, litype: 'citedOwn')[:error]).to match(/Unknown reference/)
    end

    it 'refuses a citation type DataCite has no relation for' do
      expect(service.apply(id: paper.id, litype: 'uncategorized')[:error]).to match(/Unknown citation type/)
    end

    it 'writes nothing when one submission fails' do
      allow(Literal).to receive(:create!).and_call_original
      allow(Literal).to receive(:create!).with(hash_including(element_id: reaction.id)).and_raise(StandardError, 'boom')

      expect(service.apply(id: paper.id, litype: 'citedOwn')[:error]).to eq('boom')
      expect(litypes_of(sample)).to be_empty
    end
  end

  describe '#remove' do
    it 'removes the reference from every submission' do
      cite(sample)
      cite(reaction, litype: 'referTo')

      result = service.remove(paper.id)

      expect(Literal.where(literature: paper)).to be_empty
      expect(result[:updated].map { |el| el[:id] }).to contain_exactly(sample.id, reaction.id)
      expect(result[:references]).to be_empty
    end

    it 'keeps the reference where DataCite metadata is already registered' do
      cite(sample)
      cite(reaction)
      reaction_pub.update!(state: Publication::STATE_DC_METADATA_UPLOADED)

      result = service.remove(paper.id)

      expect(litypes_of(reaction)).to eq(['citedOwn'])
      expect(result[:skipped].map { |el| el[:id] }).to eq([reaction.id])
    end

    it 'leaves the products under a reaction alone' do
      cite(product)

      service.remove(paper.id)

      expect(litypes_of(product)).to eq(['citedOwn'])
    end
  end
end
