# frozen_string_literal: true

require 'rails_helper'

describe BulkSubmittingJob do
  let(:bundle) { instance_double(Collection, id: 42) }
  let(:params) do
    { elements: [{ type: 'Sample', id: 1, analysesIds: [11] },
                 { type: 'Reaction', id: 2, analysesIds: [21] },
                 { type: 'Sample', id: 3, analysesIds: [31] }],
      embargo: 0, license: 'CC BY', reviewers: [] }
  end
  let(:embargoes) { [] }

  def submission(fails: false)
    instance_double(Repo::Submission, embargo_collection: bundle).tap do |s|
      if fails
        allow(s).to receive(:submitting).and_raise(StandardError, 'boom')
      else
        allow(s).to receive(:submitting)
      end
    end
  end

  before { allow(Publication).to receive(:repo_log_exception) }

  it 'sends the elements after the first into the bundle it created' do
    allow(Repo::Submission).to receive(:new) do |args|
      embargoes << args[:embargo]
      submission
    end

    described_class.perform_now(params, [5], 5)

    expect(embargoes).to eq([0, 42, 42])
  end

  it 'goes on after a failed element, so the next one creates the bundle' do
    results = [submission(fails: true), submission, submission]
    allow(Repo::Submission).to receive(:new) do |args|
      embargoes << args[:embargo]
      results.shift
    end

    described_class.perform_now(params, [5], 5)

    expect(embargoes).to eq([0, 0, 42])
    expect(Publication).to have_received(:repo_log_exception).once
  end

  it 'goes on when logging a failure fails' do
    allow(Publication).to receive(:repo_log_exception).and_raise(ActiveRecord::NotNullViolation)
    results = [submission(fails: true), submission, submission]
    allow(Repo::Submission).to receive(:new) do |args|
      embargoes << args[:embargo]
      results.shift
    end

    described_class.perform_now(params, [5], 5)

    expect(embargoes).to eq([0, 0, 42])
  end

  it 'keeps an existing bundle' do
    allow(Repo::Submission).to receive(:new) do |args|
      embargoes << args[:embargo]
      submission
    end

    described_class.perform_now(params.merge(embargo: 7), [5], 5)

    expect(embargoes).to eq([7, 7, 7])
  end
end
