# frozen_string_literal: true

require 'rails_helper'

describe Repo::ConceptHandler do
  let(:log_path) { Rails.root.join('tmp', "init_concept_spec_#{SecureRandom.hex(4)}.log").to_s }
  let(:sample) { create(:sample) }
  let(:analysis) { create(:container) }
  let!(:root) { published(sample) }
  let!(:child) { published(analysis, parent: root) }

  before { stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'true')) }

  after { FileUtils.rm_f(log_path) }

  # A publication whose DOI belongs to its element, as the pipeline leaves it.
  def published(element, **attrs)
    create(:publication, element: element, **attrs).tap { |pub| pub.doi.update!(doiable: element) }
  end

  def run
    described_class.init_concept(log_path: log_path)
  end

  it 'gives the root and its children a concept on their own concept DOI' do
    summary = run

    expect(summary[:assigned]).to eq(2)
    [root, child].each do |pub|
      # by id: Publication only has the `concept` association when REPO_VERSIONING is on at boot
      expect(Concept.find(pub.reload.concept_id).doi.suffix).to eq("#{pub.doi.suffix}/concept")
    end
  end

  it 'creates nothing on a second run' do
    run

    expect { run }.not_to change(Concept, :count)
  end

  it 'logs to the given file' do
    run

    expect(File.read(log_path)).to include("root type:Sample, id:#{sample.id}", 'summary: ')
  end

  context 'when a root fails part-way' do
    let(:other) { published(create(:sample)) }

    before do
      other
      allow(described_class).to receive(:process_publication_by_type).and_call_original
      allow(described_class).to receive(:process_publication_by_type)
        .with(having_attributes(id: child.id), any_args).and_raise('boom')
    end

    it 'rolls that root back and carries on with the next', :aggregate_failures do
      summary = run

      expect(summary[:roots_failed]).to eq(1)
      expect(root.reload.concept_id).to be_nil
      expect(Concept.joins(:doi).where(dois: { suffix: "#{root.doi.suffix}/concept" })).to be_empty
      expect(other.reload.concept_id).to be_present
      expect(File.read(log_path)).to include("ERROR root publication #{root.id}: RuntimeError: boom")
    end
  end

  context 'when two publications share one DOI' do
    let!(:twin) { create(:publication, element: sample, doi: root.doi) }

    it 'gives them the same concept' do
      run

      expect(twin.reload.concept_id).to eq(root.reload.concept_id)
    end
  end

  context 'with a new version of the sample' do
    let(:version) { create(:sample) }
    let(:previous_id) { sample.id }
    let!(:version_root) { published(version) }

    before do
      data = (version.tag.taggable_data || {}).merge('previous_version' => { 'id' => previous_id })
      version.tag.update!(taggable_data: data)
    end

    it 'joins the concept of the version before it' do
      run

      expect(version_root.reload.concept_id).to eq(root.reload.concept_id)
    end

    context 'when the previous version has no publication' do
      let(:previous_id) { create(:sample).id }

      it 'starts a concept of its own', :aggregate_failures do
        run

        expect(Concept.find(version_root.reload.concept_id).doi.suffix).to eq("#{version_root.doi.suffix}/concept")
        expect(File.read(log_path)).to include('previous version has no publication to join')
      end
    end

    context 'when the previous version is retracted' do
      before { root.update!(state: 'retracted') }

      it 'starts a concept of its own' do
        run

        expect(version_root.reload.concept_id).to be_present
      end
    end

    context 'when the previous version has no concept yet' do
      # a DOI that does not belong to the element is skipped, so this root never gets a concept
      before { root.doi.update!(doiable: nil) }

      it 'leaves the version for a later run instead of failing the root', :aggregate_failures do
        summary = run

        expect(summary[:roots_failed]).to eq(0)
        expect(version_root.reload.concept_id).to be_nil
        expect(File.read(log_path)).to include("previous version's publication #{root.id} has no concept yet")
      end
    end
  end

  context 'when the concept on that DOI was soft-deleted' do
    let!(:deleted) { Concept.create_for_doi!(root.doi).tap(&:destroy) }

    it 'brings it back instead of creating a second one', :aggregate_failures do
      run

      expect(Concept.with_deleted.joins(:doi).where(dois: { suffix: "#{root.doi.suffix}/concept" }).count).to eq(1)
      expect(root.reload.concept_id).to eq(deleted.id)
      expect(deleted.reload.deleted_at).to be_nil
    end
  end

  it 'refuses to run with versioning off' do
    stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'false'))

    expect { run }.to raise_error(/REPO_VERSIONING is not true/)
  end
end
