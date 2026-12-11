# frozen_string_literal: true

require 'rails_helper'
require 'rake'

# rake_require and load_tasks each keep their own record of what they loaded -
# the former stores the relative "data/mol_structure.rake" in $", the latter
# loads by absolute path and records nothing. Neither sees the other, so a suite
# that reaches both (publication_inventory_cleanup_spec calls load_tasks) defines
# this task twice, and rake appends rather than replaces: one invoke then runs
# the body twice. Load the whole set once, the way the other task specs do.
Rails.application.load_tasks unless Rake::Task.task_defined?('data:molfile:fix')

# rubocop:disable RSpec/DescribeClass
describe 'data:molfile:fix' do
  let(:task) { Rake::Task['data:molfile:fix'] }

  before { task.reenable } # so it can be invoked by more than one example

  it 'runs without error' do
    expect { task.invoke }.not_to raise_error
  end

  it 'calls MoleculeStructureCuration#process' do
    instance = instance_double(MoleculeStructureCuration, process: nil)
    allow(MoleculeStructureCuration).to receive(:new).and_return(instance)

    task.invoke

    # Exactly once: a second call means the task got defined twice again.
    expect(instance).to have_received(:process).once
  end
end
# rubocop:enable RSpec/DescribeClass
