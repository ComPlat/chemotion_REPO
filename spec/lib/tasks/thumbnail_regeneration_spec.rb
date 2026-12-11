# frozen_string_literal: true

require 'rails_helper'
require 'rake'

Rails.application.load_tasks unless Rake::Task.task_defined?('attachments:regenerate_thumbnails')

# Thumbnails made before the size went from 128 to 800 px blur in the 400 px hover popup.
describe ThumbnailRegeneration do
  let(:attachment) { create(:attachment, :with_png_image) }
  let(:record_path) { Rails.root.join('tmp', "regenerate_thumbnails_spec_#{SecureRandom.hex(4)}.txt") }

  after { FileUtils.rm_f(record_path) }

  # Building a thumbnail takes ImageMagick's convert, which the CI image lacks
  # (spec/support/binary_availability.rb). Examples that only look attachments
  # up are tagged :no_thumbnails and run anyway.
  before do |example|
    skip_unless_binary_available('convert') unless example.metadata[:no_thumbnails]
    allow($stdout).to receive(:write)
  end

  def thumbnail_path(att = attachment)
    att.attachment(:thumbnail).url
  end

  def dimensions(att = attachment)
    MiniMagick::Image.new(thumbnail_path(att)).dimensions
  end

  # What an upload made under the old setting.
  def make_old(att = attachment)
    MiniMagick::Image.new(thumbnail_path(att)).resize('128x128!')
  end

  def run(apply: true, limit: nil)
    ThumbnailRegenerationTask.run(apply: apply, limit: limit, out: record_path)
  end

  it 'starts from an 800 px thumbnail for a new upload' do
    expect(dimensions).to eq([800, 800])
  end

  context 'with a thumbnail from before the size change' do
    before { make_old }

    it 'leaves the file alone on a dry run' do
      counts = run(apply: false)

      expect(counts[:would_rebuild]).to eq(1)
      expect(dimensions).to eq([128, 128])
      expect(File.read(record_path)).to include("\t#{attachment.id}\tupload.png\t128x128\twould_rebuild")
    end

    it 'rebuilds it at the configured size' do
      counts = run

      expect(counts[:rebuilt]).to eq(1)
      expect(dimensions).to eq([800, 800])
    end

    it 'skips it on the next run' do
      run
      counts = run

      expect(counts).to eq(current: 1)
      expect(File.readlines(record_path).size).to eq(1)
    end

    it 'does not write the attachment row' do
      expect { run }.not_to(change { Attachment.find(attachment.id).attachment_data })
    end
  end

  it 'stops at the limit' do
    second = create(:attachment, :with_png_image)
    make_old
    make_old(second)

    counts = run(limit: 1)

    expect(counts[:rebuilt]).to eq(1)
    expect([dimensions, dimensions(second)]).to contain_exactly([800, 800], [128, 128])
  end

  it 'rebuilds the thumbnail of a PDF' do
    pdf = create(:attachment, :with_pdf)
    make_old(pdf)

    run

    expect(dimensions(pdf)).to eq([800, 800])
  end

  # Saving an annotation renders it into the thumbnail; a rebuild from the original would drop it.
  it 'builds an annotated image from its annotated copy' do
    make_old
    annotated = "#{attachment.attachment_data['id']}_annotated.png"
    # A mark over the middle of the image, where the thumbnail is checked.
    MiniMagick::Tool::Convert.new do |convert|
      convert << attachment.attachment.url
      convert.fill('red').draw('rectangle 300,200 660,440')
      convert << "png:#{File.join(attachment.attachment.storage.directory, annotated)}"
    end
    data = attachment.attachment_data.deep_dup
    data['derivatives']['annotation']['annotated_file_location'] = annotated
    attachment.update_column(:attachment_data, data) # rubocop:disable Rails/SkipsModelValidations

    run

    expect(dimensions).to eq([800, 800])
    pixel = MiniMagick::Image.new(thumbnail_path)['%[pixel:p{400,400}]']
    expect(pixel).to match(/\A(srgb\(25[0-5],[0-5],[0-5]\)|red)\z/)
  end

  it 'counts a thumbnail it could not rebuild as failed' do
    make_old
    allow(Thumbnailer::Resize).to receive(:process).and_return(nil)

    expect(run[:failed]).to eq(1)
    expect(dimensions).to eq([128, 128])
  end

  # Thumbnailer caches by content and leaves the unconverted copy behind when a conversion fails.
  it 'does not take the original left by a failed conversion as the thumbnail' do
    make_old
    allow(Thumbnailer::Resize).to receive(:process).and_return(nil)
    expect(run[:failed]).to eq(1)

    allow(Thumbnailer::Resize).to receive(:process).and_call_original
    expect(run[:rebuilt]).to eq(1)
    expect(dimensions).to eq([800, 800])
  end

  # Thumbnailer's config is global: in a web process, uploads on other threads would build there too.
  it 'leaves the config of Thumbnailer alone' do
    make_old

    expect { run }.not_to(change { Thumbnailer.config.to_h })
  end

  # Moved from /tmp onto another file system, it would be rewritten in place while a page loads it.
  it 'renames the new thumbnail over the old one from beside it' do
    make_old
    allow(File).to receive(:rename).and_call_original

    expect(run[:rebuilt]).to eq(1)
    expect(File).to have_received(:rename).with(a_string_starting_with("#{thumbnail_path}."), thumbnail_path)
  end

  it 'leaves no staged copy beside the thumbnail when the rename fails' do
    make_old
    allow(File).to receive(:rename).and_raise(Errno::EACCES)

    expect(run[:error]).to eq(1)
    expect(Dir.glob("#{thumbnail_path}.*")).to be_empty
    expect(dimensions).to eq([128, 128])
  end

  # Thumbnailer.create converts in a file named after the bytes, which an upload or another rebuild
  # of the same bytes would be converting in at the same time.
  context 'with the file Thumbnailer.create converts the same bytes in' do
    let(:cache_file) { Thumbnailer.send(:cache_file, attachment.attachment.url) }

    before { make_old }

    after { FileUtils.rm_f(cache_file) }

    it 'leaves it alone' do
      File.write(cache_file, 'an upload being converted')

      expect(run[:rebuilt]).to eq(1)
      expect(File.read(cache_file)).to eq('an upload being converted')
    end

    it 'leaves no copy of the original there when the conversion fails' do
      allow(Thumbnailer::Resize).to receive(:process).and_return(nil)

      expect(run[:failed]).to eq(1)
      expect(File).not_to exist(cache_file)
    end
  end

  it 'counts an attachment whose original file is gone' do
    make_old
    FileUtils.rm_f(attachment.attachment.url)

    expect(run[:missing_original]).to eq(1)
    expect(dimensions).to eq([128, 128])
  end

  it 'counts an original the thumbnailer cannot read' do
    make_old
    data = attachment.attachment_data.deep_dup
    data['metadata']['mime_type'] = 'application/octet-stream'
    attachment.update_columns(attachment_data: data, filename: 'upload.xyz') # rubocop:disable Rails/SkipsModelValidations

    expect(run[:unsupported]).to eq(1)
  end

  it 'records an error and goes on with the next attachment' do
    second = create(:attachment, :with_png_image)
    make_old
    make_old(second)
    allow(described_class).to receive(:rebuild).and_call_original
    allow(described_class).to receive(:rebuild).with(have_attributes(id: attachment.id), anything).and_raise(IOError)

    expect(run).to include(error: 1, rebuilt: 1)
    expect(File.read(record_path)).to include("\t#{attachment.id}\tupload.png\t128x128\terror")
  end

  it 'rebuilds a thumbnail that is not a readable image' do
    File.write(thumbnail_path, 'not a jpeg')

    expect(run(apply: false)[:would_rebuild]).to eq(1)
  end

  it 'counts an attachment whose thumbnail file is gone' do
    FileUtils.rm_f(thumbnail_path)

    expect(run[:no_thumbnail]).to eq(1)
  end

  context 'with one publication' do
    let(:reaction) { create(:reaction) }
    let(:product) { create(:sample) }
    let(:analysis) do
      Container.create_root_container(containable: product) unless product.container
      Container.analyses_container(product.reload.container.id).first.children.create!(container_type: 'analysis')
    end
    let!(:reaction_pub) { create(:publication, element: reaction) }
    let!(:product_pub) { create(:publication, element: product, parent: reaction_pub) }
    let!(:analysis_pub) { create(:publication, element: analysis, parent: product_pub) }
    let!(:file) do
      create(:attachment, :with_png_image, attachable: analysis.children.create!(container_type: 'dataset'))
    end
    let!(:elsewhere) { create(:attachment, :with_png_image) }

    def scoped(publication)
      described_class.publication_attachments(publication.id)
    end

    it 'finds the files of a reaction through its product and the analysis', :no_thumbnails do
      expect(scoped(reaction_pub)).to contain_exactly(file)
    end

    it 'finds the files of a sample', :no_thumbnails do
      expect(scoped(product_pub)).to contain_exactly(file)
    end

    it 'finds the files of a single analysis', :no_thumbnails do
      expect(scoped(analysis_pub)).to contain_exactly(file)
    end

    it 'rebuilds only that publication, taking the id as the repository shows it' do
      make_old(file)
      make_old(elsewhere)
      task = Rake::Task['attachments:regenerate_publication_thumbnails']

      task.invoke("CRR-#{reaction_pub.id}", 'apply', record_path.to_s)
      task.reenable

      expect([dimensions(file), dimensions(elsewhere)]).to eq([[800, 800], [128, 128]])
    end

    # What the Thumbnails button on the review page runs.
    it 'rebuilds one publication and names the rebuilt attachments' do
      make_old(file)
      make_old(elsewhere)

      result = described_class.regenerate_attachments(scoped(product_pub))

      expect(result).to eq(counts: { rebuilt: 1 }, rebuilt_ids: [file.id])
      expect([dimensions(file), dimensions(elsewhere)]).to eq([[800, 800], [128, 128]])
    end

    it 'names none when the thumbnails are current' do
      result = described_class.regenerate_attachments(scoped(analysis_pub))

      expect(result).to eq(counts: { current: 1 }, rebuilt_ids: [])
    end

    describe '.published_attachments', :no_thumbnails do
      it 'finds the files of a published element' do
        expect(described_class.published_attachments('Reaction', reaction.id)).to contain_exactly(file)
        expect(described_class.published_attachments('Container', analysis.id)).to contain_exactly(file)
      end

      # It gets a publication of its own when the review accepts it.
      it 'finds the files of an analysis added under review through its element, and only those' do
        added = analysis.parent.children.create!(container_type: 'analysis')
        added_file = create(:attachment, :with_png_image, attachable: added.children.create!(container_type: 'dataset'))

        expect(described_class.published_attachments('Container', added.id)).to contain_exactly(added_file)
      end

      it 'finds nothing outside the repository' do
        unpublished = create(:sample)
        Container.create_root_container(containable: unpublished) unless unpublished.container

        expect(described_class.published_attachments('Sample', unpublished.id)).to be_nil
        expect(described_class.published_attachments('Container', unpublished.reload.container.id)).to be_nil
        expect(described_class.published_attachments('Container', elsewhere.attachable_id)).to be_nil
      end
    end
  end
end
