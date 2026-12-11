# frozen_string_literal: true

require 'rails_helper'

describe JsonLd::BaseJsonLdService do
  let(:service) { described_class.new }

  describe '#json_ld_variable_measured' do
    # Two generic datasets under one analysis: their fields used to be flattened
    # into a single variableMeasured list, now each dataset is its own record.
    let(:analysis) { create(:container, container_type: 'analysis') }
    let(:publication) { create(:publication, element: analysis, element_type: 'Container') }

    def build_field(field, label, value, short_form, position)
      {
        'type' => Labimotion::FieldType::TEXT,
        'field' => field,
        'label' => label,
        'value' => value,
        'position' => position,
        'ontology' => { 'short_form' => short_form },
      }
    end

    def create_generic_dataset(ols_term_id, label, fields, layer_position: 10, name: nil)
      attrs = { container_type: 'dataset', parent: analysis }
      attrs[:name] = name unless name.nil?
      container = create(:container, **attrs)
      klass = Labimotion::DatasetKlass.find_by(ols_term_id: ols_term_id) ||
              create(:dataset_klass, ols_term_id: ols_term_id, label: label)
      create(
        :dataset,
        dataset_klass: klass,
        element: container,
        properties: { 'layers' => { 'gen' => { 'position' => layer_position, 'fields' => fields } } },
      )
      container
    end

    context 'with two generic datasets' do
      before do
        create_generic_dataset(
          'CHMO:0000595', 'NMR spectroscopy',
          [build_field('solvent', 'Solvent', 'CDCl3', 'CHEBI_46787', 1),
           build_field('frequency', 'Frequency', '400 MHz', 'NMR_400', 2)]
        )
        create_generic_dataset(
          'CHMO:0000470', 'mass spectrometry',
          [build_field('source', 'Ion source', 'ESI', 'MS_ESI', 1)]
        )
      end

      it 'returns one record per dataset instead of a flat field list' do
        result = service.json_ld_variable_measured(publication)

        expect(result.length).to eq 2
        expect(result.map { |record| record['name'] }).to eq ['NMR spectroscopy', 'mass spectrometry']
        expect(result.map { |record| record['@type'] }.uniq).to eq ['PropertyValue']
      end

      it 'nests the dataset fields under valueReference' do
        result = service.json_ld_variable_measured(publication)

        expect(result.first['valueReference']).to eq(
          [{ '@type' => 'PropertyValue', 'name' => 'Solvent', 'propertyID' => 'CHEBI_46787', 'value' => 'CDCl3' },
           { '@type' => 'PropertyValue', 'name' => 'Frequency', 'propertyID' => 'NMR_400', 'value' => '400 MHz' }],
        )
        expect(result.second['valueReference'].map { |field| field['name'] }).to eq ['Ion source']
      end

      it 'suffixes propertyID with the record position' do
        result = service.json_ld_variable_measured(publication)

        expect(result.map { |record| record['propertyID'] }).to eq ['CHMO:0000595_1', 'CHMO:0000470_2']
      end
    end

    context 'with named datasets' do
      before do
        create_generic_dataset(
          'CHMO:0000593', '1H nuclear magnetic resonance spectroscopy (1H NMR)',
          [build_field('solvent', 'Solvent', 'CDCl3', 'NMR:1000330', 1)],
          name: '1H NMR in CDCl3'
        )
        create_generic_dataset(
          'CHMO:0000593', '1H nuclear magnetic resonance spectroscopy (1H NMR)',
          [build_field('solvent', 'Solvent', 'DMSO', 'NMR:1000330', 1)],
          name: '1H NMR in DMSO-d6'
        )
      end

      it 'keeps the dataset name as alternateName' do
        result = service.json_ld_variable_measured(publication)

        expect(result.map { |record| record['alternateName'] }).to eq ['1H NMR in CDCl3', '1H NMR in DMSO-d6']
        expect(result.map { |record| record['name'] }.uniq)
          .to eq ['1H nuclear magnetic resonance spectroscopy (1H NMR)']
      end
    end

    context 'when a dataset has no name' do
      before do
        create_generic_dataset(
          'CHMO:0000595', 'NMR spectroscopy',
          [build_field('solvent', 'Solvent', 'CDCl3', 'CHEBI_46787', 1)],
          name: ''
        )
      end

      it 'omits alternateName' do
        result = service.json_ld_variable_measured(publication)

        expect(result.first).not_to have_key 'alternateName'
      end
    end

    context 'with two datasets of the same klass' do
      before do
        2.times do |index|
          container = create(:container, container_type: 'dataset', parent: analysis)
          klass = Labimotion::DatasetKlass.find_by(ols_term_id: 'CHMO:0000595') ||
                  create(:dataset_klass, ols_term_id: 'CHMO:0000595', label: 'NMR spectroscopy')
          create(
            :dataset,
            dataset_klass: klass,
            element: container,
            properties: {
              'layers' => {
                'gen' => {
                  'position' => 10,
                  'fields' => [build_field('solvent', 'Solvent', "CDCl3-#{index}", 'CHEBI_46787', 1)],
                },
              },
            },
          )
        end
      end

      it 'keeps propertyID unique across the records' do
        result = service.json_ld_variable_measured(publication)

        expect(result.map { |record| record['propertyID'] }).to eq ['CHMO:0000595_1', 'CHMO:0000595_2']
        expect(result.map { |record| record['valueReference'].first['value'] }).to eq %w[CDCl3-0 CDCl3-1]
      end
    end

    context 'when a dataset carries no usable field' do
      before do
        create_generic_dataset(
          'CHMO:0000595', 'NMR spectroscopy',
          [build_field('solvent', 'Solvent', '', 'CHEBI_46787', 1)]
        )
        create_generic_dataset(
          'CHMO:0000470', 'mass spectrometry',
          [build_field('source', 'Ion source', 'ESI', 'MS_ESI', 1)]
        )
      end

      it 'skips it and numbers the remaining records contiguously' do
        result = service.json_ld_variable_measured(publication)

        expect(result.length).to eq 1
        expect(result.first['propertyID']).to eq 'CHMO:0000470_1'
      end
    end

    context 'with layers and fields out of order' do
      before do
        create_generic_dataset(
          'CHMO:0000595', 'NMR spectroscopy',
          [build_field('frequency', 'Frequency', '400 MHz', 'NMR_400', 2),
           build_field('solvent', 'Solvent', 'CDCl3', 'CHEBI_46787', 1)]
        )
      end

      it 'orders the nested fields by position' do
        result = service.json_ld_variable_measured(publication)

        expect(result.first['valueReference'].map { |field| field['name'] }).to eq %w[Solvent Frequency]
      end
    end
  end

  describe '#ols_load_term_info' do
    let(:term_url) { %r{ols.test/ontologies/CHMO/terms} }
    let(:answer) do
      { '_embedded' => { 'terms' => [{ 'label' => 'proton NMR spectroscopy', 'obo_id' => 'CHMO:0000593' }] } }
    end

    before do
      stub_const('ENV', ENV.to_h.merge('OLS_SERVICE' => 'ols.test'))
    end

    def stub_answer(body)
      stub_request(:get, term_url).to_return(body: body.to_json, headers: { 'Content-Type' => 'application/json' })
    end

    it 'looks a term up once and reads it from ols_term_lookups afterwards' do
      stub_answer(answer)

      2.times { expect(service.ols_load_term_info('CHMO', 'CHMO:0000593')).to eq answer }
      expect(a_request(:get, term_url)).to have_been_made.once
      expect(OlsTermLookup.data_for('CHMO', 'CHMO:0000593')).to eq answer
    end

    it 'does not keep an answer without the term' do
      stub_answer('_embedded' => { 'terms' => [] })

      service.ols_load_term_info('CHMO', 'CHMO:0000593')
      expect(OlsTermLookup.count).to eq 0
    end

    it 'stops calling an OLS that timed out, so one dead host costs one timeout' do
      stub_request(:get, term_url).to_timeout

      2.times { expect(service.ols_load_term_info('CHMO', 'CHMO:0000593')).to be_nil }
      expect(a_request(:get, term_url)).to have_been_made.once
    end

    it 'serves a kept term while OLS is paused' do
      OlsTermLookup.remember('CHMO', 'CHMO:0000593', answer)
      described_class.ols_down_until = 10.minutes.from_now

      expect(service.ols_load_term_info('CHMO', 'CHMO:0000593')).to eq answer
      expect(a_request(:get, term_url)).not_to have_been_made
    end

    it 'neither keeps nor pauses on an OLS error answer', :aggregate_failures do
      stub_request(:get, term_url).to_return(status: 500)

      2.times { expect(service.ols_load_term_info('CHMO', 'CHMO:0000593')).to be_nil }
      expect(a_request(:get, term_url)).to have_been_made.twice
      expect(described_class.ols_down_until).to be_nil
      expect(OlsTermLookup.count).to eq 0
    end

    it 'calls OLS again once the pause is over' do
      stub_answer(answer)
      described_class.ols_down_until = 1.minute.ago

      expect(service.ols_load_term_info('CHMO', 'CHMO:0000593')).to eq answer
    end

    it 'names the technique by its label when OLS answers in an unexpected shape' do
      stub_answer('_embedded' => 'no terms here')

      technique = service.json_ld_measurement_technique(
        'kind' => 'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)',
      )
      expect(technique[:name]).to eq '1H nuclear magnetic resonance spectroscopy (1H NMR)'
      expect(OlsTermLookup.count).to eq 0
    end

    it 'still answers when the term cannot be kept' do
      stub_answer(answer)
      allow(OlsTermLookup).to receive(:upsert).and_raise(ActiveRecord::StatementInvalid, 'boom')

      expect(service.ols_load_term_info('CHMO', 'CHMO:0000593')).to eq answer
    end

    describe 'ols_missed' do
      it 'is set when OLS times out' do
        stub_request(:get, term_url).to_timeout
        service.ols_load_term_info('CHMO', 'CHMO:0000593')
        expect(service.ols_missed).to be(true)
      end

      it 'is set when OLS is paused' do
        described_class.ols_down_until = 10.minutes.from_now
        service.ols_load_term_info('CHMO', 'CHMO:0000593')
        expect(service.ols_missed).to be(true)
      end

      it 'is set when OLS answers with an error' do
        stub_request(:get, term_url).to_return(status: 500)
        service.ols_load_term_info('CHMO', 'CHMO:0000593')
        expect(service.ols_missed).to be(true)
      end

      it 'is set when OLS answers with something other than JSON', :aggregate_failures do
        stub_request(:get, term_url).to_return(body: '<html></html>', headers: { 'Content-Type' => 'text/html' })
        service.ols_load_term_info('CHMO', 'CHMO:0000593')
        expect(service.ols_missed).to be(true)
        expect(OlsTermLookup.count).to eq 0
      end

      it 'is not set when OLS does not know the term (404)', :aggregate_failures do
        stub_request(:get, term_url).to_return(status: 404, body: '{"status":404}')
        service.ols_load_term_info('CHMO', 'CHMO:9999999')
        expect(service.ols_missed).to be_falsey
        expect(described_class.ols_down_until).to be_nil
        expect(OlsTermLookup.count).to eq 0
      end

      it 'asks OLS for a legacy kind with a space and is not set by its 404', :aggregate_failures do
        stub_request(:get, term_url).with(query: { obo_id: '1H NMR' }).to_return(status: 404)
        service.ols_load_term_info('CHMO', '1H NMR')
        expect(service.ols_missed).to be_falsey
        expect(a_request(:get, term_url).with(query: { obo_id: '1H NMR' })).to have_been_made.once
      end

      it 'is not set when OLS answers, even without the term' do
        stub_answer('_embedded' => { 'terms' => [] })
        service.ols_load_term_info('CHMO', 'CHMO:0000593')
        expect(service.ols_missed).to be_falsey
      end

      it 'is not set for a kept term while OLS is paused' do
        OlsTermLookup.remember('CHMO', 'CHMO:0000593', answer)
        described_class.ols_down_until = 10.minutes.from_now
        service.ols_load_term_info('CHMO', 'CHMO:0000593')
        expect(service.ols_missed).to be_falsey
      end
    end

    it 'names the technique by its label when OLS cannot be reached' do
      stub_request(:get, term_url).to_timeout

      technique = service.json_ld_measurement_technique(
        'kind' => 'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)',
      )
      expect(technique[:name]).to eq '1H nuclear magnetic resonance spectroscopy (1H NMR)'
    end
  end
end
