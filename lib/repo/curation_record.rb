# frozen_string_literal: true

module Repo
  # Builds the record the curation server checks, in the shape of an entry of
  # its dataset JSON: the reaction scheme with amounts converted to g / l / mol,
  # the analyses of every sample, and the procedure text.
  #
  # It is built from the submitted copy of the reaction, i.e. what the reviewer
  # sees. Private notes stay out: they are the submitter's own and are not part
  # of the submission.
  class CurationRecord
    def initialize(publication, record_id)
      @publication = publication
      @reaction = publication.element
      @record_id = record_id
    end

    def to_h
      tag = @publication.taggable_data || {}
      contributors = tag['contributors'] || {}
      sanitize(
        'doi' => @publication.doi && "https://dx.doi.org/#{@publication.doi.full_doi}",
        'reaction_id' => @record_id,
        'contributor' => contributors['name'],
        'contributor_affiliations' => Array(contributors['affiliations']).join('; '),
        'authors' => Array(tag['creators']).pluck('name'),
        'scheme' => scheme,
        'description' => @reaction.plain_text_description,
        'observation' => @reaction.plain_text_observation,
        'private_notes' => '',
        'status' => @reaction.status,
        'temperature' => @reaction.temperature,
        'rf_value' => @reaction.rf_value,
        'tlc_solvents' => @reaction.tlc_solvents,
        'tlc_description' => @reaction.tlc_description,
        'duration' => @reaction.duration,
      )
    end

    private

    def scheme
      ReactionsSample.where(reaction_id: @reaction.id).order(:id).includes(sample: :molecule).filter_map do |rs|
        sample = rs.sample
        next if sample.nil?

        scheme_row(rs, sample).merge(amounts(sample))
      end
    end

    def scheme_row(reactions_sample, sample)
      {
        'iupac' => sample.molecule_iupac_name,
        'formula' => sample.molecule_sum_formular,
        'density' => sample.density,
        'cano_smiles' => sample.molecule&.cano_smiles,
        'inchikey' => sample.molecule&.inchikey,
        'iupac_name' => sample.molecule&.iupac_name,
        'molarity_value' => sample.molarity_value,
        'molarity_unit' => sample.molarity_unit,
        'real_amount' => sample.real_amount_value,
        'target_amount' => sample.target_amount_value,
        'real_unit' => sample.real_amount_unit,
        'target_unit' => sample.target_amount_unit,
        'metrics' => sample.metrics,
        'type' => reactions_sample.type,
        # a solvent's equivalent would need the solvent sum, which the scheme does not have
        'equiv' => reactions_sample.type == 'ReactionsSolventSample' ? nil : reactions_sample.equivalent,
        'datasets' => datasets(sample),
      }
    end

    def datasets(sample)
      sample.analyses.map do |analysis|
        meta = analysis.extended_metadata || {}
        {
          'id' => analysis.id,
          'name' => analysis.name,
          'ols' => meta['kind'],
          'status' => meta['status'],
          'instrument' => meta['instrument'],
          'content' => analysis.plain_text_content,
          'description' => analysis.description,
        }
      end
    end

    # The conversion the export for the curation dataset used, after the
    # reaction table of the repository page (Repo::FetchHandler.get_reaction_table).
    def amounts(sample)
      inp = amount_inputs(sample)
      grams = amount_g(inp)
      litres = amount_l(inp, grams)
      { 'amount_g' => grams, 'amount_l' => litres, 'amount_mol' => amount_mol(inp, grams, litres), 'dmv' => dmv(inp) }
    end

    def amount_inputs(sample)
      use_target = sample.real_amount_value.nil? || sample.real_amount_value.to_f.zero?
      {
        value: (use_target ? sample.target_amount_value : sample.real_amount_value).to_f,
        unit: use_target ? sample.target_amount_unit : sample.real_amount_unit,
        has_molarity: sample.molarity_value.to_f.positive? && sample.density.to_f.zero?,
        has_density: sample.density.to_f.positive? && sample.molarity_value.to_f.zero?,
      }.merge(factors(sample))
    end

    # a missing value counts as 1, so it drops out of the conversion
    def factors(sample)
      {
        molarity: (sample.molarity_value || 1.0).to_f,
        molarity_unit: sample.molarity_unit,
        density: (sample.density || 1.0).to_f,
        purity: (sample.purity || 1.0).to_f,
        mw: molecular_weight(sample)&.to_f,
      }
    end

    # A decoupled sample keeps its molar mass on itself; its molecule is a
    # placeholder without one.
    def molecular_weight(sample)
      return sample.molecule_molecular_weight unless sample.decoupled?

      sample.molecular_mass if sample.molecular_mass.to_f.positive?
    end

    def amount_g(inp)
      case inp[:unit]
      when 'g' then inp[:value]
      when 'mg' then inp[:value] / 1000.0
      when 'mol' then (inp[:value] / inp[:purity]) * (inp[:mw] || 1.0)
      when 'l' then litres_to_g(inp)
      else 0
      end
    end

    def litres_to_g(inp)
      return inp[:value] * inp[:molarity] * (inp[:mw] || 1.0) if inp[:has_molarity]
      return inp[:value] * inp[:density] * 1000 if inp[:has_density]

      0
    end

    def amount_l(inp, grams)
      return inp[:value] if inp[:unit] == 'l'
      return (grams * inp[:purity]) / (inp[:molarity] * (inp[:mw] || 1.0)) if inp[:has_molarity]
      return grams / (inp[:density] * 1000) if inp[:has_density]

      0
    end

    def amount_mol(inp, grams, litres)
      return inp[:value] if inp[:unit] == 'mol'
      return litres * inp[:molarity] if inp[:has_molarity]
      return nil if inp[:mw].nil? # a decoupled sample may lack a molar mass

      grams * inp[:purity] / inp[:mw]
    end

    def dmv(inp)
      return "#{inp[:density]} / - " if inp[:has_density]
      return " - / #{inp[:molarity]}#{inp[:molarity_unit]}" if inp[:has_molarity]

      '- / -'
    end

    # NaN and Infinity are not valid JSON
    def sanitize(value)
      case value
      when Float then value.finite? ? value : nil
      when Hash then value.transform_values { |v| sanitize(v) }
      when Array then value.map { |v| sanitize(v) }
      else value
      end
    end
  end
end
