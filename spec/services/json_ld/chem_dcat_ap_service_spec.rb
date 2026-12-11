# frozen_string_literal: true

require 'rails_helper'

RSpec.describe JsonLd::ChemDcatApService do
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

  let(:molecule) do
    instance_double(
      Molecule,
      cano_smiles: 'CNCc1csc(n1)c1ccccc1',
      inchikey: 'KVOIVNBYNQXCNY-BOCHJOTCSA-N',
      inchistring: 'InChI=1S/C11H12N2S/c1-12-7-10-8-14-11(13-10)9-5-3-2-4-6-9/h2-6,8,12H,7H2,1H3',
      sum_formular: 'C11H12N2S',
      molecular_weight: 204.072119,
      iupac_name: 'N-methyl-1-(2-phenyl-1,3-thiazol-4-yl)methanamine',
      cas: ['12345-67-8'],
    )
  end

  let(:sample) do
    instance_double(
      Sample,
      id: 50_440,
      molecule: molecule,
      description: 'The analysed chemical substance sample CRS-50440.',
      solvent: [{ 'label' => 'CDCl3' }],
    )
  end

  let(:sample_doi) { instance_double('Doi', full_doi: '10.14272/UGRXAOUDHZOHPF-UHFFFAOYSA-N.2', suffix: 'UGRXAOUDHZOHPF-UHFFFAOYSA-N.2') }
  let(:analysis_doi) { instance_double('Doi', full_doi: '10.14272/UGRXAOUDHZOHPF-UHFFFAOYSA-N/CHMO0000604', suffix: 'UGRXAOUDHZOHPF-UHFFFAOYSA-N/CHMO0000604') }

  let(:analysis_extended_metadata) do
    {
      'kind' => 'CHMO:0000604 | heteronuclear single quantum coherence (HSQC)',
      'instrument' => 'Avance III 400 NMR spectrometer',
      'description' => 'HSQC NMR spectroscopy.',
    }
  end

  let(:analysis) do
    instance_double(
      'Container',
      id: 27_932,
      extended_metadata: analysis_extended_metadata,
    )
  end

  let(:sample_publication) do
    pub = create(:publication, element_type: 'Sample', state: 'completed')
    allow(pub).to receive(:element).and_return(sample)
    allow(pub).to receive(:doi).and_return(sample_doi)
    pub
  end

  let(:analysis_publication) do
    pub = create(:publication, element_type: 'Container', state: 'completed')
    allow(pub).to receive(:element).and_return(analysis)
    allow(pub).to receive(:doi).and_return(analysis_doi)
    allow(pub).to receive(:rights_data).and_return(rights_data)
    allow(pub).to receive(:taggable_data).and_return({ 'creators' => [{ 'name' => 'Ada Lovelace', 'familyName' => 'Lovelace', 'givenName' => 'Ada' }] })
    allow(pub).to receive(:parent).and_return(sample_publication)
    pub
  end

  subject(:result) { described_class.for(analysis_publication).call }

  describe '#call' do
    it_behaves_like 'a fully typed ChemDCAT-AP graph'

    it 'returns a SubstanceSampleCharacterizationDataset' do
      expect(result[:'@type']).to eq('SubstanceSampleCharacterizationDataset')
    end

    it 'embeds the canonical ChemDCAT-AP JSON-LD context URL' do
      expect(result[:'@context']).to eq(described_class::CONTEXT_URL)
    end

    it 'serializes the dataset id from the analysis DOI' do
      expect(result[:id]).to eq('doi:10.14272/UGRXAOUDHZOHPF-UHFFFAOYSA-N/CHMO0000604')
    end

    describe 'is_about_entity → SubstanceSample' do
      let(:substance_sample) { result[:is_about_entity].first }

      it 'wraps the parent Sample as a SubstanceSample' do
        expect(substance_sample[:'@type']).to eq('SubstanceSample')
        expect(substance_sample[:title]).to eq("CRS-#{sample_publication.id}")
        expect(substance_sample[:rdf_type]).to eq(described_class::CHEMICAL_SUBSTANCE_TERM)
      end

      describe 'composed_of → ChemicalEntity' do
        let(:entity) { substance_sample[:composed_of].first }

        it 'is a ChemicalEntity' do
          expect(entity[:'@type']).to eq('ChemicalEntity')
        end

        it 'carries LinkML-shaped chemical identifiers' do
          expect(entity[:inchikey].first[:value]).to eq('KVOIVNBYNQXCNY-BOCHJOTCSA-N')
          expect(entity[:smiles].first[:value]).to eq('CNCc1csc(n1)c1ccccc1')
          expect(entity[:molecular_formula].first[:value]).to eq('C11H12N2S')
          expect(entity[:iupac_name].first[:value]).to eq('N-methyl-1-(2-phenyl-1,3-thiazol-4-yl)methanamine')
        end

        it 'reports molar mass with QUDT typing' do
          molar = entity[:has_molar_mass].first
          expect(molar[:has_quantity_type]).to eq(JsonLd::QudtUnits::QK[:molar_mass])
          expect(molar[:unit]).to eq(JsonLd::QudtUnits::UNIT[:gram_per_mol])
          expect(molar[:value]).to eq(204.072119)
        end
      end
    end

    describe 'was_generated_by → SubstanceSampleCharacterization' do
      let(:activity) { result[:was_generated_by].first }

      it 'is a SubstanceSampleCharacterization with a CHMO rdf_type' do
        expect(activity[:'@type']).to eq('SubstanceSampleCharacterization')
        expect(activity[:rdf_type][:id]).to eq('CHMO:0000604')
      end

      it 'links the evaluated entity back to the parent Sample DOI' do
        expect(activity[:evaluated_entity].first[:id]).to eq('doi:10.14272/UGRXAOUDHZOHPF-UHFFFAOYSA-N.2')
      end

      # No analysis container in production carries 'pulse_program' or
      # 'temperature' (they live in the JCAMP/NMRium payloads), so the service
      # deliberately emits neither attribute rather than pretending to.
      it 'emits no qualitative or quantitative attributes' do
        expect(activity).not_to have_key(:has_qualitative_attribute)
        expect(activity).not_to have_key(:has_quantitative_attribute)
      end

      it 'lists instrument and solvent under carried_out_by' do
        titles = activity[:carried_out_by].map { |a| a[:title] }
        expect(titles).to include('Avance III 400 NMR spectrometer', 'CDCl3')
      end

      it 'infers NMR spectrometer rdf_type for the instrument agent on an HSQC analysis' do
        instrument = activity[:carried_out_by].find { |a| a[:title].include?('Avance') }
        expect(instrument[:rdf_type]).to eq(described_class::NMR_SPECTROMETER)
      end

      it 'tags the solvent agent with NCIT:C45790 Solvent' do
        solvent = activity[:carried_out_by].find { |a| a[:title] == 'CDCl3' }
        expect(solvent[:rdf_type]).to eq(described_class::SOLVENT_TERM)
      end
    end
  end

  describe 'unsupported element types' do
    let(:sample_only_publication) { create(:publication, element_type: 'Sample', state: 'completed') }

    it 'raises UnsupportedElementTypeError for Sample' do
      expect { described_class.for(sample_only_publication).call }
        .to raise_error(described_class::UnsupportedElementTypeError)
    end
  end

  describe 'a Container published under a Reaction' do
    let(:reaction_parent) do
      pub = create(:publication, element_type: 'Reaction', state: 'completed')
      allow(pub).to receive(:element).and_return(instance_double('Reaction', id: 56_408))
      allow(pub).to receive(:doi).and_return(sample_doi)
      pub
    end

    before { allow(analysis_publication).to receive(:parent).and_return(reaction_parent) }

    # 494 completed Container publications have a Reaction parent. The service
    # used to call Reaction#molecule and die with NoMethodError, which is not a
    # ChemDcatApService::Error, so the API returned 500 instead of the intended
    # 422. It must fail as a rescuable Error.
    it 'raises a rescuable Error rather than NoMethodError' do
      expect { described_class.for(analysis_publication).call }
        .to raise_error(described_class::UnsupportedParentElementTypeError)
    end

    it 'raises an error the API rescue_from converts to 422' do
      expect { described_class.for(analysis_publication).call }
        .to raise_error(JsonLd::ChemDcatApService::Error)
    end
  end

  describe 'analysis kinds without an ontology term' do
    # 213 analyses store free text ('Rf', 'additional', 'no method') with no
    # '|' separator; emitting that as rdf_type coined a bogus IRI via @vocab.
    ['Rf', 'additional', 'no method'].each do |raw_kind|
      it "omits rdf_type for the free-text kind #{raw_kind.inspect}" do
        allow(analysis).to receive(:extended_metadata)
          .and_return(analysis_extended_metadata.merge('kind' => raw_kind))

        activity = described_class.for(analysis_publication).call[:was_generated_by].first
        expect(activity).not_to have_key(:rdf_type)
      end
    end

    it 'still emits rdf_type when the ontology separator is present' do
      activity = described_class.for(analysis_publication).call[:was_generated_by].first
      expect(activity[:rdf_type][:id]).to eq('CHMO:0000604')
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
