# frozen_string_literal: true

require 'rails_helper'

RSpec.describe JsonLd::ChemDcatApReactionService do
  before(:all) do
    skip 'Publication factory not available' unless FactoryBot.factories.registered?(:publication)
  end

  # Production shape of Publication#rights_data.
  let(:rights_data) do
      {
        schemeURI: 'https://spdx.org/licenses/',
        rightsIdentifierScheme: 'SPDX',
        rightsIdentifier: 'CC-BY-SA-4.0',
        rightsURI: 'http://creativecommons.org/licenses/by-sa/4.0/',
        rightsName: 'Attribution-ShareAlike 4.0 International (CC BY-SA 4.0)',
      }
  end

  let(:starting_molecule) do
    instance_double(
      Molecule,
      cano_smiles: 'Brc1ccccc1F',
      inchikey: 'QTBSBXVTEAMEQO-UHFFFAOYSA-N',
      inchistring: 'InChI=1S/C6H4BrF/c7-5-3-1-2-4-6(5)8/h1-4H',
      sum_formular: 'C6H4BrF',
      molecular_weight: 174.999,
      iupac_name: '1-bromo-2-fluorobenzene',
    )
  end

  let(:reactant_molecule) do
    instance_double(
      Molecule,
      cano_smiles: 'CCCC[Li]',
      inchikey: 'MTAZNLWOLGHBHU-UHFFFAOYSA-N',
      inchistring: nil,
      sum_formular: 'C4H9Li',
      molecular_weight: 64.06,
      iupac_name: 'butyllithium',
    )
  end

  let(:product_molecule) do
    instance_double(
      Molecule,
      cano_smiles: 'O=P(c1ccccc1F)(c1ccccc1)c1ccccc1',
      inchikey: 'MTSVGCFANKMACF-UHFFFAOYSA-N',
      inchistring: nil,
      sum_formular: 'C18H14FOP',
      molecular_weight: 296.28,
      iupac_name: '1-diphenylphosphoryl-2-fluorobenzene',
    )
  end

  let(:starting_sample) { build_sample(11_001, starting_molecule, name: '1-bromo-2-fluorobenzene') }
  let(:reactant_sample) { build_sample(11_002, reactant_molecule, name: 'n-BuLi', molarity_value: 2.5) }
  let(:product_sample)  { build_sample(11_003, product_molecule, name: '1-diphenylphosphoryl-2-fluorobenzene') }

  def build_sample(id, molecule, name:, molarity_value: 0.0)
    instance_double(
      Sample,
      id: id,
      name: name,
      short_label: "S-#{id}",
      preferred_label: name,
      molecule: molecule,
      density: 0.0,
      molarity_value: molarity_value,
      detect_amount_type: { 'value' => 1.0, 'unit' => 'g' },
      amount_mol: 0.005,
    )
  end

  def build_join(sample, equivalent: 1.0, scheme_yield: nil)
    double(sample: sample, equivalent: equivalent, scheme_yield: scheme_yield)
  end

  # Baseline reaction attributes, so a variant can override just one of them.
  def reaction_attributes
    {
      id: 56_408,
      duration: '16 Hour(s)',
      status: 'Successful',
      rinchi_string: '1.00.1S/...placeholder.../d+',
      rinchi_long_key: 'SA-FUHFF-XGRJZXREYAXTGV-UHFFFAOYSA-N',
      rinchi_short_key: 'SA-FUHFF-SCESBIRHVX-MTSVGCFANK-IWBUMUHRPY-NUHFF-NUHFF-NUHFF-ZZZ',
      rinchi_web_key: 'BOMQVCJFVRPGKEKDX-NUHFFFADPSCTJSA',
      plain_text_description: 'Synthesis of phosphine oxide via lithiation and oxidation.',
      reactions_starting_material_samples: [build_join(starting_sample, equivalent: 1.085)],
      reactions_reactant_samples: [build_join(reactant_sample, equivalent: 1.183)],
      reactions_solvent_samples: [],
      reactions_product_samples: [build_join(product_sample, equivalent: 0.86, scheme_yield: nil)],
    }
  end

  # Serializes a reaction variant and returns its ChemicalReaction activity.
  def activity_for(**overrides)
    pub = create(:publication, element_type: 'Reaction', state: 'completed')
    allow(pub).to receive(:element).and_return(instance_double(Reaction, **reaction_attributes.merge(overrides)))
    allow(pub).to receive(:doi).and_return(reaction_doi)
    allow(pub).to receive(:rights_data).and_return(rights_data)
    allow(pub).to receive(:taggable_data).and_return({ 'creators' => [{ 'name' => 'Ada Lovelace' }] })
    described_class.for(pub).call[:is_about_activity].first
  end

  let(:reaction) do
    instance_double(
      Reaction,
      id: 56_408,
      duration: '16 Hour(s)',
      status: 'Successful',
      rinchi_string: '1.00.1S/...placeholder.../d+',
      rinchi_long_key: 'SA-FUHFF-XGRJZXREYAXTGV-UHFFFAOYSA-N',
      rinchi_short_key: 'SA-FUHFF-SCESBIRHVX-MTSVGCFANK-IWBUMUHRPY-NUHFF-NUHFF-NUHFF-ZZZ',
      rinchi_web_key: 'BOMQVCJFVRPGKEKDX-NUHFFFADPSCTJSA',
      plain_text_description: 'Synthesis of phosphine oxide via lithiation and oxidation.',
      reactions_starting_material_samples: [build_join(starting_sample, equivalent: 1.085)],
      reactions_reactant_samples: [build_join(reactant_sample, equivalent: 1.183)],
      reactions_solvent_samples: [],
      reactions_product_samples: [build_join(product_sample, equivalent: 0.86, scheme_yield: nil)],
    )
  end

  let(:reaction_doi) { instance_double('Doi', full_doi: '10.14272/reaction/CRR-56408', suffix: 'reaction/CRR-56408') }

  let(:reaction_publication) do
    pub = create(:publication, element_type: 'Reaction', state: 'completed')
    allow(pub).to receive(:element).and_return(reaction)
    allow(pub).to receive(:doi).and_return(reaction_doi)
    allow(pub).to receive(:rights_data).and_return(rights_data)
    allow(pub).to receive(:taggable_data).and_return({ 'creators' => [{ 'name' => 'Ada Lovelace' }] })
    pub
  end

  subject(:result) { described_class.for(reaction_publication).call }

  describe '#call' do
    it_behaves_like 'a fully typed ChemDCAT-AP graph'

    it 'emits a ReactionMonitoringDataset typed at v0.1.0rc3' do
      expect(result[:'@type']).to eq('ReactionMonitoringDataset')
      expect(result[:'@context']).to eq(described_class::CONTEXT_URL)
    end

    it 'serializes the dataset id from the reaction DOI' do
      expect(result[:id]).to eq('doi:10.14272/reaction/CRR-56408')
    end

    it 'includes a was_generated_by ReactionMonitoring stub linking to the reaction activity' do
      monitoring = result[:was_generated_by].first
      expect(monitoring[:id]).to eq('doi:10.14272/reaction/CRR-56408#Monitoring')
      expect(monitoring[:evaluated_activity].first[:id])
        .to eq("https://www.chemotion-repository.net/pid/#{reaction_publication.id}")
    end

    # The DOI is the dataset about the reaction; sharing it merged the two into
    # one node typed as both dcat:Dataset and ChemicalReaction.
    it 'identifies the reaction by its Chemotion PID, not by the dataset DOI' do
      activity = result[:is_about_activity].first
      expect(activity[:id]).to eq("https://www.chemotion-repository.net/pid/#{reaction_publication.id}")
      expect(activity[:title]).to eq(["Chemotion Repository synthesis CRR-#{reaction_publication.id}"])
    end

    describe 'is_about_activity → ChemicalReaction' do
      let(:activity) { result[:is_about_activity].first }

      it 'is rdf-typed as planned synthesis' do
        expect(activity[:rdf_type]).to eq(described_class::PLANNED_SYNTHESIS_TERM)
      end

      it 'includes RInChI identifiers and reaction status as qualitative attributes' do
        titles = activity[:has_qualitative_attribute].map { |a| a[:title] }
        expect(titles).to include('RInChI', 'Long-RInChIKey', 'Short-RInChIKey', 'Web-RInChIKey', 'Status')
      end

      it 'tags identifier attributes with IAO:0020000' do
        rinchi = activity[:has_qualitative_attribute].find { |a| a[:title] == 'RInChI' }
        expect(rinchi[:rdf_type]).to eq(described_class::IDENTIFIER_TERM)
      end

      it 'serializes starting materials with role-prefixed ids and CHEBI:59999 typing' do
        sm = activity[:used_starting_material].first
        expect(sm[:id]).to eq("https://www.chemotion-repository.net/pid/#{reaction_publication.id}#StartMat-1")
        expect(sm[:title]).to eq('StartMat-1: 1-bromo-2-fluorobenzene')
        expect(sm[:rdf_type]).to eq(described_class::CHEMICAL_SUBSTANCE_TERM)
      end

      # The role node is already a fragment of the reaction PID; an IRI takes
      # only one '#'.
      it 'suffixes the compound id without a second fragment' do
        sm = activity[:used_starting_material].first
        expect(sm[:composed_of].first[:id]).to eq("#{sm[:id]}_EvaluatedCompound")
      end

      it 'emits has_amount in mmol from amount_mol' do
        sm = activity[:used_starting_material].first
        amount = sm[:has_amount].first
        expect(amount[:has_quantity_type]).to eq(JsonLd::QudtUnits::QK[:amount_of_substance])
        expect(amount[:unit]).to eq(JsonLd::QudtUnits::UNIT[:millimol])
        expect(amount[:value]).to eq(5.0)
      end

      it 'emits has_mass for samples with target_amount_unit=g' do
        sm = activity[:used_starting_material].first
        expect(sm[:has_mass].first[:unit]).to eq(JsonLd::QudtUnits::UNIT[:milligram])
      end

      it 'emits has_concentration for reactants with molarity_value' do
        reactant = activity[:used_reactant].first
        expect(reactant[:has_concentration].first[:value]).to eq(2.5)
      end

      it 'emits has_molar_equivalent from reactions_sample.equivalent' do
        sm = activity[:used_starting_material].first
        expect(sm[:has_molar_equivalent].first[:value]).to eq(1.085)
      end

      it 'emits has_yield in percent from the product equivalent' do
        y = activity[:has_yield].first
        expect(y[:type]).to eq(described_class::YIELD_TERM)
        expect(y[:unit]).to eq(JsonLd::QudtUnits::UNIT[:percent])
        expect(y[:value]).to eq(86.0)
      end

      it 'converts the free-text duration Chemotion actually stores to ISO 8601' do
        expect(activity[:has_duration]).to eq('PT16H')
      end
    end

    describe 'composed_of ChemicalEntity' do
      it 'reuses LinkML-shaped chemical identifiers' do
        sm = result[:is_about_activity].first[:used_starting_material].first
        entity = sm[:composed_of].first
        expect(entity[:'@type']).to eq('ChemicalEntity')
        expect(entity[:inchikey].first[:value]).to eq('QTBSBXVTEAMEQO-UHFFFAOYSA-N')
        expect(entity[:has_molar_mass].first[:has_quantity_type]).to eq(JsonLd::QudtUnits::QK[:molar_mass])
      end
    end
  end

  describe 'unsupported element types' do
    let(:container_publication) { create(:publication, element_type: 'Container', state: 'completed') }

    it 'raises UnsupportedElementTypeError for Container' do
      expect { described_class.for(container_publication).call }
        .to raise_error(described_class::UnsupportedElementTypeError)
    end
  end

  describe 'yield and molar equivalent' do
    # RepoReaction::Overrides#yield_amount: equivalent wins when set, else
    # scheme_yield. Reading scheme_yield alone dropped the yield for ~97% of
    # published products.
    it 'reads the yield from equivalent when it is set' do
      activity = activity_for(reactions_product_samples: [build_join(product_sample, equivalent: 0.86)])
      expect(activity[:has_yield].first[:value]).to eq(86.0)
    end

    it 'falls back to scheme_yield when equivalent is absent' do
      join = build_join(product_sample, equivalent: nil, scheme_yield: 0.42)
      expect(activity_for(reactions_product_samples: [join])[:has_yield].first[:value]).to eq(42.0)
    end

    it 'falls back to scheme_yield when equivalent is zero' do
      join = build_join(product_sample, equivalent: 0, scheme_yield: 0.42)
      expect(activity_for(reactions_product_samples: [join])[:has_yield].first[:value]).to eq(42.0)
    end

    # A product's equivalent is the yield, so republishing it as a molar
    # equivalent in PERCENT read an 86% yield as 0.86 percent.
    it 'does not republish the product equivalent as has_molar_equivalent' do
      activity = activity_for(reactions_product_samples: [build_join(product_sample, equivalent: 0.86)])
      expect(activity[:generated_product].first).not_to have_key(:has_molar_equivalent)
    end

    it 'reports a real molar equivalent as unitless, not a percentage' do
      unit = activity_for[:used_starting_material].first[:has_molar_equivalent].first[:unit]
      expect(unit).to eq(JsonLd::QudtUnits::UNIT[:unitless])
      expect(unit).not_to eq(JsonLd::QudtUnits::UNIT[:percent])
    end
  end

  describe 'free-text durations' do
    {
      '16 Hour(s)' => 'PT16H',
      '2 Day(s)' => 'P2D',
      '30 Minute(s)' => 'PT30M',
      'PT22H' => 'PT22H',
    }.each do |raw, iso|
      it "converts #{raw.inspect} to #{iso}" do
        expect(activity_for(duration: raw)[:has_duration]).to eq(iso)
      end
    end

    it 'does not emit free text as an xsd:duration' do
      expect(activity_for(duration: 'Pending')[:has_duration]).to be_nil
    end

    it 'preserves an unparseable duration as a qualitative attribute' do
      attrs = activity_for(duration: 'overnight')[:has_qualitative_attribute]
      expect(attrs.map { |a| a[:title] }).to include('Duration')
      expect(attrs.map { |a| a[:value] }).to include('overnight')
    end
  end
  # Finding 14: creator/publisher/licence were emitted in schema.org and
  # DataCite shapes whose keys are not terms in the pinned context, so @vocab
  # coined predicates like .../chemistry/familyName. ChemDCAT-AP models
  # creator/publisher as Agent (required slot `name`, multivalued) and has no
  # `licence` slot on Dataset at all.
  describe 'ChemDCAT-AP agent and licence shapes' do
    it 'emits creator as a list of Agents carrying only name' do
      expect(result[:creator]).to eq([{ '@type': 'Agent', name: ['Ada Lovelace'] }])
    end

    it 'emits publisher as a single Agent, not a list' do
      expect(result[:publisher]).to eq('@type': 'Agent', name: ['chemotion-repository'])
    end

    it 'never emits schema.org person or organization keys' do
      json = result.to_json
      %w[familyName givenName logo affiliation Person Organization].each do |key|
        expect(json).not_to include(key)
      end
    end

    it 'does not put licence at the dataset root, which has no such slot' do
      expect(result).not_to have_key(:licence)
    end

    it 'carries the licence on a Distribution, where the schema puts it' do
      distribution = result[:dataset_distribution].first
      expect(distribution[:access_URL]).to be_present
      expect(distribution[:licence]).to eq(
        '@type': 'LicenseDocument',
        id: 'http://creativecommons.org/licenses/by-sa/4.0/',
        title: 'Attribution-ShareAlike 4.0 International (CC BY-SA 4.0)',
      )
    end

    it 'never emits raw DataCite rights keys' do
      json = result.to_json
      %w[rightsIdentifierScheme rightsURI rightsName schemeURI].each do |key|
        expect(json).not_to include(key)
      end
    end

    context 'when the publication carries No License' do
      let(:rights_data) do
        { schemeURI: '', rightsIdentifierScheme: '', rightsIdentifier: '',
          rightsURI: '', rightsName: '' }
      end

      it 'omits the licence rather than emitting an empty id' do
        expect(result[:dataset_distribution].first).not_to have_key(:licence)
      end
    end

    # Every key the serializer emits must be a term in the vendored context,
    # or @vocab silently invents a predicate for it.
    it 'emits only keys defined in the vendored context' do
      ctx = JSON.parse(
        Rails.root.join('app/services/json_ld/contexts/chem_dcat_ap.context.jsonld').read,
      )['@context']

      keys = []
      walk = lambda do |node|
        case node
        when Hash then node.each { |k, v| keys << k.to_s; walk.call(v) }
        when Array then node.each { |v| walk.call(v) }
        end
      end
      walk.call(result)

      undefined = keys.uniq.reject { |k| k.start_with?('@') || ctx.key?(k) }
      expect(undefined).to be_empty, "keys absent from the context: #{undefined.inspect}"
    end
  end
end
