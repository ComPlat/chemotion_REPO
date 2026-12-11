# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ChemotionEmbargoPubchemJob do
  describe 'storing the JSON-LD of a published bundle' do
    let(:root) { create(:publication, element_type: 'Reaction', state: Publication::STATE_ACCEPTED) }
    let(:child) { create(:publication, element_type: 'Container', parent: root, state: Publication::STATE_ACCEPTED) }
    let(:job) { described_class.new }

    before do
      child
      # The job keeps the rows it loaded before publishing them.
      job.instance_variable_set(:@pub_list, [Publication.find(root.id)])
      Publication.where(id: [root.id, child.id]).update_all(state: Publication::STATE_COMPLETED) # rubocop:disable Rails/SkipsModelValidations
      allow_any_instance_of(Publication).to receive(:json_ld) do |pub| # rubocop:disable RSpec/AnyInstance
        pub.state == Publication::STATE_COMPLETED ? { 'id' => pub.id } : {}
      end
    end

    it 'stores each record as published, roots and descendants alike' do
      job.send(:store_json_ld)

      expect(root.reload.json_ld_record).to eq('id' => root.id)
      expect(child.reload.json_ld_record).to eq('id' => child.id)
    end
  end
end
