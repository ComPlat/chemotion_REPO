# frozen_string_literal: true

module Repo
  # Writes the outcome of a finished curation run into the review history, for
  # the reviewers: a history entry of its own (type 'curation', from user
  # 'Data curation'), placed before the open review round, with
  #
  # * a summary comment with the verdict of every check, clean or not, and
  # * a comment on the field each check that is not clean is about: ms on the
  #   MS analyses, nmr on the NMR analyses, description on 'Description',
  #   amount on 'Reaction Table'. ms and nmr comment only on the analyses
  #   their findings are about, or on every analysis of their kind when the
  #   findings name none. A clean check leaves the fields alone.
  #
  # An entry of its own, rather than comments in the open round, so it never
  # takes the place of a reviewer's comment on the same field; the comment
  # dialog of a field lists it in the field's history, and the review page
  # shows the latest under the field. Repo::Curation.strip takes these entries
  # out for anyone who is not a reviewer.
  class CurationHistory
    TYPE = 'curation'
    USERNAME = 'Data curation'
    ANALYSIS_KINDS = {
      'ms' => /mass spectrometry/i,
      'nmr' => /nuclear magnetic resonance/i,
    }.freeze
    FIELDS = { 'description' => 'Description', 'amount' => 'Reaction Table' }.freeze

    def self.verdict(agent)
      return agent['verdict'] if agent['verdict']
      return 'error' if agent['error'].present? || (agent['status'].present? && agent['status'] != 'ok')
      return 'abstained' if agent['abstained']

      agent['consistent'] ? 'clean' : 'flagged'
    end

    # Puts a run's entry into the review blob, before the open review round;
    # once per run. Called inside Repo::Curation.update, under its row lock.
    def self.insert(review, node)
      history = review['history'] ||= []
      return if entry_for(history, node['run'])

      history.insert([history.size - 1, 0].max, node)
    end

    def self.entry_for(history, run_no)
      Array(history).find { |h| h.is_a?(Hash) && h['type'] == TYPE && h['run'] == run_no }
    end

    def self.without_curation(history)
      return history unless history.is_a?(Array)

      history.reject { |h| h.is_a?(Hash) && h['type'] == TYPE }
    end

    def initialize(publication, run)
      @publication = publication
      @run = run
      # the clock and format of the other review comments
      @timestamp = Time.now.getlocal.strftime('%d-%m-%Y %H:%M:%S')
    end

    # The history entry, or nil when the run has no checks.
    def node
      findings = @run['agents'] || {}
      return if findings.empty?

      {
        'type' => TYPE, 'action' => TYPE, 'state' => @publication.state,
        'username' => USERNAME, 'userid' => nil, 'timestamp' => @timestamp,
        'record_id' => @run['record_id'], 'run' => @run['run'],
        'comment' => findings.map { |name, agent| line(name, agent) }.join("\n"),
        'comments' => field_comments(findings)
      }
    end

    private

    def line(name, agent)
      "#{name}: #{self.class.verdict(agent)} - #{agent['error'].presence || agent['reason']}"
    end

    def field_comments(findings)
      findings.each_with_object({}) do |(name, agent), comments|
        fields_for(name, agent).each do |field, orig_info, notes|
          summary = line(name, agent)
          # a note the reason already says (description: the failed question)
          text = ([summary] + notes.reject { |n| summary.include?(n.split(': ', 2).last) }).join("\n- ")
          comments[field] = {
            'comment' => "[#{USERNAME} #{@run['record_id']}] #{text}",
            'origInfo' => orig_info, 'username' => USERNAME, 'timestamp' => @timestamp
          }
        end
      end
    end

    # [field, origInfo, notes] the comment of a check goes to; none for a clean
    # check. ms and nmr name the analysis each finding is about; without that
    # (e.g. the agent failed) the comment goes on every analysis of the kind.
    def fields_for(name, agent)
      return [] if self.class.verdict(agent) == 'clean'
      return [[FIELDS[name], FIELDS[name], agent['notes'] || []]] if FIELDS.key?(name)
      return [] unless ANALYSIS_KINDS.key?(name)

      analysis_fields(name, CurationSpectra.analysis_notes(agent['details'] || {}))
    end

    def analysis_fields(name, per_analysis)
      targets = analyses_of(name)
      targets = targets.select { |analysis, _kind| per_analysis.key?(analysis.id) } if per_analysis.any?
      targets.map { |analysis, kind| ["Analysis_#{analysis.id}", kind, per_analysis[analysis.id] || []] }
    end

    def analyses_of(name)
      analyses.filter_map do |analysis|
        kind = analysis.extended_metadata&.dig('kind').to_s
        [analysis, kind.split('|').last.to_s.strip] if kind.match?(ANALYSIS_KINDS[name])
      end
    end

    def analyses
      @analyses ||= @publication.element.samples.flat_map(&:analyses)
    end
  end
end
