# frozen_string_literal: true

require 'zip'

module Repo
  # Reads the acquisition parameters Bruker writes into an exported NMR zip.
  # What the spectrometer recorded there beats what a file name says: `acqus`
  # `$PULPROG` gives the experiment, `$INSTRUM` the machine.
  module BrukerAcqus
    ACQUS = 'acqus'
    UXNMR = 'uxnmr.info'

    PULPROG_RE = /^##\$PULPROG=\s*<([^>]+)>/.freeze
    INSTRUM_RE = /^##\$INSTRUM=\s*<([^>]+)>/.freeze
    # uxnmr.info carries the spectrometer's own 1H frequency, e.g.
    # "1H-frequency : 400.30 MHz". Do not read $BF1 for this: that is the
    # frequency of the observed nucleus, so the same instrument reports 400.3 on
    # a 1H experiment, 100.66 on 13C and 376.66 on 19F.
    PROTON_FREQUENCY_RE = /^1H-frequency\s*:\s*([\d.]+)/.freeze

    MAX_BYTES = 200_000

    # A Bruker model name ends in its 1H frequency in MHz ("Avance NEO 400").
    # Spell that out only when the spectrometer agrees.
    FREQUENCY_TOLERANCE = 5

    module_function

    # @param path [String] path to a Bruker zip
    # @param names [Array<String>] base names to pull out of it
    # @return [Hash{String=>String}] base name => text, missing entries absent
    def entries(path, names)
      return {} if path.blank? || !File.exist?(path)

      read_entries(path, names)
    rescue StandardError => e
      Rails.logger.warn("[BrukerAcqus] #{path}: #{e.message}")
      {}
    end

    def read_entries(path, names)
      found = {}
      Zip::File.open(path) do |zip|
        zip.each do |entry|
          base = File.basename(entry.name)
          next if entry.directory? || names.exclude?(base) || found.key?(base)

          found[base] = entry.get_input_stream.read(MAX_BYTES)
          break if found.size == names.size
        end
      end
      found
    end

    # @return [String, nil] the acqus text
    def read(path)
      entries(path, [ACQUS])[ACQUS]
    end

    # @return [String, nil] e.g. "zg30", "hsqcedetgp"
    def pulprog(path)
      read(path)&.[](PULPROG_RE, 1)
    end

    # Instrument in the spelling the repository uses, e.g. "Bruker Avance NEO 400 MHz"
    # for a zip whose acqus carries `$INSTRUM= <Avance NEO 400>`.
    # @return [String, nil]
    def instrument(path)
      found = entries(path, [ACQUS, UXNMR])
      name = found[ACQUS]&.[](INSTRUM_RE, 1)&.strip
      return nil if name.blank?

      name = "Bruker #{name}" unless name.downcase.start_with?('bruker')
      with_frequency(name, found[UXNMR]&.[](PROTON_FREQUENCY_RE, 1)&.to_f)
    end

    def with_frequency(name, proton_frequency)
      trailing = name[/(\d+)\s*\z/, 1]&.to_i
      return name if proton_frequency.nil? || trailing.nil?
      return name if (proton_frequency - trailing).abs > FREQUENCY_TOLERANCE

      "#{name} MHz"
    end
  end
end
