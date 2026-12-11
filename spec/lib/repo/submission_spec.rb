# frozen_string_literal: true

require 'rails_helper'

# Covers what a submitter is told when a submission does not survive the build,
# and the pending badge the API puts on the original element before queueing the
# job — the build transaction cannot roll that one back.
describe Repo::Submission do
  let(:user) { create(:person) }
  let(:sample) { create(:sample, creator: user) }
  let!(:channel) { create(:channel, subject: Channel::SUBMITTING, channel_type: 8) }

  let(:submission) do
    described_class.new(
      user_id: user.id,
      type: 'Sample',
      id: sample.id,
      author_ids: [user.id],
      analyses_ids: [],
      license: 'CC BY-SA',
    )
  end

  let(:last_message) { Message.where(channel_id: channel.id).order(:id).last }

  # SubmissionHelpers#tag_as_submitted, run by the API before the job is queued.
  before do
    sample.tag.update!(taggable_data: (sample.tag.taggable_data || {}).merge(publish_pending: true))
  end

  describe 'creating a new embargo bundle' do
    before { allow(Repo::EmbargoHandler).to receive(:find_or_create_embargo) }

    def build(args)
      described_class.new(user_id: user.id, type: 'Sample', id: sample.id, author_ids: [user.id],
                          analyses_ids: [], license: 'CC BY', embargo: 0, **args)
    end

    it 'creates the bundle for the submitter' do
      build({}).send(:find_or_create_embargo)

      expect(Repo::EmbargoHandler).to have_received(:find_or_create_embargo).with(0, user)
    end
  end

  context 'when the build fails' do
    before { allow(submission).to receive(:create_publication_tag).and_raise('boom') }

    it 're-raises the original exception' do
      expect { submission.submitting }.to raise_error(RuntimeError, 'boom')
    end

    it 'notifies the submitter' do
      expect { submission.submitting }.to raise_error(RuntimeError)

      expect(last_message.created_by).to eq(user.id)
      expect(last_message.content['data']).to include('could not be completed')
    end

    it 'flags that notification as an error' do
      expect { submission.submitting }.to raise_error(RuntimeError)

      expect(last_message.content['level']).to eq('error')
    end

    it 'delivers that notification to the submitter' do
      expect { submission.submitting }.to raise_error(RuntimeError)

      expect(Notification.exists?(message_id: last_message.id, user_id: user.id)).to be true
    end

    it 'takes the pending badge off the original element' do
      expect { submission.submitting }.to raise_error(RuntimeError)

      expect(sample.tag.reload.taggable_data).not_to have_key('publish_pending')
    end
  end

  # The admin notification is written from the same rescue that re-raises, and
  # inside the build transaction it runs on a connection PostgreSQL has already
  # given up on: it raised PG::InFailedSqlTransaction and that replaced the
  # exception it was called to log, so every such failure surfaced as
  # "current transaction is aborted" instead of its own cause.
  context 'when the build fails and the admin notification cannot be written' do
    before do
      allow(submission).to receive(:create_publication_tag).and_raise('boom')
      allow(User).to receive(:find_by).and_call_original
      allow(User).to receive(:find_by).with(name_abbreviation: 'CHI')
                                      .and_raise(ActiveRecord::StatementInvalid, 'PG::InFailedSqlTransaction')
    end

    it 're-raises the original exception, not the logging failure' do
      expect { submission.submitting }.to raise_error(RuntimeError, 'boom')
    end

    it 'still notifies the submitter' do
      expect { submission.submitting }.to raise_error(RuntimeError)

      expect(last_message.content['data']).to include('could not be completed')
    end

    it 'still takes the pending badge off the original element' do
      expect { submission.submitting }.to raise_error(RuntimeError)

      expect(sample.tag.reload.taggable_data).not_to have_key('publish_pending')
    end
  end

  context 'when the element already has a submission awaiting review' do
    before do
      create(:publication, original_element: sample, state: Publication::STATE_PENDING, published_by: user.id)
    end

    it 'refuses the second submission' do
      expect { submission.submitting }.to raise_error(described_class::DuplicateSubmissionError)
    end

    it 'tells the submitter why' do
      expect { submission.submitting }.to raise_error(described_class::DuplicateSubmissionError)

      expect(last_message.created_by).to eq(user.id)
      expect(last_message.content['data']).to include('already has a submission awaiting review')
    end

    it 'keeps the badge, which belongs to the pending submission' do
      expect { submission.submitting }.to raise_error(described_class::DuplicateSubmissionError)

      expect(sample.tag.reload.taggable_data['publish_pending']).to be true
    end
  end

  # Revised through the review, not submitted again.
  context 'when the element has a submission sent back for revision' do
    before do
      create(:publication, original_element: sample, state: Publication::STATE_REVIEWED, published_by: user.id)
    end

    it 'refuses the second submission' do
      expect { submission.submitting }.to raise_error(described_class::DuplicateSubmissionError)
    end
  end

  context 'when the element has a declined submission' do
    before do
      create(:publication, original_element: sample, state: Publication::STATE_DECLINED, published_by: user.id)
    end

    it 'does not count it' do
      allow(submission).to receive(:create_publication_tag).and_raise('boom')

      expect { submission.submitting }.to raise_error(RuntimeError, 'boom')
    end
  end

  # A new version is published as itself, so its submission has no original element.
  context 'when a new version already has a submission in review' do
    let(:state) { Publication::STATE_REVIEWED }

    before do
      sample.tag.update!(taggable_data: sample.tag.taggable_data.merge('previous_version' => { 'id' => 1 }))
      create(:publication, element: sample, state: state, published_by: user.id)
    end

    it 'refuses the second submission' do
      expect { submission.submitting }.to raise_error(described_class::DuplicateSubmissionError)
    end

    it 'keeps the badge' do
      expect { submission.submitting }.to raise_error(described_class::DuplicateSubmissionError)

      expect(sample.tag.reload.taggable_data['publish_pending']).to be true
    end

    context 'when that submission was declined' do
      let(:state) { Publication::STATE_DECLINED }

      it 'does not count it' do
        allow(submission).to receive(:create_publication_tag).and_raise('boom')

        expect { submission.submitting }.to raise_error(RuntimeError, 'boom')
      end
    end
  end

  # An element that is not a new version is copied on submission; publications of
  # the element itself are none of this check's business.
  context 'when an element that is not a new version has a publication of its own' do
    before { create(:publication, element: sample, state: Publication::STATE_PENDING, published_by: user.id) }

    it 'does not count it' do
      allow(submission).to receive(:create_publication_tag).and_raise('boom')

      expect { submission.submitting }.to raise_error(RuntimeError, 'boom')
    end
  end
end
