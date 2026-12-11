# frozen_string_literal: true

require 'rails_helper'

# A scheme-only submission reserves its DOIs under the scheme-only key, and leaves the DOI the
# original had reserved where it is, for a full submission of the original to use later.
describe Repo::Submission do
  let(:user) { create(:person) }
  let(:sample) { create(:sample, creator: user) }
  let(:copy) { create(:sample, creator: user, molecule: sample.molecule) }
  let(:analysis) do
    sample.analyses.first.tap { |a| a.update!(extended_metadata: { 'kind' => 'CHMO:0000593 | 1H NMR' }) }
  end
  let!(:reserved) { Doi.create_for_analysis!(analysis) }

  def duplicate(scheme_only:)
    submission = described_class.new(user_id: user.id, type: 'Reaction', id: 0, author_ids: [user.id],
                                     scheme_only: scheme_only)
    submission.instance_variable_set(:@publication_tag, {})
    submission.send(:duplicate_analyses, copy, [analysis.reload], submission.send(:doi_key, sample.molecule.inchikey))
    copy.reload.analyses.last.doi
  end

  it 'reserves a scheme-only DOI and keeps the original reservation' do
    doi = duplicate(scheme_only: true)

    expect(doi.suffix).to eq("scheme-only/#{sample.molecule.inchikey}/CHMO0000593")
    expect(analysis.reload.doi).to eq(reserved)
  end

  it 'moves the original reservation onto a full submission' do
    expect(duplicate(scheme_only: false)).to eq(reserved)
  end
end
