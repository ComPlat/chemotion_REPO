# frozen_string_literal: true

require 'rails_helper'

RSpec.describe JsonLd::AttachmentPath do
  subject(:paths) { described_class.assign(infos) }

  def info(id, filename, dataset_id: 3)
    { attachment: instance_double(Attachment, id: id, filename: filename),
      sample_id: 1, analysis_id: 2, dataset_id: dataset_id }
  end

  let(:dir) { 'data/sample_1/analysis_2/dataset_3' }

  context 'with attachments in a sample dataset' do
    let(:infos) do
      [info(10, 'a.jdx'), info(11, 'b (1).peak.jdx'), info(12, 'README'), info(13, 'a.jdx', dataset_id: 4)]
    end

    it 'puts the attachment ID before the extension of every sanitized filename' do
      expect(paths.values).to eq(
        ["#{dir}/a_10.jdx", "#{dir}/b__1_.peak_11.jdx", "#{dir}/README_12",
         'data/sample_1/analysis_2/dataset_4/a_13.jdx'],
      )
    end
  end

  context 'when a reaction dataset holds the attachment' do
    let(:infos) do
      [{ attachment: instance_double(Attachment, id: 5, filename: 'r.dx'),
         reaction_id: 9, analysis_id: 2, dataset_id: 3 }]
    end

    it 'files it under the reaction' do
      expect(paths.values).to eq(['data/reaction_9/analysis_2/dataset_3/r_5.dx'])
    end
  end

  context 'when a dataset holds several attachments with the same filename' do
    let(:infos) do
      [info(297_039, 'x.peak.jdx'), info(297_042, 'x.peak.jdx'), info(297_040, 'x (1).jdx'), info(297_041, 'x_1_.jdx')]
    end

    it 'gives each a distinct path' do
      expect(paths.values).to eq(
        ["#{dir}/x.peak_297039.jdx", "#{dir}/x.peak_297042.jdx", "#{dir}/x__1__297040.jdx", "#{dir}/x_1__297041.jdx"],
      )
    end
  end

  context 'when the same attachment is listed twice' do
    let(:attachment) { instance_double(Attachment, id: 7, filename: 'same.jdx') }
    let(:infos) { Array.new(2) { { attachment: attachment, sample_id: 1, analysis_id: 2, dataset_id: 3 } } }

    it 'gives a path only to the first, so the archive writes it once' do
      expect(paths.keys).to contain_exactly(be(infos.first))
      expect(paths.values).to eq(["#{dir}/same_7.jdx"])
    end
  end

  it 'leaves out attachments without a filename' do
    expect(described_class.assign([info(1, nil)])).to be_empty
  end
end
