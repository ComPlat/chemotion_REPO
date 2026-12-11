# frozen_string_literal: true

require 'fileutils'
require 'tmpdir'
require 'yaml'

require_relative '../../../lib/chemotion/version_sources'

# Deliberately Rails-free: the parser only touches files, so the suite can run standalone
# with `bundle exec rspec --options /dev/null spec/lib/chemotion/version_sources_spec.rb`.
RSpec.describe Chemotion::VersionSources do
  subject(:sources) { described_class.new(root: root) }

  let(:root) { Pathname.new(Dir.mktmpdir) }

  # Mirrors the real Gemfile.lock: the resolved version sits in the four-space `specs`
  # section, while DEPENDENCIES repeats it as `(= 2.1.1)`.
  let(:gemfile_lock) do
    <<~LOCK
      GEM
        remote: https://rubygems.org/
        specs:
          labimotion (2.1.1)
            grape (~> 1.5)

      DEPENDENCIES
        labimotion (= 2.1.1)
    LOCK
  end

  let(:package_json) do
    JSON.dump(
      'dependencies' => {
        '@complat/react-spectra-editor' => '1.7.1', # exact pin
        'chem-generic-ui' => '^2.2.2', # range - only yarn.lock can resolve it
        'chem-generic-ui-viewer' => '^1.7.0',
      },
    )
  end

  # The trap: react-spectra-editor appears twice, the transitive 1.3.5 entry first.
  let(:yarn_lock) do
    <<~LOCK
      "@complat/chem-spectra-client@1.0.0":
        version "1.0.0"
        dependencies:
          "@complat/react-spectra-editor" "1.3.5"

      "@complat/react-spectra-editor@1.3.5":
        version "1.3.5"
        resolved "https://registry.yarnpkg.com/@complat/react-spectra-editor/-/react-spectra-editor-1.3.5.tgz"

      "@complat/react-spectra-editor@^1.7.0":
        version "1.7.1"
        resolved "https://registry.yarnpkg.com/@complat/react-spectra-editor/-/react-spectra-editor-1.7.1.tgz"

      chem-generic-ui-viewer@^1.7.0:
        version "1.7.0"

      chem-generic-ui@^2.2.2:
        version "2.2.2"
        resolved "https://registry.yarnpkg.com/chem-generic-ui/-/chem-generic-ui-2.2.2.tgz"
    LOCK
  end

  # SPECTRA carries a `v`, CONVERTER does not; KETCHER points at a branch and IMG_INDIGO
  # uses a Docker `:tag` instead of `@` - the parser must not choke on either.
  let(:service_dependencies) do
    <<~DEPS
      #syntax=v1
      CONVERTER=ComPlat/chemotion-converter-app@1.8.0
      KETCHER=ptrxyz/chemotion-ketchersvc@main
      SPECTRA=ComPlat/chem-spectra-app@v1.4.0
      IMG_INDIGO=epmlsop/indigo-service:1.35.0-rc.2
    DEPS
  end

  let(:version_file) do
    <<~VERSION
      version: v3.0.2
      base_revision: e6ea2a9393b3a12b0bf613495642f8178de39428
      current_revision: e6ea2a9393b3a12b0bf613495642f8178de39428
      eln_version: v3.1.2
      labimotion_version: v0.0.0
      spectra_version: v0.0.0
    VERSION
  end

  def write_source(name, content)
    File.write(root.join(name), content)
  end

  before do
    write_source('Gemfile.lock', gemfile_lock)
    write_source('package.json', package_json)
    write_source('yarn.lock', yarn_lock)
    write_source('.service-dependencies', service_dependencies)
    write_source('VERSION', version_file)
  end

  after { FileUtils.remove_entry(root) }

  describe '#versions' do
    it 'reads the resolved labimotion version from the Gemfile.lock specs section' do
      expect(sources.versions['labimotion_version']).to eq 'v2.1.1'
    end

    it 'takes the exact npm pin from package.json rather than the first yarn.lock hit' do
      expect(sources.versions['spectra_version']).to eq 'v1.7.1'
    end

    it 'resolves a caret range through yarn.lock' do
      expect(sources.versions['generic_ui_version']).to eq 'v2.2.2'
    end

    it 'keeps the single leading v of an already v-prefixed source' do
      expect(sources.versions['spectra_backend_version']).to eq 'v1.4.0'
    end

  end

  context 'when a ranged package also has a transitive entry of the same name' do
    let(:package_json) do
      JSON.dump('dependencies' => { '@complat/react-spectra-editor' => '^1.7.0', 'chem-generic-ui' => '^2.2.2' })
    end

    it 'resolves the direct descriptor, not the earlier transitive 1.3.5 entry' do
      expect(sources.versions['spectra_version']).to eq 'v1.7.1'
    end
  end

  context 'when Gemfile.lock is absent' do
    let(:gemfile) { "source 'https://rubygems.org'\ngem 'labimotion', '2.1.1'\n" }

    before do
      FileUtils.rm(root.join('Gemfile.lock'))
      write_source('Gemfile', gemfile)
    end

    it 'falls back to the Gemfile pin' do
      expect(sources.versions['labimotion_version']).to eq 'v2.1.1'
    end
  end

  describe 'missing sources' do
    it 'raises rather than emitting a blank version' do
      FileUtils.rm(root.join('package.json'))

      expect { sources.versions }.to raise_error(described_class::SourceError, /missing version source.*package\.json/)
    end

    it 'raises when the package is not a dependency at all' do
      write_source('package.json', JSON.dump('dependencies' => { 'chem-generic-ui' => '^2.2.2' }))

      expect { sources.versions }.to raise_error(described_class::SourceError, /react-spectra-editor is not a dep/)
    end

    it 'raises when a service dependency key is gone' do
      write_source('.service-dependencies', "KETCHER=ptrxyz/chemotion-ketchersvc@main\n")

      expect { sources.versions }.to raise_error(described_class::SourceError, /no SPECTRA= entry/)
    end

    it 'raises when a range cannot be resolved from yarn.lock' do
      write_source('yarn.lock', "chem-generic-ui@^9.9.9:\n  version \"9.9.9\"\n")

      expect { sources.versions }.to raise_error(described_class::SourceError, /no chem-generic-ui@\^2\.2\.2 entry/)
    end
  end

  describe '#version_file_content' do
    let(:rendered) { sources.version_file_content }

    it 'keeps line 1 as the version key, which reset-version-after-release.yml seds on' do
      expect(rendered.lines.first).to eq "version: v3.0.2\n"
    end

    it 'rewrites the drifted dependency keys in place, preserving key order' do
      expect(rendered.lines[4..5]).to eq ["labimotion_version: v2.1.1\n", "spectra_version: v1.7.1\n"]
    end

    it 'leaves the non-dependency keys untouched' do
      expect(rendered).to include("base_revision: e6ea2a9393b3a12b0bf613495642f8178de39428\n", "eln_version: v3.1.2\n")
    end

    it 'stays flat and comment-free for the two independent readers' do
      write_source('VERSION', rendered)

      expect(YAML.safe_load(rendered)).to eq sources.parse_version_file
    end

    it 'is idempotent' do
      write_source('VERSION', rendered)

      expect(sources.version_file_content).to eq rendered
    end
  end

  describe '#drift' do
    it 'reports the current and expected value per drifted key' do
      expect(sources.drift).to include('labimotion_version' => ['v0.0.0', 'v2.1.1'])
    end

    it 'is empty once the file has been regenerated' do
      write_source('VERSION', sources.version_file_content)

      expect(sources.drift).to be_empty
    end
  end
end
