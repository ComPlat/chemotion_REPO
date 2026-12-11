# frozen_string_literal: true

require 'rails_helper'

# Guards the bridge that lets an ActiveJob declare its own retry policy:
# Delayed Job asks the payload object (JobWrapper), not the job class.
# rubocop:disable RSpec/DescribeClass
describe 'delayed_job_active_job_max_attempts initializer' do
  def wrapper_for(job)
    ActiveJob::QueueAdapters::DelayedJobAdapter::JobWrapper.new(job.serialize)
  end

  describe '#max_attempts' do
    it 'delegates to a job that declares one' do
      expect(wrapper_for(RefreshRepoSearchMvJob.new('MvPublicationSearchSnapshot')).max_attempts).to eq 1
    end

    it 'returns nil for a job that does not, keeping the global default' do
      expect(wrapper_for(RefreshRepoSearchMvCronJob.new).max_attempts).to be_nil
    end
  end

  describe '#destroy_failed_jobs?' do
    it 'delegates to a job that declares one' do
      expect(wrapper_for(RefreshRepoSearchMvJob.new('MvPublicationSearchSnapshot')).destroy_failed_jobs?).to be false
    end

    # The wrapper always responds to destroy_failed_jobs?, so Delayed Job stops
    # consulting Delayed::Worker.destroy_failed_jobs itself — the fallback here
    # has to reproduce it, or every job would start keeping its failed rows.
    it 'falls back to the global setting for a job that does not' do
      expect(wrapper_for(RefreshRepoSearchMvCronJob.new).destroy_failed_jobs?)
        .to eq Delayed::Worker.destroy_failed_jobs
    end
  end

  describe 'lookup failures' do
    it 'degrades to the defaults when the job class cannot be resolved' do
      wrapper = ActiveJob::QueueAdapters::DelayedJobAdapter::JobWrapper.new('job_class' => 'NoSuchJobAnywhere')
      expect(wrapper.max_attempts).to be_nil
      expect(wrapper.destroy_failed_jobs?).to eq Delayed::Worker.destroy_failed_jobs
    end
  end
end
# rubocop:enable RSpec/DescribeClass
