# frozen_string_literal: true

require 'rails_helper'
require 'rake'

Rails.application.load_tasks unless Rake::Task.task_defined?('reactions:repair_copied_purification_solvents')

# A copied reaction used to save its original's purification solvents as its own: depending on the
# backend at the time, it either took the original's rows (moved) or shared its samples (linked).
describe PurificationSolventCopyRepair do
  let(:record_path) { Rails.root.join('tmp', "purification_repair_spec_#{SecureRandom.hex(4)}.tsv") }
  let(:user) { create(:person) }
  let(:collection) { create(:collection, user: user) }
  let(:long_ago) { 2.days.ago }

  let(:original) { create(:reaction, creator: user, collections: [collection]) }
  let(:solvent) { create(:sample, creator: user, collections: [collection]) }
  let(:copy) do
    create(:reaction, creator: user, collections: [collection],
                      origin: { 'id' => original.id, 'short_label' => original.short_label })
  end

  def purification_row(reaction, sample)
    create(:reactions_purification_solvent_sample, reaction: reaction, sample: sample, position: 0)
  end

  def run(apply: true)
    reporter = described_class::Reporter.new(apply: apply, out: record_path)
    described_class::Runner.new(apply: apply, reporter: reporter).run
    reporter.summary
  end

  def record_actions
    File.readlines(record_path).drop(1).map { |line| line.split("\t").first }
  end

  before do
    allow($stdout).to receive(:puts)
    # rubocop:disable Rails/SkipsModelValidations -- backdating is the point
    original.update_columns(created_at: long_ago)
    solvent.update_columns(created_at: long_ago + 1.minute)
    # rubocop:enable Rails/SkipsModelValidations
  end

  after { FileUtils.rm_f(record_path) }

  context 'when the copy shares the original sample (linked)' do
    let!(:copy_row) { purification_row(copy, solvent) }

    before { purification_row(original, solvent) }

    it 'gives the copy its own sub-sample, filed with the copy' do
      run

      new_sample = copy_row.reload.sample
      expect(new_sample.parent).to eq(solvent)
      expect(new_sample.collections).to include(collection)
    end

    it 'leaves the original the shared sample' do
      run

      expect(original.reload.purification_solvents).to contain_exactly(solvent)
    end

    it 'records the split' do
      run

      expect(record_actions).to eq(['split'])
    end

    it 'leaves a shared sample removed since to be checked by hand' do
      solvent.destroy

      expect { run }.not_to(change { original.reload.purification_solvents.to_a })
      expect(record_actions).to eq(['skipped'])
    end

    it 'leaves a deleted copy its rows' do
      copy.update_columns(deleted_at: Time.current) # rubocop:disable Rails/SkipsModelValidations

      expect { run }.not_to(change { copy_row.reload.sample_id })
      expect(record_actions).to eq(['skipped'])
    end
  end

  # A copy of a copy: the first took the original's row, the second then linked to the first.
  context 'when a copy of the copy shares the sample' do
    let!(:copy_row) { purification_row(copy, solvent) }
    let(:second_copy) do
      create(:reaction, creator: user, collections: [collection],
                        origin: { 'id' => copy.id, 'short_label' => copy.short_label })
    end
    let!(:second_row) { purification_row(second_copy, solvent) }

    it 'restores the original, splits the second copy and leaves the first as it was' do
      run

      expect(original.reload.purification_solvents.map(&:parent)).to eq([solvent])
      expect(copy_row.reload.sample).to eq(solvent)
      expect(second_row.reload.sample.parent).to eq(solvent)
    end
  end

  context 'when the copy took the original row (moved)' do
    let!(:copy_row) { purification_row(copy, solvent) }

    it 'gives the original a sub-sample of it back and leaves the copy as it was' do
      run

      restored = original.reload.purification_solvents
      expect(restored.size).to eq(1)
      expect(restored.first.parent).to eq(solvent)
      expect(copy_row.reload.sample).to eq(solvent)
    end

    it 'restores from a sample the copy has since deleted' do
      copy_row.destroy
      solvent.destroy

      run

      restored = original.reload.purification_solvents
      expect(restored.size).to eq(1)
      expect(restored.first.deleted_at).to be_nil
      expect(Sample.only_deleted.find_by(id: solvent.id)).to be_present
    end

    it 'skips an original that already has a purification solvent of that molecule' do
      purification_row(original, create(:sample, creator: user, molecule: solvent.molecule))

      run

      expect(original.reload.purification_solvents.size).to eq(1)
      expect(record_actions).to eq(['skipped'])
    end

    it 'writes nothing on a dry run' do
      expect { run(apply: false) }.not_to(change { [Sample.count, ReactionsSample.count] })
      expect(record_actions).to eq(['would-restore'])
    end

    it 'repairs nothing on a second run' do
      run
      expect { run }.not_to(change { [Sample.count, ReactionsSample.count] })
    end

    it 'does not restore again what the user removed after a run' do
      run
      restored = original.reload.purification_solvents.first
      ReactionsSample.find_by(reaction: original, sample: restored).destroy
      restored.destroy

      run

      expect(original.reload.purification_solvents).to be_empty
      expect(record_actions).to eq(['skipped'])
    end
  end

  context 'when two copies hold the original sample' do
    let(:other_copy) do
      create(:reaction, creator: user, collections: [collection],
                        origin: { 'id' => original.id, 'short_label' => original.short_label })
    end

    before do
      purification_row(copy, solvent)
      purification_row(other_copy, solvent)
    end

    it 'restores once and records the other candidate' do
      run

      expect(original.reload.purification_solvents.size).to eq(1)
      expect(record_actions).to eq(%w[restore skipped])
    end
  end

  context 'with filters in the environment' do
    before do
      purification_row(copy, solvent)
      allow(ENV).to receive(:[]).and_call_original
    end

    it 'restricts the sweep to the reactions of REPAIR_USER_ID' do
      allow(ENV).to receive(:[]).with('REPAIR_USER_ID').and_return((user.id + 1).to_s)

      expect(described_class.candidates).to be_empty
    end

    it 'ignores a USER_ID the shell happens to export' do
      allow(ENV).to receive(:[]).with('USER_ID').and_return((user.id + 1).to_s)

      expect(described_class.candidates.size).to eq(1)
    end
  end

  context 'when the copy is a publication element' do
    before do
      purification_row(copy, solvent)
      purification_row(original, solvent)
      create(:publication, element: copy, original_element: original, state: 'completed',
                           published_by: user.id)
    end

    it 'leaves it alone' do
      expect { run }.not_to(change { copy.reload.purification_solvents.to_a })
      expect(record_actions).to eq(['skipped'])
    end
  end

  # A version links to its published samples on purpose.
  context 'when the copy is a new version of the original' do
    before do
      purification_row(copy, solvent)
      data = (copy.tag.taggable_data || {}).merge('previous_version' => { 'id' => original.id })
      copy.tag.update!(taggable_data: data)
    end

    it 'is not a candidate' do
      expect(described_class.candidates).to be_empty
    end
  end

  context 'when the origin only names a reaction in another ELN' do
    let(:copy) do
      create(:reaction, creator: user, collections: [collection],
                        origin: { 'id' => original.id, 'short_label' => 'ELSEWHERE-R1' })
    end

    before { purification_row(copy, solvent) }

    it 'is not a candidate' do
      expect(described_class.candidates).to be_empty
    end
  end
end
