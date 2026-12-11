# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'data_folder factory' do # rubocop:disable RSpec/DescribeClass
  it 'creates as many files as asked for' do
    folder = build(:data_folder, root: Pathname.new(Dir.mktmpdir), file_count: 300)

    expect(folder.children.count(&:file?)).to eq(300)
  ensure
    FileUtils.rm_rf(folder.dirname) if folder
  end
end
