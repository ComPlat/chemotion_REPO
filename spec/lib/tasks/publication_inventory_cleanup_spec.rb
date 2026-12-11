# frozen_string_literal: true

require 'rails_helper'
require 'rake'

Rails.application.load_tasks unless Rake::Task.task_defined?('publications:strip_inventory_fields')

# The cleanup edits published records, so what it must get right is *which* rows it picks: the
# repository's copy, never the submitter's original -- that one is still a real inventory item.
describe PublicationInventoryCleanup do
  let!(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }
  let(:record_path) { Rails.root.join('tmp', "inventory_cleanup_spec_#{SecureRandom.hex(4)}.txt") }
  let(:submitter) { create(:person) }
  let(:system_collection) { create(:collection, user_id: chemotion.id, label: 'Published Elements') }
  let(:own_collection) { create(:collection, user_id: submitter.id, label: 'My samples') }

  let(:inventory_xref) { { 'inventory_label' => 'CHEM-42', 'cas' => '50-00-0' } }

  let(:original) do
    create(:sample, creator: submitter, inventory_sample: true, xref: inventory_xref)
      .tap { |sample| sample.collections = [own_collection] }
  end

  let(:copy) do
    create(:sample, creator: submitter, inventory_sample: true, xref: inventory_xref)
      .tap { |sample| sample.collections = [system_collection] }
  end

  before do
    create(:publication, element: copy, original_element: original, state: 'completed',
                         published_by: submitter.id)
  end

  after { FileUtils.rm_f(record_path) }

  def run(apply: true)
    reporter = described_class::Reporter.new(apply: apply, out: record_path)
    described_class::Runner.new(apply: apply, reporter: reporter).run
    reporter.summary
  end

  def record_rows
    record_path.readlines(chomp: true).reject { |line| line.start_with?('#') }
  end

  describe 'the repository copy' do
    it 'loses the inventory label' do
      run

      expect(copy.reload.xref).not_to have_key('inventory_label')
    end

    it 'loses the inventory flag' do
      run

      expect(copy.reload.inventory_sample).to be false
    end

    it 'keeps the rest of xref, which is sample data rather than inventory data' do
      run

      expect(copy.reload.xref['cas']).to eq('50-00-0')
    end
  end

  describe "the submitter's original" do
    it 'keeps its inventory label' do
      run

      expect(original.reload.xref['inventory_label']).to eq('CHEM-42')
    end

    it 'keeps its inventory flag' do
      run

      expect(original.reload.inventory_sample).to be true
    end
  end

  # create_subsample nils the label out instead of deleting the key, so a good share of the
  # copies carry {"inventory_label": null}. The key is what the `?` operator and the frontend
  # getter both look at, so it has to go too.
  context 'when the label was nilled out rather than removed' do
    let(:inventory_xref) { { 'inventory_label' => nil, 'cas' => '50-00-0' } }

    it 'removes the key' do
      run

      expect(copy.reload.xref).not_to have_key('inventory_label')
    end
  end

  # The publication collections all belong to the system user. Anything also filed in someone's
  # own collection is a working sample, whatever its publication row says.
  context 'when the copy is also filed in a user collection' do
    before { copy.collections = [system_collection, own_collection] }

    it 'leaves it alone' do
      run

      expect(copy.reload.xref['inventory_label']).to eq('CHEM-42')
    end
  end

  describe 'a dry run' do
    it 'writes nothing' do
      run(apply: false)

      expect(copy.reload.xref['inventory_label']).to eq('CHEM-42')
      expect(copy.inventory_sample).to be true
    end

    it 'still reports the copy as a candidate' do
      expect(described_class.candidates.pluck(:id)).to include(copy.id)
    end
  end

  # The run edits published records, so it has to leave behind a record of which ones -- both to
  # audit the change and to put a row back by hand if one ever turns out to be wrong.
  describe 'the record file' do
    it 'has a header row naming the columns' do
      run

      expect(record_rows.first.split("\t")).to eq(described_class::Reporter::COLUMNS)
    end

    it 'lists every sample the run touched' do
      run

      expect(record_rows.drop(1).map { |row| row.split("\t")[1] }).to eq([copy.id.to_s])
    end

    it 'records the values as they were before the write' do
      run

      row = record_rows.drop(1).first.split("\t")
      expect(row[0]).to eq('cleaned')
      expect(row[6]).to eq('CHEM-42')
      expect(row[7]).to eq('true')
    end

    it 'ties the sample back to its publication and the original it was copied from' do
      run

      row = record_rows.drop(1).first.split("\t")
      expect(row[4]).to eq('completed')
      expect(row[5]).to eq(original.id.to_s)
    end

    it 'marks a dry run as a plan rather than a change' do
      run(apply: false)

      expect(record_rows.drop(1).first.split("\t")[0]).to eq('would-clean')
    end

    it 'records a skipped sample and why' do
      copy.collections = [system_collection, own_collection]

      run

      row = record_rows.drop(1).first.split("\t")
      expect(row[0]).to eq('skipped')
      expect(row[8]).to include('also filed in a user collection')
    end

    # An absent key, a JSON null and an empty string all end up removed, but they are different
    # states in the data and the record should not blur them.
    context 'when the label is a JSON null' do
      let(:inventory_xref) { { 'inventory_label' => nil } }

      it 'says so rather than leaving the column blank' do
        run

        expect(record_rows.drop(1).first.split("\t")[6]).to eq('(null)')
      end
    end

    context 'when the label is an empty string' do
      let(:inventory_xref) { { 'inventory_label' => '' } }

      it 'says so rather than leaving the column blank' do
        run

        expect(record_rows.drop(1).first.split("\t")[6]).to eq('(empty)')
      end
    end
  end

  it 'is idempotent -- a second run finds nothing left to do' do
    run

    expect(described_class.candidates.pluck(:id)).to be_empty
  end

  # Without the system user there is no way to tell a repository copy from a working sample, and
  # guessing would mean editing someone's own data.
  context 'when there is no system user' do
    before { allow(User).to receive(:chemotion_user).and_return(nil) }

    it 'refuses to touch anything' do
      run

      expect(copy.reload.xref['inventory_label']).to eq('CHEM-42')
    end
  end
end
