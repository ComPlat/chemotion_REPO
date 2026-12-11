# frozen_string_literal: true

require 'rails_helper'

describe EmbargoReleaseJob do
  let(:key) { Repo::EmbargoReleaseRequest::KEY }
  let(:user) { create(:person) }

  def bundle(label, request: nil, state: Publication::STATE_PENDING)
    col = create(:collection, user_id: user.id, label: label)
    data = { 'label' => label }
    data[key] = request if request
    create(:publication, element: col, state: state, published_by: user.id, published_at: nil, taggable_data: data)
  end

  def request_by(requester)
    { 'requested_by' => requester.id, 'requested_at' => Time.now.utc.iso8601 }
  end

  describe '#perform' do
    before { allow(Message).to receive(:create_msg_notification) }

    it 'releases the requested bundles as their requester and clears the requests' do
      requested = bundle('AB_1', request: request_by(user))
      allow(Repo::EmbargoHandler).to receive(:release_embargo).and_return(message: 'released')

      described_class.perform_now

      expect(Repo::EmbargoHandler).to have_received(:release_embargo).with(requested.element_id, user.id)
      expect(requested.reload.taggable_data).not_to have_key(key)
      expect(Message).not_to have_received(:create_msg_notification)
    end

    # Through the real request and release_embargo; only the per-entry submission, the move under
    # 'Published Elements' and the publishing job are stubbed.
    it 'releases a requested bundle end to end' do
      requested = bundle('AB_9')
      sample = create(:sample)
      CollectionsSample.create!(sample: sample, collection: requested.element)
      create(:publication, element: sample, state: Publication::STATE_ACCEPTED, published_by: user.id)
      allow(Repo::ReviewProcess).to receive(:new).and_return(instance_double(Repo::ReviewProcess, element_submit: nil))
      allow(Repo::EmbargoHandler).to receive(:handle_embargo_collections)
      allow(ChemotionEmbargoPubchemJob).to receive_messages(perform_now: nil, perform_later: nil,
                                                            set: ChemotionEmbargoPubchemJob)
      Repo::EmbargoReleaseRequest.request(requested.element_id, user.id)

      described_class.perform_now

      expect(requested.reload.state).to eq(Publication::STATE_ACCEPTED)
      expect(requested.taggable_data).not_to have_key(key)
      expect(Repo::ReviewProcess).to have_received(:new).once
    end

    it 'leaves bundles nobody asked to release, and released ones, alone' do
      bundle('AB_2')
      bundle('AB_3', request: request_by(user), state: Publication::STATE_COMPLETED)
      allow(Repo::EmbargoHandler).to receive(:release_embargo)

      described_class.perform_now

      expect(Repo::EmbargoHandler).not_to have_received(:release_embargo)
    end

    # The bundle can change between the request and the night; the release checks it again.
    it 'tells the requester why the release did not run and drops the request' do
      requested = bundle('AB_4', request: request_by(user))
      allow(Repo::EmbargoHandler).to receive(:release_embargo)
        .and_return(error: "not all elements have been 'accepted'.")

      described_class.perform_now

      expect(requested.reload.taggable_data).not_to have_key(key)
      expect(Message).to have_received(:create_msg_notification).with(
        hash_including(channel_subject: Channel::PUBLICATION_REVIEW, message_from: user.id,
                       data_args: { subject: a_string_including('AB_4', 'not all elements') }),
      )
    end

    # The nightly run reads the list first; a cancel can land before it gets to the bundle.
    it 'skips a bundle whose release was cancelled after the list was read' do
      listed = bundle('AB_7', request: request_by(user))
      allow(described_class).to receive(:requested).and_return([listed])
      Repo::EmbargoReleaseRequest.cancel(listed.element_id, user.id)
      allow(Repo::EmbargoHandler).to receive(:release_embargo)

      described_class.perform_now

      expect(Repo::EmbargoHandler).not_to have_received(:release_embargo)
    end

    # A release that stopped half-way cannot just be requested again; the administrators are told.
    it 'tells the requester an administrator finishes a release that stopped half-way' do
      requested = bundle('AB_8', request: request_by(user))
      allow(Repo::EmbargoHandler).to receive(:release_embargo).and_return(error: 'DataCite is down', aborted: true)

      described_class.perform_now

      expect(Message).to have_received(:create_msg_notification).with(
        hash_including(data_args: { subject: a_string_including('AB_8', 'DataCite is down', 'administrator') }),
      )
      expect(Message).not_to have_received(:create_msg_notification)
        .with(hash_including(data_args: { subject: a_string_including('request the release again') }))
      expect(requested.reload.taggable_data).not_to have_key(key)
    end

    it 'goes on with the next bundle when one raises' do
      first = bundle('AB_5', request: request_by(user))
      second = bundle('AB_6', request: request_by(user))
      allow(Repo::EmbargoHandler).to receive(:release_embargo).with(first.element_id, user.id).and_raise('boom')
      allow(Repo::EmbargoHandler).to receive(:release_embargo).with(second.element_id, user.id)
                                                              .and_return(message: 'ok')

      described_class.perform_now

      expect(Repo::EmbargoHandler).to have_received(:release_embargo).with(second.element_id, user.id)
      expect(first.reload.taggable_data).not_to have_key(key)
    end
  end

  describe '.next_run_at' do
    around do |example|
      saved = ENV.fetch(described_class::CRON_VARIABLE, nil)
      example.run
    ensure
      ENV[described_class::CRON_VARIABLE] = saved
    end

    # The row's schedule wins over the one the ENV would give.
    it 'takes the run_at of the scheduled cron row' do
      described_class.set(cron: '30 3 * * * UTC').perform_later
      row = Delayed::Job.where('handler LIKE ?', '%EmbargoReleaseJob%').where.not(cron: nil).first

      expect([row.run_at.utc.hour, row.run_at.min]).to eq([3, 30])
      expect(described_class.next_run_at).to eq(row.run_at)
    end

    # While the run is on (or the worker is behind), the row's run_at has passed and that run has
    # read its list already: a request made now waits for the next run.
    it 'gives the next time of the row schedule once its run_at has passed' do
      described_class.set(cron: '30 3 * * * UTC').perform_later
      Delayed::Job.where('handler LIKE ?', '%EmbargoReleaseJob%').update_all(run_at: 1.hour.ago) # rubocop:disable Rails/SkipsModelValidations

      next_run = described_class.next_run_at

      expect(next_run).to be > Time.current
      expect([next_run.utc.hour, next_run.min]).to eq([3, 30])
    end

    it 'falls back to the configured schedule, 23:00 Berlin time by default' do
      ENV.delete(described_class::CRON_VARIABLE)

      next_run = described_class.next_run_at.in_time_zone('Europe/Berlin')

      expect([next_run.hour, next_run.min]).to eq([23, 0])
      expect(next_run).to be > Time.current
    end

    it 'is nil when the job is disabled' do
      ENV[described_class::CRON_VARIABLE] = 'disabled'

      expect(described_class.next_run_at).to be_nil
    end
  end
end
