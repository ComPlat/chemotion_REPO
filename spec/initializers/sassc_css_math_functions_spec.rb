# frozen_string_literal: true

require 'rails_helper'

# config/initializers/sassc_css_math_functions.rb wraps CSS min()/max() of an
# @import-ed .css file in calc() so LibSass does not run them as Sass functions.
# rubocop:disable RSpec/DescribeClass
RSpec.describe 'SassC CSS math functions in imported .css' do
  let(:extension) { SassC::Rails::Importer::CSSExtension.new }
  let(:dir) { Dir.mktmpdir }
  let(:min_rule) { '.a { height: min(var(--x), calc(var(--y) - 1px)); }' }

  after { FileUtils.remove_entry(dir) }

  def css_file(css)
    File.join(dir, 'vendor.css').tap { |path| File.write(path, css) }
  end

  it 'is prepended onto the sassc-rails .css importer' do
    expect(SassC::Rails::Importer::CSSExtension.ancestors).to include(SasscCssMathFunctions)
  end

  it 'reproduces the LibSass failure it works around' do
    expect { SassC::Engine.new(min_rule).render }.to raise_error(SassC::SyntaxError, /is not a number for `min'/)
  end

  it 'wraps a whole min()/max() call, nested parentheses included' do
    expect(SasscCssMathFunctions.wrap('a { b: max(var(--x), min(1px, var(--y))); }'))
      .to eq('a { b: calc(max(var(--x), min(1px, var(--y)))); }')
  end

  it 'leaves minmax() and custom functions alone' do
    css = '.g { grid-template-columns: minmax(10px, 1fr); w: --my-min(1px); }'
    expect(SasscCssMathFunctions.wrap(css)).to eq(css)
  end

  it 'hands LibSass a source that compiles and still compresses' do
    import = extension.import_for(css_file(min_rule), dir, {})
    css = SassC::Engine.new(import.source).render

    expect(css).to include('calc(min(var(--x), calc(var(--y) - 1px)))')
    expect { SassC::Engine.new(css, style: :compressed).render }.not_to raise_error
  end

  it 'leaves a .css file without min()/max() to sassc-rails' do
    import = extension.import_for(css_file('.a { color: red; }'), dir, {})

    expect(import.source).to be_nil
    expect(import.path).to eq(File.join(dir, 'vendor'))
  end
end
# rubocop:enable RSpec/DescribeClass
