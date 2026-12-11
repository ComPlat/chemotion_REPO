# frozen_string_literal: true

require 'rails_helper'
require 'erubi'

# Publication#datacite_metadata_xml renders these templates through Erubi with
# escape: true, so <%= %> escapes and <%== %> does not. DataCite answers 422
# Unprocessable Entity for the whole document if a raw & or < reaches it from
# user text (affiliation, funder name, NMR description, literature URL).
RSpec.describe 'DataCite metadata templates' do
  templates = Dir[Rails.root.join('app/publish/datacite_metadata_*.html.erb')].sort

  # Tags that legitimately emit markup and therefore must stay unescaped.
  raw_helpers = %w[
    render_publisher render_funding_references render_dates render_subjects render_rights render_formats
  ].freeze

  it 'finds the templates' do
    expect(templates.size).to eq(7)
  end

  templates.each do |path|
    name = File.basename(path)

    context name do
      let(:body) { File.read(path) }

      it 'compiles under the escaping engine used in production' do
        src = Erubi::Engine.new(body, escape: true, trim: false).src

        expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
      end

      it 'emits the markup-returning helpers unescaped' do
        raw_helpers.each do |helper|
          next unless body.include?(helper)

          expect(body).to match(/<%==\s*#{helper}/)
          expect(body).not_to match(/<%=\s*#{helper}/)
        end
      end

      it 'uses <%== %> only for those helpers, so all other values stay escaped' do
        body.scan(/<%==(.*?)%>/m).flatten.each do |tag|
          expect(raw_helpers).to include(tag.strip[/\A\w+/])
        end
      end

      it 'does not pre-escape values that the engine already escapes' do
        expect(body).not_to include('REXML::Text')
      end
    end
  end
end
