# frozen_string_literal: true

require 'rails_helper'

describe DataCiteResourceDetails do
  subject(:helper) { Object.new.extend(described_class) }

  describe '#render_dates' do
    let(:publication) do
      build(:publication, created_at: Time.utc(2021, 8, 17, 16, 48, 22), accepted_at: nil,
                          published_at: Time.utc(2021, 10, 20))
    end

    it 'writes ISO 8601 dates and leaves unset ones out' do
      xml = Nokogiri::XML(helper.render_dates(publication))

      expect(xml.xpath('//date').map { |date| [date['dateType'], date.text] }).to eq(
        [%w[Submitted 2021-08-17T16:48:22Z], %w[Issued 2021-10-20]],
      )
    end

    # The record is registered before the publication completes and is not
    # uploaded again afterwards, so it is issued the day it is registered.
    it 'issues a publication being registered today' do
      publication.assign_attributes(published_at: nil)

      travel_to(Time.utc(2026, 10, 15, 12)) do
        xml = Nokogiri::XML(helper.render_dates(publication))

        expect(xml.at('//date[@dateType="Issued"]').text).to eq('2026-10-15')
      end
    end
  end

  describe '#render_subjects' do
    it 'writes the keyword as the only subject' do
      xml = Nokogiri::XML(helper.render_subjects('A & B'))

      expect(xml.xpath('//subject').map(&:text)).to eq(['A & B'])
    end
  end

  describe '#render_rights' do
    it 'writes the licence of a publication' do
      rights = build(:publication, taggable_data: { 'license' => 'CC BY' }).rights_data
      element = Nokogiri::XML(helper.render_rights(rights)).at('rights')

      expect(element['rightsURI']).to eq('https://creativecommons.org/licenses/by/4.0/')
    end

    it 'writes nothing without a licence' do
      rights = build(:publication, taggable_data: { 'license' => 'No License' }).rights_data

      expect(helper.render_rights(rights)).to eq('')
    end
  end

  describe '#render_formats' do
    let(:analysis) { create(:container, container_type: 'analysis') }
    let(:dataset) { create(:container, container_type: 'dataset', parent: analysis) }
    let(:publication) { create(:publication, element: analysis) }

    it 'lists the media types of the files once each' do
      create_list(:attachment, 2, attachable: dataset)
      formats = Nokogiri::XML(helper.render_formats(publication)).xpath('//format').map(&:text)

      expect(formats).to be_present
      expect(formats).to eq(publication.json_ld_distribution.map { |file| file['encodingFormat'] }.uniq)
    end

    it 'writes nothing without files' do
      expect(helper.render_formats(publication)).to eq('')
    end
  end
end
