# frozen_string_literal: true

require 'rails_helper'
require 'rake'

Rails.application.load_tasks unless Rake::Task.task_defined?('doi:relink_registered')

describe RelinkRegisteredDois do
  let(:sample) { create(:sample) }
  let(:doi) { create(:doi, doiable: sample) }
  let!(:publication) { create(:publication, element: sample, doi: doi, state: Publication::STATE_COMPLETED) }

  # what the pre-fix check_doi left behind: the type cleared, the id kept
  before { doi.update_columns(doiable_type: nil) } # rubocop:disable Rails/SkipsModelValidations

  it 'picks the completed publication whose DOI belongs to nothing' do
    expect(described_class.candidates).to eq([publication])
  end

  it 'links the DOI back without touching its suffix', :aggregate_failures do
    suffix = doi.suffix

    expect(described_class.relink(publication, apply: true)).to eq([:relinked, ''])
    expect(Doi.find_by(doiable: sample)).to eq(doi)
    expect(doi.reload.suffix).to eq(suffix)
  end

  it 'marks it registered, so saving the element does not release it again' do
    described_class.relink(publication, apply: true)

    expect(sample.reload.doi_registered?(doi.reload)).to be(true)
  end

  it 'changes nothing in a dry run' do
    expect(described_class.relink(publication, apply: false)).to eq([:would_relink, ''])
    expect(doi.reload.doiable_type).to be_nil
  end

  context 'when the element has a DOI of its own' do
    before { create(:doi, doiable: sample) }

    it 'leaves it alone' do
      expect(described_class.relink(publication, apply: true).first).to eq(:skipped)
    end
  end

  context 'when the publication is scheme-only' do
    before { publication.update!(taggable_data: { 'scheme_only' => true }) }

    it 'skips it, its DOI never having been registered', :aggregate_failures do
      expect(described_class.relink(publication, apply: true).first).to eq(:skipped)
      expect(doi.reload).to have_attributes(doiable_type: nil, minted: false)
    end
  end

  context 'when the publication is still in review' do
    before { publication.update!(state: Publication::STATE_REVIEWED) }

    it 'leaves it to the review flow' do
      expect(described_class.candidates).to be_empty
    end
  end
end
