# frozen_string_literal: true

require 'rails_helper'

describe Repo::EmbargoAuthors do
  let!(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }
  let(:submitter) { create(:person, first_name: 'Sylvia', last_name: 'Schroen') }
  let(:new_author) { create(:person, first_name: 'Jonas', last_name: 'Schaefer') }
  let(:old_affiliation) { Affiliation.create!(organization: 'Old Institute', country: 'Germany') }
  let(:new_affiliation) do
    Affiliation.create!(organization: 'Ulm University', country: 'Germany', ror_id: '032000t02')
  end

  let(:collection) { create(:collection, user_id: chemotion.id, label: 'SV_2026-08-26') }
  let!(:collection_publication) do
    create(:publication, element: collection, element_type: 'Collection', state: 'pending',
                         published_by: submitter.id, taggable_data: { 'label' => collection.label })
  end

  let(:sample) { create(:sample) }
  let!(:root) do
    create(:publication, element: sample, element_type: 'Sample', state: 'pending',
                         published_by: submitter.id, taggable_data: original_tag)
  end
  # An analysis publication: its own DOI is minted from a copy of the same blob.
  let!(:analysis) do
    create(:publication, element_type: 'Container', state: 'pending', parent: root,
                         published_by: submitter.id, taggable_data: original_tag)
  end

  before { CollectionsSample.create!(collection: collection, sample: sample) }

  # The blob a submission carries: one author, and the submitter as its contributor.
  # A method, not a `let`: it only shapes the fixture and does not need memoising.
  def original_tag
    {
      'creators' => [{ 'id' => submitter.id, 'name' => submitter.name,
                       'affiliationIds' => [old_affiliation.id] }],
      'author_ids' => [submitter.id],
      'affiliation_ids' => [[old_affiliation.id]],
      'affiliations' => { old_affiliation.id.to_s => old_affiliation.output_full },
      'contributors' => { 'id' => submitter.id, 'name' => submitter.name,
                          'affiliationIds' => [old_affiliation.id] },
      'license' => 'CC BY',
    }
  end

  def apply(creators = [{ 'id' => new_author.id, 'affiliationIds' => [new_affiliation.id] }])
    described_class.new(collection, creators, submitter).apply
  end

  it 'replaces the author list of every submission in the bundle' do
    apply

    expect(root.reload.taggable_data['creators'].pluck('id')).to eq([new_author.id])
    expect(root.taggable_data['author_ids']).to eq([new_author.id])
  end

  it 'reports the submissions it wrote' do
    result = apply

    expect(result[:error]).to be_nil
    expect(result[:updated].map { |el| el[:id] }).to eq([sample.id])
  end

  it 'rewrites the descendants, whose DOIs are minted from their own copy of the blob' do
    apply

    expect(analysis.reload.taggable_data['creators'].pluck('id')).to eq([new_author.id])
  end

  it 'rewrites the element tag, the copy the review UI and the bundle metadata read' do
    apply

    tag = ElementTag.find_by(taggable_id: sample.id, taggable_type: 'Sample')
    expect(tag.taggable_data['publication']['creators'].pluck('id')).to eq([new_author.id])
  end

  it 'rebuilds the affiliation maps from the affiliation rows' do
    apply

    data = root.reload.taggable_data
    expect(data['creators'].first['affiliations']).to eq([new_affiliation.output_full])
    expect(data['affiliations']).to include(new_affiliation.id.to_s => new_affiliation.output_full)
    expect(data['rors']).to include(new_affiliation.id.to_s => '032000t02')
  end

  it 'keeps the contributor of each submission and its affiliation' do
    apply

    data = root.reload.taggable_data
    expect(data['contributors']['id']).to eq(submitter.id)
    expect(data['affiliations']).to have_key(old_affiliation.id.to_s)
    expect(data['affiliation_ids']).to contain_exactly(new_affiliation.id, old_affiliation.id)
  end

  it 'leaves everything that is not the author list alone' do
    apply

    expect(root.reload.taggable_data['license']).to eq('CC BY')
  end

  it 'keeps the stored label of the contributor affiliation' do
    stored = { old_affiliation.id.to_s => 'Old Institute, as submitted' }
    root.update!(taggable_data: original_tag.merge('affiliations' => stored))

    apply

    expect(root.reload.taggable_data['affiliations']).to include(stored)
  end

  it 'refreshes the bundle metadata so the header agrees with its submissions' do
    apply

    expect(collection_publication.reload.taggable_data['creators'].pluck('id')).to eq([new_author.id])
  end

  it 'skips a submission whose DataCite metadata is already registered' do
    root.update!(state: Publication::STATE_DC_METADATA_UPLOADED)

    result = apply

    expect(result[:updated]).to be_empty
    expect(result[:skipped].map { |el| el[:state] }).to eq(['dc_metadata_uploaded'])
    expect(root.reload.taggable_data['creators'].pluck('id')).to eq([submitter.id])
  end

  it 'refuses a released bundle' do
    collection_publication.update!(state: Publication::STATE_COMPLETED)

    expect(apply[:error]).to match(/has been released/)
  end

  it 'refuses an empty author list' do
    expect(apply([])[:error]).to match(/At least one author/)
  end

  it 'refuses an author that does not exist' do
    expect(apply([{ 'id' => 0 }])[:error]).to match(/Unknown author/)
  end

  it 'refuses an affiliation that does not exist' do
    expect(apply([{ 'id' => new_author.id, 'affiliationIds' => [0] }])[:error])
      .to match(/Unknown affiliation/)
  end

  it 'refuses the same author twice' do
    expect(apply([{ 'id' => new_author.id }, { 'id' => new_author.id }])[:error])
      .to match(/listed twice/)
  end

  describe 'applying the contributor affiliations' do
    # Memoised by hand: the outer group already uses up the `let` budget.
    def someone_else
      @someone_else ||= create(:person, first_name: 'Mira', last_name: 'Hoffmann')
    end

    def apply_contributor(contributor = { 'id' => submitter.id, 'affiliationIds' => [new_affiliation.id] },
                          creators: nil)
      described_class.new(collection, creators, submitter, contributor: contributor).apply
    end

    def tag_publication(id, type)
      ElementTag.find_or_create_by(taggable_id: id, taggable_type: type)
                .update!(taggable_data: { 'publication' => original_tag })
    end

    it 'applies them to the contributor of every submission and its descendants' do
      apply_contributor

      expect(root.reload.taggable_data['contributors']['affiliationIds']).to eq([new_affiliation.id])
      expect(analysis.reload.taggable_data['contributors']['affiliationIds']).to eq([new_affiliation.id])
    end

    it 'keeps the person and takes the labels from the affiliation rows' do
      root.update!(taggable_data: original_tag.deep_merge('contributors' => { 'name' => 'S. Schroen' }))

      apply_contributor

      contributor = root.reload.taggable_data['contributors']
      expect(contributor).to include('id' => submitter.id, 'name' => 'S. Schroen')
      expect(contributor['affiliations']).to eq([new_affiliation.output_full])
      expect(root.taggable_data['rors']).to include(new_affiliation.id.to_s => '032000t02')
    end

    it 'rewrites the element tags, including the one of the collection that wins the refresh' do
      tag_publication(sample.id, 'Sample')
      tag_publication(collection.id, 'Collection')

      apply_contributor

      sample_tag = ElementTag.find_by(taggable_id: sample.id, taggable_type: 'Sample')
      col_tag = ElementTag.find_by(taggable_id: collection.id, taggable_type: 'Collection')
      expect(sample_tag.taggable_data['publication']['contributors']['affiliationIds']).to eq([new_affiliation.id])
      expect(col_tag.taggable_data['publication']['contributors']['affiliationIds']).to eq([new_affiliation.id])
      expect(collection_publication.reload.taggable_data['contributors']['affiliationIds'])
        .to eq([new_affiliation.id])
    end

    it 'leaves a submission deposited by someone else as it is' do
      result = apply_contributor({ 'id' => someone_else.id, 'affiliationIds' => [new_affiliation.id] })

      expect(root.reload.taggable_data['contributors'])
        .to include('id' => submitter.id, 'affiliationIds' => [old_affiliation.id])
      expect(result[:updated]).to be_empty
      expect(result[:kept_contributor].map { |el| el[:id] }).to eq([sample.id])
    end

    # Id 0 is what a missing id reads as (`nil.to_i`).
    it 'leaves a submission without a contributor as it is' do
      root.update!(taggable_data: original_tag.merge('contributors' => {}))

      result = apply_contributor({ 'id' => 0, 'affiliationIds' => [new_affiliation.id] })

      expect(root.reload.taggable_data['contributors']).to eq({})
      expect(result[:kept_contributor].map { |el| el[:id] }).to eq([sample.id])
    end

    it 'still replaces the author list of a submission deposited by someone else' do
      result = apply_contributor({ 'id' => someone_else.id, 'affiliationIds' => [new_affiliation.id] },
                                 creators: [{ 'id' => new_author.id }])

      data = root.reload.taggable_data
      expect(data['creators'].pluck('id')).to eq([new_author.id])
      expect(data['contributors']).to include('id' => submitter.id, 'affiliationIds' => [old_affiliation.id])
      expect(result[:kept_contributor].map { |el| el[:id] }).to eq([sample.id])
    end

    it 'keeps the author list and its affiliation' do
      apply_contributor

      data = root.reload.taggable_data
      expect(data['creators'].pluck('id')).to eq([submitter.id])
      expect(data['affiliation_ids']).to contain_exactly(old_affiliation.id, new_affiliation.id)
    end

    # The DataCite <affiliation> of each author is read from these maps, not from the author.
    it 'keeps the stored label of the author affiliation and adds no ROR to it' do
      stored = { old_affiliation.id.to_s => 'Old Institute, as submitted' }
      root.update!(taggable_data: original_tag.merge('affiliations' => stored))
      old_affiliation.update!(ror_id: '04t3en479')

      apply_contributor

      data = root.reload.taggable_data
      expect(data['affiliations']).to include(stored)
      expect(data['rors']).not_to have_key(old_affiliation.id.to_s)
    end

    # The usual case: the contributor is the submitter, who is also an author of the same institute.
    it 'keeps the stored label of an affiliation the contributor shares with an author' do
      stored = { old_affiliation.id.to_s => 'Old Institute, as submitted' }
      root.update!(taggable_data: original_tag.merge('affiliations' => stored))
      old_affiliation.update!(ror_id: '04t3en479')

      apply_contributor({ 'id' => submitter.id, 'affiliationIds' => [old_affiliation.id, new_affiliation.id] })

      data = root.reload.taggable_data
      expect(data['affiliations']).to include(stored)
      expect(data['rors']).not_to have_key(old_affiliation.id.to_s)
      # What the templates print for the contributor when the blob has no RORs.
      expect(data['contributors']['affiliations']).to eq(['Old Institute, as submitted', new_affiliation.output_full])
    end

    # save_repo_authors stores the label map the browser sends, which can hold a blank or a null.
    it 'fills in a blank stored label from the affiliation row' do
      root.update!(taggable_data: original_tag.merge('affiliations' => { old_affiliation.id.to_s => '' }))

      apply_contributor({ 'id' => submitter.id, 'affiliationIds' => [old_affiliation.id] })

      data = root.reload.taggable_data
      expect(data['affiliations'][old_affiliation.id.to_s]).to eq(old_affiliation.output_full)
      expect(data['contributors']['affiliations']).to eq([old_affiliation.output_full])
    end

    it 'replaces the author list and applies the contributor affiliations together' do
      apply_contributor(creators: [{ 'id' => new_author.id }])

      data = root.reload.taggable_data
      expect(data['creators'].pluck('id')).to eq([new_author.id])
      expect(data['contributors']).to include('id' => submitter.id, 'affiliationIds' => [new_affiliation.id])
      expect(data['affiliation_ids']).to eq([new_affiliation.id])
    end

    it 'says what it applied' do
      expect(apply_contributor[:message]).to eq('Contributor affiliations applied to 1 submission.')
      expect(apply_contributor(creators: [{ 'id' => new_author.id }])[:message])
        .to eq('Author list and contributor affiliations applied to 1 submission.')
      expect(apply_contributor({ 'id' => someone_else.id })[:message])
        .to eq('Contributor affiliations applied to 0 submissions, 1 kept its own contributor.')
    end

    # A submission that keeps its contributor still takes the author list, so the counts differ.
    it 'counts the halves apart when a submission kept its own contributor' do
      message = apply_contributor({ 'id' => someone_else.id }, creators: [{ 'id' => new_author.id }])[:message]

      expect(message).to eq('Author list applied to 1 submission, contributor affiliations to 0, ' \
                            '1 kept its own contributor.')
    end

    it 'refuses an affiliation that does not exist' do
      expect(apply_contributor({ 'id' => submitter.id, 'affiliationIds' => [0] })[:error])
        .to match(/Unknown affiliation/)
    end

    it 'refuses a request that applies nothing' do
      expect(apply_contributor(nil)[:error]).to match(/Nothing to apply/)
    end
  end

  it 'writes nothing when one submission fails' do
    allow(ElementTag).to receive(:find_or_create_by).and_raise(StandardError, 'boom')

    expect(apply[:error]).to eq('boom')
    expect(root.reload.taggable_data['creators'].pluck('id')).to eq([submitter.id])
  end
end
