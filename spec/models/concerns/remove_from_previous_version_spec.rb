# frozen_string_literal: true

require 'rails_helper'

# A declined new version is soft-deleted. Its id must leave the versions list of
# every earlier version, or a later new version picks the deleted element.
RSpec.describe 'removing a new version from its chain' do # rubocop:disable RSpec/DescribeClass
  %i[sample reaction].each do |kind|
    describe "a #{kind}" do
      let(:first) { create(kind) }
      let(:second) { create(kind) }
      let(:declined) { create(kind) }
      let(:chain) { [first, second, declined] }

      def tag!(element, data)
        element.tag.update!(taggable_data: (element.tag.taggable_data || {}).merge(data))
      end

      def versions(element)
        element.reload.tag.taggable_data['versions']
      end

      before do
        ids = chain.map(&:id)
        chain.each_cons(2) do |older, newer|
          tag!(older, 'new_version' => { 'id' => newer.id })
          tag!(newer, 'previous_version' => { 'id' => older.id })
        end
        chain.each { |element| tag!(element, 'versions' => ids) }
      end

      context 'with versioning on' do
        before do
          stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'true'))
          declined.destroy
        end

        it 'drops the declined id from every earlier version' do
          expect(versions(first)).to contain_exactly(first.id, second.id)
          expect(versions(second)).to contain_exactly(first.id, second.id)
        end

        it 'makes the previous version the latest again' do
          expect(second.reload.tag.taggable_data).not_to have_key('new_version')
        end
      end

      context 'with versioning off' do
        before do
          stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'false'))
          declined.destroy
        end

        it 'leaves the versions lists alone' do
          expect(versions(first)).to eq(chain.map(&:id))
          expect(versions(second)).to eq(chain.map(&:id))
        end
      end
    end
  end
end
