# frozen_string_literal: true

require 'rails_helper'

# The `chemdcat-linkml` CI job validates spec/fixtures/chemdcat_ap/*.jsonld
# against the upstream LinkML datamodel. Those fixtures are hand-maintained, so
# they can drift from what the services actually emit — and did: they advertised
# has_qualitative_attribute / has_quantitative_attribute that no analysis
# container can produce, while omitting creator/publisher/licence, which every
# real document carries. A green CI job therefore proved nothing about the code.
#
# These specs pin the fixtures to the service output so the two cannot diverge
# unnoticed again.
RSpec.describe 'ChemDCAT-AP fixture drift' do
  def fixture(name)
    JSON.parse(Rails.root.join('spec/fixtures/chemdcat_ap', name).read)
  end

  def key_paths(node, prefix = [])
    case node
    when Hash
      node.flat_map { |k, v| [(prefix + [k.to_s]).join('.')] + key_paths(v, prefix + [k.to_s]) }
    when Array
      node.flat_map { |v| key_paths(v, prefix) }
    else
      []
    end
  end

  describe 'the analysis fixture' do
    subject(:doc) { fixture('scd-nmr-hsqc.jsonld') }

    it 'is typed as the class the CI job validates it against' do
      expect(doc['@type']).to eq('SubstanceSampleCharacterizationDataset')
    end

    # Removed from the services because no analysis container in production
    # carries pulse_program/pulseSequence/temperature.
    it 'does not advertise attributes the service cannot emit' do
      paths = key_paths(doc)
      expect(paths).not_to include(a_string_matching(/has_qualitative_attribute/))
      expect(paths).not_to include(a_string_matching(/has_quantitative_attribute/))
    end

    it 'pins the vendored context version the services emit' do
      expect(doc['@context']).to eq(JsonLd::ChemDcatApService::CONTEXT_URL)
    end
  end

  describe 'the reaction fixture' do
    subject(:doc) { fixture('rmd-synthesis.jsonld') }

    it 'is typed as the class the CI job validates it against' do
      expect(doc['@type']).to eq('ReactionMonitoringDataset')
    end

    it 'expresses molar equivalent without a percentage unit' do
      equivalents = doc.dig('is_about_activity', 0)
                       .values_at('used_starting_material', 'used_reactant').compact.flatten
                       .flat_map { |n| n['has_molar_equivalent'] || [] }
      expect(equivalents).not_to be_empty
      expect(equivalents.map { |e| e['unit'] })
        .to all(eq(JsonLd::QudtUnits::UNIT[:unitless]))
    end

    it 'uses an ISO 8601 duration the parser can actually produce' do
      duration = doc.dig('is_about_activity', 0, 'has_duration')
      next if duration.nil?

      expect(duration).to match(/\AP(?:\d+[YMWD])*(?:T(?:\d+(?:\.\d+)?[HMS])+)?\z/)
    end
  end

  # The fixtures used to omit exactly the slots most likely to break LinkML
  # validation, so the CI job never exercised them. They now carry the agent
  # and licence shapes the services emit, in the shapes the schema defines.
  describe 'coverage of the slots the services actually emit' do
    %w[scd-nmr-hsqc.jsonld rmd-synthesis.jsonld].each do |name|
      context name do
        subject(:doc) { fixture(name) }

        it_behaves_like 'a fully typed ChemDCAT-AP graph' do
          let(:result) { doc }
        end

        it 'exercises creator, publisher and the distribution' do
          expect(%w[creator publisher dataset_distribution] - doc.keys).to be_empty
        end

        # creator/publisher have range Agent, whose only required slot is
        # `name` (itself multivalued); publisher is single-valued.
        it 'shapes creator and publisher as Agents' do
          expect(doc['creator']).to all(include('name' => be_an(Array)))
          expect(doc['publisher']).to include('name' => be_an(Array))
          expect(doc['publisher']).not_to be_an(Array)
        end

        # `licence` is not a slot on Dataset; it belongs to Distribution.
        it 'keeps licence off the dataset root and on the distribution' do
          expect(doc).not_to have_key('licence')
          expect(doc.dig('dataset_distribution', 0, 'licence', 'id')).to be_present
        end

        it 'emits no schema.org or DataCite keys' do
          json = doc.to_json
          %w[familyName givenName logo rightsURI rightsName schemeURI].each do |key|
            expect(json).not_to include(key)
          end
        end
      end
    end
  end
end
