# frozen_string_literal: true

require 'rails_helper'
require 'rake'

Rails.application.load_tasks unless Rake::Task.task_defined?('publications:backfill_mixture_components')

# The backfill writes onto published records, so what it must get right is *which* copy each set
# of components lands on. It resolves a copy positionally, then refuses to write unless the
# original's own tag['public_sample'] points back at that same copy.
describe PublishedMixtureComponents do
  let(:submitter) { create(:person) }
  let(:placeholder) { create(:molecule, molecular_weight: 194.59132320000003) }

  let(:reference_properties) do
    {
      'molecule_id' => create(:molecule).id,
      'reference' => true,
      'purity' => 1,
      'relative_molecular_weight' => 981.1196290333334,
    }
  end

  let(:original_sample) do
    create(:sample, creator: submitter, sample_type: Sample::SAMPLE_TYPE_MIXTURE, molecule: placeholder)
  end

  let(:copied_sample) do
    create(:sample, creator: submitter, sample_type: Sample::SAMPLE_TYPE_MIXTURE, molecule: placeholder)
  end

  let(:original_reaction) { create(:reaction) }
  let(:copied_reaction) { create(:reaction) }
  let(:publication_state) { 'pending' }

  # What tag_as_published writes on the submitted original: the id of the copy it became.
  def tag_original_as_published_into(sample_id)
    tag = original_sample.tag
    tag.update!(taggable_data: (tag.taggable_data || {}).merge('public_sample' => sample_id))
  end

  before do
    create(:component, sample: original_sample, name: 'reference', position: 0,
                       component_properties: reference_properties)
    create(:reactions_starting_material_sample, reaction: original_reaction, sample: original_sample,
                                                reference: true, position: 0)
    create(:reactions_starting_material_sample, reaction: copied_reaction, sample: copied_sample,
                                                reference: true, position: 0)
    tag_original_as_published_into(copied_sample.id)
    create(:publication, element: copied_reaction, original_element: original_reaction,
                         state: publication_state, published_by: submitter.id)
  end

  def run(apply: true)
    reporter = described_class::Reporter.new(apply: apply)
    described_class::Runner.new(apply: apply, reporter: reporter).run
  end

  describe 'a published reaction whose mixture lost its components' do
    it 'restores them onto the repository copy' do
      run

      expect(copied_sample.reload.components.count).to eq(1)
    end

    it 'restores the properties the molar mass is read from' do
      run

      expect(copied_sample.reload.components.first.component_properties)
        .to include('relative_molecular_weight' => 981.1196290333334, 'reference' => true)
    end

    it 'leaves the submitted original alone' do
      run

      expect(original_sample.reload.components.count).to eq(1)
    end

    it 'writes nothing on a dry run' do
      run(apply: false)

      expect(copied_sample.reload.components).to be_empty
    end

    it 'does not duplicate components when run twice' do
      run
      run

      expect(copied_sample.reload.components.count).to eq(1)
    end
  end

  describe 'when the tag disagrees with the positional match' do
    before { tag_original_as_published_into(copied_sample.id + 1_000) }

    it 'refuses to write' do
      run

      expect(copied_sample.reload.components).to be_empty
    end
  end

  describe 'a completed publication' do
    let(:publication_state) { Publication::STATE_COMPLETED }

    it 'is left alone by default, because its DOI is registered' do
      run

      expect(copied_sample.reload.components).to be_empty
    end

    it 'is backfilled when INCLUDE_COMPLETED is set' do
      ENV['INCLUDE_COMPLETED'] = 'true'
      run
      ENV.delete('INCLUDE_COMPLETED')

      expect(copied_sample.reload.components.count).to eq(1)
    end
  end

  describe 'a copy that already carries its components' do
    before do
      create(:component, sample: copied_sample, name: 'reference', position: 0,
                         component_properties: reference_properties)
    end

    it 'is not touched' do
      run

      expect(copied_sample.reload.components.count).to eq(1)
    end
  end

  describe 'a published sample submitted on its own' do
    let(:standalone_copy) do
      create(:sample, creator: submitter, sample_type: Sample::SAMPLE_TYPE_MIXTURE, molecule: placeholder)
    end

    before do
      tag_original_as_published_into(standalone_copy.id)
      create(:publication, element: standalone_copy, original_element: original_sample,
                           state: 'pending', published_by: submitter.id)
    end

    it 'is backfilled from its own publication, without a reaction' do
      run

      expect(standalone_copy.reload.components.count).to eq(1)
    end
  end
end
