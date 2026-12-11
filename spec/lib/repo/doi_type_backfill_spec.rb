# frozen_string_literal: true

require 'rails_helper'

# A DOI row with a doiable_id but no doiable_type is invisible from the element
# side: has_one :doi, as: :doiable matches on both columns, so element.doi comes
# back nil and the element renders with no DOI even though publications.doi_id
# resolves fine.
describe Repo::DoiTypeBackfill do
  let(:user) { create(:person) }
  let(:out) { StringIO.new }
  let(:sample) { create(:sample, creator: user, container: create(:container)) }
  let(:doi) { create(:doi) }

  let!(:publication) do
    create(:publication, element: sample, doi: doi, published_by: user.id,
                         state: Publication::STATE_COMPLETED)
  end

  # what the broken rows look like: the id is right, the type was never written
  before do
    doi.update_columns(doiable_id: sample.id, doiable_type: nil) # rubocop:disable Rails/SkipsModelValidations
  end

  context 'when a single publication names the element' do
    it 'recovers the type from it' do
      described_class.new(dry_run: false, out: out).run

      expect(doi.reload.doiable_type).to eq('Sample')
    end

    it 'makes element.doi resolve again' do
      expect { described_class.new(dry_run: false, out: out).run }
        .to change { sample.reload.doi }.from(nil).to(doi)
    end

    it 'leaves doiable_id alone' do
      described_class.new(dry_run: false, out: out).run

      expect(doi.reload.doiable_id).to eq(sample.id)
    end

    it 'writes nothing on a dry run' do
      described_class.new(dry_run: true, out: out).run

      expect(doi.reload.doiable_type).to be_nil
    end

    it 'can target one DOI' do
      findings = described_class.new(doi_id: doi.id, dry_run: false, out: out).run

      expect(findings.map(&:doi_id)).to eq([doi.id])
    end

    it 'is idempotent' do
      2.times { described_class.new(dry_run: false, out: out).run }

      expect(described_class.new(dry_run: true, out: out).run).to be_empty
    end
  end

  context 'when no publication names the element' do
    before { publication.destroy }

    it 'leaves the type null' do
      described_class.new(dry_run: false, out: out).run

      expect(doi.reload.doiable_type).to be_nil
    end

    it 'says why' do
      findings = described_class.new(dry_run: false, out: out).run

      expect(findings.first.skip_reason).to match(/no publication points at this DOI/)
    end
  end

  context 'when the publication describes a different element' do
    before do
      doi.update_columns(doiable_id: sample.id + 1_000) # rubocop:disable Rails/SkipsModelValidations
    end

    it 'refuses to guess' do
      described_class.new(dry_run: false, out: out).run

      expect(doi.reload.doiable_type).to be_nil
    end
  end

  context 'when the element already has a DOI of that type' do
    before { create(:doi, doiable: sample) }

    it 'leaves has_one unambiguous' do
      described_class.new(dry_run: false, out: out).run

      expect(doi.reload.doiable_type).to be_nil
    end
  end

  context 'when the element is gone' do
    before { sample.destroy }

    it 'leaves the type null' do
      described_class.new(dry_run: false, out: out).run

      expect(doi.reload.doiable_type).to be_nil
    end
  end

  context 'when the row has no doiable_id at all' do
    before do
      doi.update_columns(doiable_id: nil) # rubocop:disable Rails/SkipsModelValidations
    end

    it 'is out of scope' do
      expect(described_class.new(dry_run: true, out: out).run).to be_empty
    end
  end
end
