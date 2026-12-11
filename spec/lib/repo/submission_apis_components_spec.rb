# frozen_string_literal: true

require 'rails_helper'

# A mixture's real molar mass lives on its components as relative_molecular_weight;
# the sample's own molecule is only a placeholder. `sample.dup` copies the samples
# row alone, so submissions used to publish a mixture with no components at all --
# and the repository then fell back to the placeholder weight, showing equivalents
# off by relative_molecular_weight / molecular_weight.
describe Repo::SubmissionApis do
  let(:placeholder_molecule) { create(:molecule, molecular_weight: 194.59132320000003) }

  let(:mixture) do
    create(:sample, sample_type: Sample::SAMPLE_TYPE_MIXTURE, molecule: placeholder_molecule,
                    target_amount_value: 0, target_amount_unit: 'g',
                    real_amount_value: 0.9379503653558666, real_amount_unit: 'g',
                    purity: 1, molarity_value: 0)
  end

  let(:reference_properties) do
    {
      'molecule_id' => create(:molecule).id,
      'reference' => true,
      'purity' => 1,
      'relative_molecular_weight' => 981.1196290333334,
      'amount_mol' => 0.000956,
    }
  end

  describe '.duplicate_components' do
    let(:copy) { create(:sample) }

    before do
      create(:component, sample: mixture, name: 'reference', position: 0,
                         component_properties: reference_properties)
      mixture.reload
    end

    it 'copies every component onto the new sample' do
      described_class.duplicate_components(copy, mixture)

      expect(copy.reload.components.count).to eq(1)
    end

    it 'carries the properties the molar mass is read from' do
      described_class.duplicate_components(copy, mixture)

      expect(copy.reload.components.first.component_properties)
        .to include('relative_molecular_weight' => 981.1196290333334, 'reference' => true)
    end

    it 'carries name and position' do
      described_class.duplicate_components(copy, mixture)
      component = copy.reload.components.first

      expect([component.name, component.position]).to eq(['reference', 0])
    end

    it 'leaves the original components where they are' do
      described_class.duplicate_components(copy, mixture)

      expect(mixture.reload.components.count).to eq(1)
    end

    it 'does nothing for a sample that carries no components' do
      plain = create(:sample)

      expect { described_class.duplicate_components(copy, plain) }
        .not_to(change { copy.reload.components.count })
    end

    it 'copes with a missing original' do
      expect { described_class.duplicate_components(copy, nil) }.not_to raise_error
    end
  end

  # duplicate_sample is what a Sample submission -- and every sample of a Reaction
  # submission -- actually copies into the pending/review collections.
  describe 'the copy Repo::Submission#duplicate_sample writes' do
    let(:user) { create(:person) }

    let(:submission) do
      Repo::Submission.new(
        user_id: user.id,
        type: 'Sample',
        id: mixture.id,
        author_ids: [user.id],
        analyses_ids: [],
        license: 'CC BY-SA',
      )
    end

    let(:new_sample) { submission.send(:duplicate_sample, mixture, Container.none) }

    # pending_collection is shared from the system user, and the sharing only happens
    # for users created once that user exists -- so seed it before `user` is built.
    before do
      User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil))
      mixture.update!(created_by: user.id)
      create(:component, sample: mixture, name: 'reference', position: 0,
                         component_properties: reference_properties)
      mixture.reload
    end

    it 'carries the mixture components into the repository' do
      expect(new_sample.reload.components.count).to eq(1)
    end

    it 'reads the same moles as the submitted sample, not the placeholder weight' do
      expect(new_sample.reload.mixture_amount_mmol(:real))
        .to be_within(1e-9).of(mixture.mixture_amount_mmol(:real))
    end

    # nil is what sends Reactable#material_amount_mmol to amount_mmol, i.e. to the
    # placeholder molecule's 194.59 g/mol -- the equivalents that were 5.04x off.
    it 'gives Reactable a usable number instead of the nil that triggers the fallback' do
      expect(new_sample.reload.mixture_amount_mmol(:real)).not_to be_nil
    end
  end
end
