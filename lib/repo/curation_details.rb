# frozen_string_literal: true

module Repo
  # Pulls what a reviewer needs out of an agent's raw output (GET
  # /v1/records/:id/verdicts?include_raw=true) and words it as notes.
  #
  #   details(agent, raw)   => compact data, for the history entry
  #   notes(agent, details) => lines for the review page
  #
  # ms and nmr report per analysis; their part is CurationSpectra. The raw
  # output differs per agent and is the server's; anything missing yields
  # fewer notes, never an error.
  module CurationDetails
    AGENTS = %w[ms nmr description amount iupac].freeze

    module_function

    # Fetches every agent's raw output of a record and applies it to the
    # agents' summaries of the run (agents: name => summary)
    def add_raw_output(agents, client, record_id)
      (client.verdicts(record_id)['verdicts'] || []).each do |verdict|
        summary = agents&.dig(verdict['agent'])
        apply(summary, verdict['agent'], verdict['raw_output']) if summary
      end
    rescue CurationClient::Error => e
      Rails.logger.warn("[Curation] verdicts #{record_id}: #{e.message}")
    end

    # Adds details, notes and a failure the raw output reveals to the summary
    # of an agent (a run's agents[name]): an agent whose LLM call failed still
    # reports status 'ok' with no error, and is shown as an error, so the
    # reviewer does not take it for a real verdict.
    def apply(summary, agent, raw)
      summary['error'] = raw_failure(raw) || summary['error']
      summary['details'] = details(agent, raw)
      summary['notes'] = notes(agent, summary['details'])
    end

    def raw_failure(raw)
      return unless raw.is_a?(Hash) && raw['success'] == false

      raw['error'].presence || 'the agent failed'
    end

    def details(agent, raw)
      AGENTS.include?(agent) ? send("#{agent}_details", raw) : {}
    rescue StandardError => e
      Rails.logger.warn("[Curation] details #{agent}: #{e.class} #{e.message}")
      {}
    end

    def notes(agent, details)
      return [] if details.blank? || AGENTS.exclude?(agent)

      send("#{agent}_notes", details)
    end

    def ms_details(raw)
      results = raw.is_a?(Hash) ? Array(raw['results']) : []
      { 'analyses' => results.grep(Hash).map { |r| CurationSpectra.ms_analysis(r) } }
    end

    def nmr_details(raw)
      { 'analyses' => (raw.is_a?(Array) ? raw : []).grep(Hash).map { |r| CurationSpectra.nmr_analysis(r) } }
    end

    def ms_notes(details)
      CurationSpectra.notes(details)
    end

    def nmr_notes(details)
      CurationSpectra.notes(details)
    end

    # the questions the description failed
    def description_details(raw)
      failed = Array(response(raw)['answers']).select { |a| a['result'] == 'fail' }
      { 'failed' => failed.map { |a| a.slice('question', 'summary', 'explanation') } }
    end

    def description_notes(details)
      details['failed'].map { |q| "Q#{q['question']} #{q['summary']}: #{q['explanation']}" }
    end

    # the compounds whose values in the record do not match the text
    def amount_details(raw)
      compounds = response(raw).values.select { |c| c.is_a?(Hash) && c['overall_status'] != 'Match' }
      { 'compounds' => compounds.map { |c| amount_compound(c) } }
    end

    def amount_notes(details)
      details['compounds'].map { |c| amount_note(c) }
    end

    def iupac_details(raw)
      result = response(raw)['result'] || {}
      { 'invalid' => Array(result['invalid_compounds']), 'review' => Array(result['review_names']),
        'common' => Array(result['non_iupac_common_names']) }
    end

    def iupac_notes(details)
      { 'invalid name' => details['invalid'], 'to review' => details['review'], 'common name' => details['common'] }
        .compact_blank
        .map { |label, names| "#{label}: #{names.map { |n| n.is_a?(Hash) ? n.values.join(' ') : n }.join(', ')}" }
    end

    def response(raw)
      raw.is_a?(Hash) ? (raw['response'] || {}) : {}
    end

    def amount_compound(compound)
      property = compound['property'] || {}
      mismatches = property.select { |_k, v| v.is_a?(Hash) && v['status'] == 'mismatch' }
                           .map { |k, v| { 'property' => k }.merge(v.slice('record', 'text')) }
      { 'name' => property.dig('iupac', 'record') || compound['record_name'], 'status' => compound['overall_status'],
        'notes' => compound['notes'], 'mismatches' => mismatches }
    end

    def amount_note(compound)
      diffs = compound['mismatches'].map do |m|
        "#{m['property']} record #{m['record'].inspect} vs text #{m['text'].inspect}"
      end
      "#{compound['name']}: #{diffs.presence&.join(', ') || compound['notes'].presence || compound['status']}"
    end
  end
end
