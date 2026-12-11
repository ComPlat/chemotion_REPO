# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Repo::VersionHandler do
  # The system user that shares each person's New Versions collection.
  let!(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }
  let(:author) { create(:person) }
  let(:public_collection) { create(:collection, user_id: chemotion.id, label: 'Public') }
  let(:reaction) { create(:reaction, created_by: author.id) }

  before do
    stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'true', 'PUBLIC_COLL_ID' => public_collection.id.to_s))
    Container.create_root_container(containable: reaction) unless reaction.container
    reaction.tag.update!(
      taggable_data: (reaction.tag.taggable_data || {}).merge(
        'publication' => { 'license' => 'CC BY', 'creators' => [] },
      ),
    )
  end

  describe '.create_new_reactions_version' do
    context 'when the published reaction has no SVG file' do
      before { reaction.update_columns(reaction_svg_file: nil) } # rubocop:disable Rails/SkipsModelValidations

      it 'still creates the new version' do
        new_reaction = described_class.create_new_reactions_version(reaction, nil, false, author)

        expect(new_reaction).to be_persisted
        expect(reaction.reload.tag.taggable_data['new_version']).to eq('id' => new_reaction.id)
      end
    end
  end
end
