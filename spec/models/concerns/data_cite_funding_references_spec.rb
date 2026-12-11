# frozen_string_literal: true

require 'rails_helper'

RSpec.describe DataCiteFundingReferences do
  subject(:renderer) { Class.new { include DataCiteFundingReferences }.new }

  # This module returns markup, so the DataCite templates emit it with <%== %>
  # and it has to escape its own values. A raw & or < anywhere in the document
  # makes DataCite reject the upload with 422 Unprocessable Entity.
  describe '#render_funding_references' do
    it 'returns an empty string when there are no funding references' do
      expect(renderer.render_funding_references([])).to eq('')
      expect(renderer.render_funding_references(nil)).to eq('')
    end

    it 'escapes XML-significant characters in funder and award data' do # rubocop:disable RSpec/MultipleExpectations
      xml = renderer.render_funding_references(
        [{
          funderName: 'Science & Technology Facilities Council',
          funderIdentifier: 'https://ror.org/x?a=1&b=2',
          funderIdentifierType: 'ROR',
          awardNumber: '<AB-1>',
          awardUri: 'https://example.org/a?x=1&y=2',
          awardTitle: 'Cells & "tissue" research',
        }],
      )

      expect(xml).to include('<funderName>Science &amp; Technology Facilities Council</funderName>')
      expect(xml).to include('https://ror.org/x?a=1&amp;b=2')
      expect(xml).to include('&lt;AB-1&gt;')
      expect(xml).to include('awardURI="https://example.org/a?x=1&amp;y=2"')
      expect(xml).to include('Cells &amp; &quot;tissue&quot; research')
      expect(xml).not_to match(/&(?!amp;|lt;|gt;|quot;|#39;)/)
    end

    it 'produces a well-formed fragment' do
      xml = renderer.render_funding_references(
        [{ funderName: 'A & B', awardNumber: '1<2', awardTitle: 'T & T' }],
      )

      expect { Nokogiri::XML("<root>#{xml}</root>", &:strict) }.not_to raise_error
    end

    # DataCite kernel-4 makes funderIdentifierType required and restricts it to this set. A value
    # outside it is a 422 for the whole document, which is how the embargo job failed on the
    # repository form's 'CrossRef'.
    describe 'funderIdentifierType' do
      allowed = ['ISNI', 'GRID', 'ROR', 'Crossref Funder ID', 'Other'].freeze

      def type_in(xml)
        xml[/funderIdentifierType="([^"]*)"/, 1]
      end

      def render(type)
        renderer.render_funding_references(
          [{ funderName: 'F', funderIdentifier: 'https://doi.org/10.13039/1', funderIdentifierType: type }],
        )
      end

      it "maps the repository form's 'CrossRef' onto the DataCite value" do
        expect(type_in(render('CrossRef'))).to eq('Crossref Funder ID')
      end

      it "maps the RADAR dropdown's 'CROSS_REF_FUNDER' onto the DataCite value" do
        expect(type_in(render('CROSS_REF_FUNDER'))).to eq('Crossref Funder ID')
      end

      it 'passes the values that are already valid straight through' do
        %w[ISNI GRID ROR Other].each do |type|
          expect(type_in(render(type))).to eq(type)
        end
      end

      it 'is case and whitespace insensitive' do
        expect(type_in(render('  crossref  '))).to eq('Crossref Funder ID')
        expect(type_in(render('ror'))).to eq('ROR')
      end

      # The attribute is required, so a blank or unrecognised value must still yield something
      # the schema accepts rather than taking the whole document down.
      it 'degrades anything it does not recognise to Other' do
        [nil, '', 'something else', 'Wikidata'].each do |type|
          expect(type_in(render(type))).to eq('Other')
        end
      end

      it 'never emits a value outside the schema enumeration' do
        ['CrossRef', 'CROSS_REF_FUNDER', 'ISNI', 'grid', nil, '', 'nonsense'].each do |type|
          expect(allowed).to include(type_in(render(type)))
        end
      end
    end

    it 'omits blank fields' do
      xml = renderer.render_funding_references([{ funderName: 'Only Name' }])

      expect(xml).to include('<funderName>Only Name</funderName>')
      expect(xml).not_to include('awardNumber')
      expect(xml).not_to include('awardTitle')
    end
  end
end
