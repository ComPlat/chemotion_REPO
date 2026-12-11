# frozen_string_literal: true

require 'rails_helper'

describe Repo::CurationDetails do
  it 'takes the inconsistent signals from the supervisor result' do
    nmr = [{ 'analysis_id' => 7, 'nmr_llm_result' => { 'rule_based_errors' => [] },
             'nmr_supervisor_result' => { 'signals' => [{ 'shift' => '161.4', 'consistent' => false,
                                                          'issues' => ['multiplicity missing'] }] } }]

    expect(described_class.notes('nmr', described_class.details('nmr', nmr)))
      .to eq(['analysis 7: 161.4 ppm: multiplicity missing'])
  end

  it 'flags an MS analysis whose HRMS does not match' do
    ms = { 'results' => [{ 'analysis_id' => 8, 'success' => true, 'llm_check' => { 'consistent' => true },
                           'rule_check' => { 'valid' => false,
                                             'hrms' => { 'present' => true, 'formula' => 'C2H6O', 'calcd' => 46.04,
                                                         'found' => 47.1, 'calcd_found_ppm' => 2300,
                                                         'calcd_matches_found' => false } } }] }

    expect(described_class.notes('ms', described_class.details('ms', ms)).first)
      .to include('analysis 8: HRMS C2H6O calcd 46.04 / found 47.1', 'does not match')
  end

  it 'copes with raw output it does not know' do
    expect(described_class.details('nmr', 'unexpected')).to eq('analyses' => [])
  end

  it 'marks an agent whose LLM call failed as an error' do
    summary = { 'status' => 'ok', 'error' => nil }
    described_class.apply(summary, 'description', 'success' => false, 'error' => 'LLM request failed: 401')

    expect(summary['error']).to eq('LLM request failed: 401')
  end
end
