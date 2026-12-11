# frozen_string_literal: true

require 'rails_helper'
require 'rake'

Rails.application.load_tasks unless Rake::Task.task_defined?('publications:store_json_ld')

# any_instance: the task loads its own Publication objects from the database.
# rubocop:disable RSpec/AnyInstance
describe 'publications:store_json_ld', type: :task do
  let!(:missing) { create(:publication) }
  let!(:stored) do
    create(:publication).tap do |pub|
      allow(pub).to receive(:json_ld).and_return('name' => 'old')
      pub.store_json_ld!
    end
  end
  let!(:pending) { create(:publication, state: Publication::STATE_PENDING) }

  before do
    allow_any_instance_of(Publication).to receive(:json_ld) { |pub| { 'name' => "built #{pub.id}" } }
  end

  def invoke(env = {})
    stub_const('ENV', ENV.to_h.merge(env))
    task = Rake::Task['publications:store_json_ld']
    task.reenable
    task.invoke
  end

  def run(env = {})
    expect { invoke(env) }.to output(/stored/).to_stdout
  end

  it 'writes the published publications that have no file' do
    run

    expect(missing.reload.json_ld_record).to eq('name' => "built #{missing.id}")
    expect(stored.reload.json_ld_record).to eq('name' => 'old')
    expect(pending.reload.json_ld_record).to be_nil
  end

  it 'says how many it could not build' do
    allow_any_instance_of(Publication).to receive(:json_ld).and_raise(StandardError, 'OLS down')

    expect { invoke }.to output(/stored 0 of 1, 1 failed/).to_stdout
  end

  it 'does not count a rebuild that failed as stored' do
    allow_any_instance_of(Publication).to receive(:json_ld).and_raise(StandardError, 'OLS down')

    expect { invoke('ALL' => 'true') }.to output(/stored 0 of 2, 2 failed/).to_stdout
  end

  it 'writes a file again when it is gone' do
    FileUtils.rm_f(stored.json_ld_file_path)

    run

    expect(stored.reload.json_ld_record).to eq('name' => "built #{stored.id}")
  end

  it 'rewrites every published file with ALL=true' do
    run('ALL' => 'true')

    expect(stored.reload.json_ld_record).to eq('name' => "built #{stored.id}")
  end

  it 'rewrites only the element types in TYPES' do
    reaction = create(:publication, element_type: 'Reaction')

    run('ALL' => 'true', 'TYPES' => 'Reaction, Container')

    expect(reaction.reload.json_ld_record).to eq('name' => "built #{reaction.id}")
    expect(stored.reload.json_ld_record).to eq('name' => 'old')
    expect(missing.reload.json_ld_record).to be_nil
  end
end
# rubocop:enable RSpec/AnyInstance
