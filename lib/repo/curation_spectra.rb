# frozen_string_literal: true

module Repo
  # The ms and nmr part of CurationDetails: their raw output comes per analysis
  # (analysis_id is the id of the analysis in the record), so their findings
  # can be put on the analysis they are about.
  module CurationSpectra
    module_function

    # { analysis id => lines } of the analyses with something to say
    def analysis_notes(details)
      Array(details['analyses']).each_with_object({}) do |a, notes|
        lines = a['notes'] || []
        notes[a['analysis_id']] = lines if a['analysis_id'] && (a['consistent'] == false || lines.any?)
      end
    end

    def notes(details)
      analysis_notes(details).flat_map { |id, lines| lines.map { |l| "analysis #{id}: #{l}" } }
    end

    def ms_analysis(result)
      rule = result['rule_check'] || {}
      llm = result['llm_check'] || {}
      consistent = result['success'] != false && rule['valid'] != false && llm['consistent'] != false
      notes = consistent ? [] : [hrms_note(rule['hrms']), ion_note(rule), llm['reason'].presence].compact
      { 'analysis_id' => result['analysis_id'], 'consistent' => consistent, 'notes' => notes }
    end

    def hrms_note(hrms)
      return unless hrms.is_a?(Hash) && hrms['present']

      verdict = hrms['calcd_matches_found'] == false ? ', does not match' : ''
      "HRMS #{hrms['formula']} calcd #{hrms['calcd']} / found #{hrms['found']} " \
        "(#{hrms['calcd_found_ppm']} ppm#{verdict})"
    end

    def ion_note(rule)
      "molecular ion not matched (#{rule['mode']})" if rule['molecular_ion_match'] == false
    end

    def nmr_analysis(result)
      llm = result['nmr_llm_result'] || {}
      supervisor = result['nmr_supervisor_result'] || {}
      notes = Array(llm['rule_based_errors']) + check_notes(llm) +
              signal_notes(supervisor['signals'] || llm.dig('semantic_llm_review', 'analysis')) +
              Array(supervisor.dig('meta', 'discrepancies'))
      consistent = notes.empty? && llm.dig('semantic_llm_review', 'summary', 'overall_consistent') != false
      { 'analysis_id' => result['analysis_id'], 'consistent' => consistent, 'notes' => notes.uniq }
    end

    def check_notes(llm)
      [integration_note(llm['integration_check']), signal_count_note(llm['signal_count_check'])].compact
    end

    def integration_note(check)
      return unless check.is_a?(Hash) && check['verdict'] != 'CONSISTENT'

      "integration #{check['observed_integration']} H vs #{check['formula_hydrogens']} H " \
        "in the formula (#{check['verdict']})"
    end

    def signal_count_note(check)
      return unless check.is_a?(Hash) && check['verdict'] != 'CONSISTENT'

      "#{check['observed_signals']} signals vs #{check['expected_signals']} expected (#{check['verdict']})"
    end

    def signal_notes(signals)
      Array(signals).select { |s| s['consistent'] == false }.map do |s|
        why = Array(s['issues']).presence&.join('; ') || s['reason']
        "#{s['shift'] || s['signal']} ppm: #{why}"
      end
    end
  end
end
