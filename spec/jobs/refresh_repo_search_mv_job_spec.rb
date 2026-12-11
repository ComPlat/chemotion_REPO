# frozen_string_literal: true

require 'rails_helper'

# These specs exercise the refresh path against the real materialized views
# created by the migrations. They are deliberately light: they confirm that
# the job runs without raising and that newly-published rows show up in the
# union view immediately (via the delta) and remain after a refresh.
describe RefreshRepoSearchMvJob, :active_job do
  describe '#perform' do
    it 'refreshes the publication snapshot without raising' do
      expect { described_class.new.perform('MvPublicationSearchSnapshot') }.not_to raise_error
    end

    it 'is idempotent (a second call does not raise)' do
      described_class.new.perform('MvPublicationSearchSnapshot')
      expect { described_class.new.perform('MvPublicationSearchSnapshot') }.not_to raise_error
    end

    it 'rejects unsupported model names' do
      expect { described_class.new.perform('User') }.to raise_error(ArgumentError, /unsupported MV/)
    end
  end

  describe 'retry policy' do
    it 'runs at most once' do
      expect(described_class.new.max_attempts).to eq 1
    end

    it 'keeps the failed delayed_jobs row instead of destroying it' do
      expect(described_class.new.destroy_failed_jobs?).to be false
    end

    it 'exposes both to Delayed Job through the JobWrapper payload' do
      wrapper = ActiveJob::QueueAdapters::DelayedJobAdapter::JobWrapper.new(
        described_class.new('MvPublicationSearchSnapshot').serialize,
      )
      expect(wrapper.max_attempts).to eq 1
      expect(wrapper.destroy_failed_jobs?).to be false
    end
  end

  describe 'help-desk notification on failure' do
    let(:error) { ActiveRecord::StatementInvalid.new('canceling statement due to lock timeout') }

    before do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('HELPDESK').and_return('helpdesk@example.org')
      allow(MvPublicationSearchSnapshot).to receive(:refresh).and_raise(error)
      ActionMailer::Base.deliveries.clear
    end

    it 'mails the help desk and re-raises' do
      expect { described_class.new.perform('MvPublicationSearchSnapshot') }
        .to raise_error(ActiveRecord::StatementInvalid)

      mail = ActionMailer::Base.deliveries.last
      expect(mail.to).to eq ['helpdesk@example.org']
      expect(mail.subject).to include('RefreshRepoSearchMvJob', 'MvPublicationSearchSnapshot')
    end

    it 'sends nothing when HELPDESK is unset' do
      allow(ENV).to receive(:[]).with('HELPDESK').and_return(nil)

      expect { described_class.new.perform('MvPublicationSearchSnapshot') }
        .to raise_error(ActiveRecord::StatementInvalid)
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it 'does not let a mail failure mask the refresh error' do
      allow(PublicationMailer).to receive(:mail_job_error).and_raise(Net::SMTPError)

      expect { described_class.new.perform('MvPublicationSearchSnapshot') }
        .to raise_error(ActiveRecord::StatementInvalid)
    end
  end

  describe 'union view row visibility' do
    let(:fresh_pub) do
      sample = create(:sample)
      create(:publication,
             element: sample,
             state: 'completed',
             published_at: Time.current,
             deleted_at: nil)
    end

    before { fresh_pub }

    it 'sees a publication that just landed via the delta view (before refresh)' do
      expect(VPublicationSearch.exists?(publication_id: fresh_pub.id)).to be true
    end

    it 'sees the same publication after a refresh (now via the snapshot)' do
      described_class.new.perform('MvPublicationSearchSnapshot')
      expect(MvPublicationSearchSnapshot.exists?(publication_id: fresh_pub.id)).to be true
    end
  end
end
