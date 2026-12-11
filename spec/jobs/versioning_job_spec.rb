# frozen_string_literal: true

require 'rails_helper'

# `js: true` switches DatabaseCleaner to truncation: under the default
# transaction strategy the job's transaction only joins the test's own, so a
# rollback would never show.
RSpec.describe VersioningJob, :js do
  # The system user that shares each person's New Versions collection.
  let!(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) } # rubocop:disable RSpec/LetSetup
  let(:author) { create(:person) }
  let(:sample) { create(:sample, created_by: author.id) }

  before do
    stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'true'))
    Container.create_root_container(containable: sample) unless sample.container
    sample.tag.update!(
      taggable_data: (sample.tag.taggable_data || {}).merge(
        'publication' => { 'license' => 'CC BY', 'creators' => [] },
      ),
    )
  end

  def new_versions
    Sample.joins(:collections).where(collections: { id: author.versions_collection.id })
  end

  it 'creates the new version' do
    described_class.perform_now('samples', sample, nil, nil, nil, author, false)

    expect(new_versions.count).to eq(1)
    expect(sample.reload.tag.taggable_data['new_version']).to eq('id' => new_versions.first.id)
  end

  context 'when a step fails part-way' do
    before do
      allow_any_instance_of(Sample).to receive(:update_versions_tag).and_raise('boom') # rubocop:disable RSpec/AnyInstance
    end

    it 'leaves no trace of the new version' do
      expect do
        described_class.perform_now('samples', sample, nil, nil, nil, author, false)
      end.to raise_error('boom')

      expect(new_versions.count).to eq(0)
      expect(sample.reload.tag.taggable_data).not_to have_key('new_version')
    end
  end
end
