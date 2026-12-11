# frozen_string_literal: true

require 'rails_helper'

describe Repo::EmbargoElementLicensesBackfill do
  let(:user) { create(:person) }
  let(:collection) { create(:collection, label: 'AB_2026-10-27') }
  let!(:col_pub) do
    create(:publication, element: collection, element_type: 'Collection', state: Publication::STATE_COMPLETED,
                         published_by: user.id, taggable_data: { 'label' => collection.label, 'license' => 'CC BY' })
  end
  let(:out) { StringIO.new }

  before do
    sample = create(:sample)
    create(:publication, element: sample, state: Publication::STATE_COMPLETED, published_by: user.id,
                         taggable_data: { 'license' => 'CC BY' })
    CollectionsSample.create!(collection: collection, sample: sample)
  end

  it 'lists the bundles without writing in a dry run' do
    described_class.new(dry_run: true, out: out).run

    expect(out.string).to include("#{col_pub.id}\tAB_2026-10-27", '1 bundle(s) to backfill')
    expect(col_pub.reload.taggable_data).not_to have_key('element_licenses')
  end

  it 'stores element_licenses on the bundles missing it' do
    failed = described_class.new(dry_run: false, out: out).run

    expect(failed).to be_empty
    expect(col_pub.reload.taggable_data['element_licenses'].pluck('license')).to eq(['CC BY'])
    expect(out.string).to include('1 submission(s)', 'done; 0 bundle(s) still without element_licenses, 0 failed')
  end
end
