# frozen_string_literal: true

require 'rails_helper'

RSpec.describe StoreJsonLdJob, :active_job do
  let(:publication) { create(:publication, state: Publication::STATE_COMPLETED) }

  def build_json_ld(missed:)
    allow(Publication).to receive(:find_by).and_return(publication)
    allow(publication).to receive(:json_ld) do
      publication.json_ld_service.ols_missed = missed
      { 'name' => 'built' }
    end
  end

  it 'stores the JSON-LD once OLS answers' do
    build_json_ld(missed: false)

    described_class.perform_now(publication.id)

    expect(publication.reload.json_ld_record).to eq('name' => 'built')
  end

  it 'fails while OLS still cannot answer, and queues no further retry', :aggregate_failures do
    build_json_ld(missed: true)

    expect { described_class.perform_now(publication.id) }.to raise_error(StoreJsonLdJob::OlsUnavailable)
    expect(described_class).not_to have_been_enqueued
  end

  it 'asks OLS even when this worker paused it' do
    JsonLd::BaseJsonLdService.ols_down_until = 10.minutes.from_now
    allow(Publication).to receive(:find_by).and_return(publication)
    paused_during_build = :unknown
    allow(publication).to receive(:json_ld) do
      paused_during_build = JsonLd::BaseJsonLdService.ols_down_until
      { 'name' => 'built' }
    end

    described_class.perform_now(publication.id)

    expect(paused_during_build).to be_nil
  end

  it 'fails when the file cannot be written' do
    allow(Publication).to receive(:find_by).and_return(publication)
    allow(publication).to receive(:json_ld).and_raise(StandardError, 'boom')

    expect { described_class.perform_now(publication.id) }.to raise_error(/not stored/)
  end

  it 'skips a publication that is no longer published' do
    publication.update_columns(state: Publication::STATE_ACCEPTED) # rubocop:disable Rails/SkipsModelValidations

    expect { described_class.perform_now(publication.id) }.not_to raise_error
  end

  it 'keeps its failed row for a rerun by hand', :aggregate_failures do
    expect(described_class.new.max_attempts).to eq 1
    expect(described_class.new.destroy_failed_jobs?).to be(false)
  end
end
