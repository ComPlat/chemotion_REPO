# frozen_string_literal: true

require 'rails_helper'

# accept_new_sample runs when a reaction product has picked up analyses since
# submission and so has no publication row yet -- the reviewer's Review click is
# what creates one. It opened by reading taggable_data['previous_version']['id']
# without checking the key is there, and a product that was never a new version
# of an earlier sample carries a populated tag with no 'previous_version' in it.
#
# The two statements were dead: with REPO_VERSIONING off nothing read them back,
# and with it on both are recomputed from the same tag behind a proper guard. So
# all they did was abort the review with a NoMethodError, after save_comments had
# already written the history -- leaving the element between the two states, with
# a disabled button for the reviewer and a 401 for the submitter.
describe Repo::ReviewProcess do
  let(:user) { create(:person) }
  let(:reaction) { create(:reaction, creator: user) }
  let!(:root) do
    create(:publication, element: reaction, state: Publication::STATE_PENDING,
                         published_by: user.id, taggable_data: {})
  end

  # a plain container: accept_new_analysis is a separate concern
  let(:product) { create(:sample, creator: user, container: create(:container)) }
  let(:review_process) { described_class.new({ type: 'reaction', id: reaction.id }, user.id, 'reviewed') }

  # what a reaction product actually carries: resources and publication data, and
  # no 'previous_version' unless it really is a new version of an earlier sample
  before do
    create(:doi, doiable: product)
    product.reload
    product.tag.update!(taggable_data: { 'resources' => [{ 'resource_context_type' => 'Reaction' }],
                                         'publication' => { 'license' => 'CC BY' } })
  end

  describe '#accept_new_sample' do
    context 'when the product is not a new version of anything' do
      it 'does not raise' do
        expect { review_process.send(:accept_new_sample, root, product) }.not_to raise_error
      end

      it 'creates the publication for the product' do
        expect { review_process.send(:accept_new_sample, root, product) }
          .to change { Publication.where(element_type: 'Sample', element_id: product.id).count }.from(0).to(1)
      end

      it 'hangs the publication under the reaction root' do
        review_process.send(:accept_new_sample, root, product)

        expect(Publication.find_by(element: product).parent).to eq(root)
      end

      it 'publishes it as pending' do
        review_process.send(:accept_new_sample, root, product)

        expect(Publication.find_by(element: product).state).to eq(Publication::STATE_PENDING)
      end
    end

    # The duplicates of April 2025: the product's analyses were already published directly under
    # the reaction, and accepting the product published each of them a second time.
    context 'when an analysis of the product is already published' do
      let(:product) { create(:sample, creator: user) }
      # the sample factory gives the product one analysis; element_submit reserves its DOI first
      let(:analysis) { product.analyses.first.tap { |a| create(:doi, doiable: a) } }
      let(:pubs) { Publication.where(element: analysis) }

      it 'moves that publication under the product instead of publishing the analysis again' do
        create(:publication, element: analysis, parent: root, state: Publication::STATE_PENDING)

        review_process.send(:accept_new_sample, root, product)

        expect(pubs.map(&:parent)).to eq([Publication.find_by(element: product)])
      end

      it 'leaves a publication under another root where it is' do
        elsewhere = create(:publication, element: create(:reaction))
        create(:publication, element: analysis, parent: elsewhere)

        review_process.send(:accept_new_sample, root, product)

        expect(pubs.map(&:parent)).to eq([elsewhere])
      end

      it 'publishes an analysis again whose other publication was declined' do
        elsewhere = create(:publication, element: create(:reaction))
        create(:publication, element: analysis, parent: elsewhere, state: Publication::STATE_DECLINED)

        review_process.send(:accept_new_sample, root, product)

        expect(pubs.where(state: Publication::STATE_PENDING).map(&:parent))
          .to eq([Publication.find_by(element: product)])
      end

      it 'still publishes an analysis that has no publication' do
        analysis

        review_process.send(:accept_new_sample, root, product)

        expect(pubs.map(&:parent)).to eq([Publication.find_by(element: product)])
      end
    end

    context 'when the product has an empty tag' do
      before { product.tag.update!(taggable_data: {}) }

      it 'still creates the publication' do
        expect { review_process.send(:accept_new_sample, root, product) }
          .to change { Publication.where(element_type: 'Sample', element_id: product.id).count }.from(0).to(1)
      end
    end
  end

  # On staging an Accept without embargo runs the publishing job inline, so the publication can be
  # completed by the time the answer goes out; the review page then reloads into a 401.
  describe '#process_accepted' do
    let(:accept) { described_class.new({ type: 'reaction', id: reaction.id }, user.id, 'accepted') }

    before do
      allow(accept).to receive(:element_submit)
      allow(accept).to receive(:process_review_info).and_return({ review: {} })
    end

    it 'says published when the publishing job completed the publication' do
      allow(accept).to receive(:pub_update_state) { root.update!(state: Publication::STATE_COMPLETED) }

      expect(accept.send(:process_accepted)).to include(published: true)
    end

    it 'does not say published while the publication waits (embargo, or a queued job)' do
      allow(accept).to receive(:pub_update_state) { root.update!(state: Publication::STATE_ACCEPTED) }

      expect(accept.send(:process_accepted)).to include(published: false)
    end
  end
end
