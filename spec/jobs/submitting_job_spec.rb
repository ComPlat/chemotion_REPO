# frozen_string_literal: true

require 'rails_helper'

# max_attempts is 1 and failed jobs are kept, so a refused duplicate used to stay
# in the queue as a failed job, inviting a rerun.
describe SubmittingJob do
  let(:user) { create(:person) }
  let(:sample) { create(:sample, creator: user) }
  let(:params) { { id: sample.id, analysesIds: [], license: 'CC BY' } }

  before do
    create(:channel, subject: Channel::SUBMITTING, channel_type: 8)
    create(:publication, original_element: sample, state: Publication::STATE_PENDING, published_by: user.id)
  end

  it 'discards a refused duplicate submission' do
    expect { described_class.perform_now(params, 'Sample', [user.id], user.id) }.not_to raise_error
  end

  it 'still raises any other failure' do
    allow_any_instance_of(Repo::Submission).to receive(:submitting).and_raise('boom') # rubocop:disable RSpec/AnyInstance

    expect { described_class.perform_now(params, 'Sample', [user.id], user.id) }.to raise_error(RuntimeError, 'boom')
  end
end
