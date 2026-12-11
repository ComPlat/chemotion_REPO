# frozen_string_literal: true

require_relative 'bruker_acqus'

module Repo
  # Checks the CHMO term an NMR analysis carries against the pulse program the
  # spectrometer recorded in the Bruker zip attached to it.
  #
  # An import that derives the analysis type from the trailing number of the file
  # name (X23669_10.zip -> 10 -> 1H) follows a filing convention, and the
  # convention is not always kept: in one imported set 1443 of 1449 numbered files
  # matched, while six did not - one sample had its 14..17 range shifted by a
  # position because the folder skips 13. `##$PULPROG` in `<label>/<n>/acqus` is
  # what the instrument actually ran, so it decides.
  #
  # Reads the zip out of the attachment store rather than the folder it was
  # imported from, so it runs wherever the attachments live.
  class AnalysisPulprogAudit
    # pulse program => [analysis name, CHMO term]. DEPT90 and DEPT135 share a
    # term, so the name carries the distinction and is compared as well.
    PULPROG_TERMS = {
      'zg30' => ['1H', 'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)'],
      'zgpg30' => ['13C', 'CHMO:0000595 | 13C nuclear magnetic resonance spectroscopy (13C NMR)'],
      'deptsp90' => ['DEPT90', 'CHMO:0000596 | distortionless enhancement with polarization transfer (DEPT)'],
      'deptsp135' => ['DEPT135', 'CHMO:0000596 | distortionless enhancement with polarization transfer (DEPT)'],
      'cosygpppqf' => ['COSY', 'CHMO:0001150 | 1H--1H correlation spectroscopy (1H-1H COSY)'],
      'hsqcedetgp' => ['HSQC', 'CHMO:0001146 | 1H--13C heteronuclear single quantum coherence (1H-13C HSQC)'],
      'hmbcgpndqf' => ['HMBC', 'CHMO:0001148 | 1H--13C heteronuclear multiple bond coherence (13C-1H HMBC)'],
      'zgig' => ['19F', 'CHMO:0000597 | 19F nuclear magnetic resonance spectroscopy (19F NMR)'],
    }.freeze

    Finding = Struct.new(:analysis_id, :label, :short_label, :filename, :pulprog,
                         :was_name, :was_kind, :now_name, :now_kind, :state,
                         keyword_init: true)

    attr_reader :findings

    class << self
      # Pulse program recorded in a Bruker zip on disk, or nil if it cannot be read.
      # @param path [String] path to the zip
      # @return [String, nil]
      def pulprog_in(path)
        BrukerAcqus.pulprog(path)
      end

      # [analysis name, CHMO term] for a Bruker zip on disk, or nil.
      def terms_in(path)
        PULPROG_TERMS[pulprog_in(path)]
      end
    end

    # @param collection_id [Integer] collection holding the samples to audit
    # @param dry_run [Boolean] report only, write nothing
    # @param logger [#puts]
    def initialize(collection_id:, dry_run: true, logger: $stdout)
      @collection_id = collection_id
      @dry_run = dry_run
      @logger = logger
      @findings = []
    end

    def run
      collection = Collection.find(@collection_id)
      list = analyses(collection)
      log "collection #{collection.id} #{collection.label.inspect}: #{list.size} analyses"
      log "mode      : #{@dry_run ? 'dry run, nothing is written' : 'applying fixes'}"

      list.each { |analysis| inspect_analysis(analysis) }

      report
      self
    end

    def mismatches
      @findings.select { |f| f.state == :mismatch }
    end

    private

    def log(message)
      @logger.puts(message)
    end

    def analyses(collection)
      root_ids = Container.where(
        containable_type: 'Sample',
        containable_id: collection.samples.select(:id),
        container_type: 'root',
      ).select(:id)

      Container.where(container_type: 'analysis')
               .joins('INNER JOIN container_hierarchies ch ON ch.descendant_id = containers.id AND ch.generations = 2')
               .where(ch: { ancestor_id: root_ids })
               .distinct
               .order(:id)
    end

    def inspect_analysis(analysis)
      state, attachment, pulprog = read_pulprog(analysis)
      return record(analysis, attachment, pulprog, state) unless state == :read

      expected = PULPROG_TERMS[pulprog]
      return record(analysis, attachment, pulprog, :unknown_pulprog) if expected.nil?

      name, kind = expected
      return record(analysis, attachment, pulprog, :ok) if agrees?(analysis, name, kind)

      correct(analysis, attachment, pulprog, name, kind)
    end

    def agrees?(analysis, name, kind)
      analysis.name == name && analysis.extended_metadata['kind'] == kind
    end

    def correct(analysis, attachment, pulprog, name, kind)
      finding = record(analysis, attachment, pulprog, :mismatch, [name, kind])
      log "  #{finding.label} #{finding.filename}: #{finding.was_name} -> #{name} (#{pulprog})"
      return finding if @dry_run

      analysis.update!(
        name: name,
        extended_metadata: analysis.extended_metadata.merge('kind' => kind),
      )
      finding
    end

    # @return [Array(Symbol, Attachment, String)] state, the zip it read, the program
    def read_pulprog(analysis)
      zips = zip_attachments(analysis).to_a
      return [:no_zip, nil, nil] if zips.empty?

      readings = zips.map { |att| [att, pulprog_of(att)] }.select { |_, program| program }
      return [:unreadable, zips.first, nil] if readings.empty?

      programs = readings.map(&:last).uniq
      return [:ambiguous, readings.first.first, programs.join(',')] if programs.size > 1

      [:read, readings.first.first, programs.first]
    end

    def record(analysis, attachment, pulprog, state, now = [])
      now_name, now_kind = now
      sample = analysis.root&.containable
      finding = Finding.new(
        analysis_id: analysis.id,
        label: sample.try(:external_label),
        short_label: sample.try(:short_label),
        filename: attachment&.filename,
        pulprog: pulprog,
        was_name: analysis.name,
        was_kind: analysis.extended_metadata['kind'],
        now_name: now_name,
        now_kind: now_kind,
        state: state,
      )
      @findings << finding
      finding
    end

    def zip_attachments(analysis)
      dataset_ids = analysis.children.where(container_type: 'dataset').select(:id)
      Attachment.where(attachable_type: 'Container', attachable_id: dataset_ids)
                .where('lower(filename) LIKE ?', '%.zip')
                .order(:id)
    end

    # Bruker writes the pulse program into <label>/<n>/acqus.
    def pulprog_of(attachment)
      path = attachment.abs_path
      return nil if path.blank? || !File.exist?(path)

      self.class.pulprog_in(path)
    end

    def report
      counts = @findings.group_by(&:state).transform_values(&:size)
      log ''
      log "ok             : #{counts[:ok].to_i}"
      log "mismatched     : #{counts[:mismatch].to_i}#{@dry_run ? ' (not written)' : ' (fixed)'}"
      log "no zip         : #{counts[:no_zip].to_i}"
      log "unreadable zip : #{counts[:unreadable].to_i}"
      log "unknown pulprog: #{counts[:unknown_pulprog].to_i}"
      log "ambiguous      : #{counts[:ambiguous].to_i} (datasets disagree, left alone)"
      report_details
    end

    def report_details
      %i[unknown_pulprog ambiguous unreadable].each do |state|
        @findings.select { |f| f.state == state }
                 .each { |f| log "  #{state}: #{f.label} #{f.filename} #{f.pulprog}" }
      end
    end
  end
end
