# frozen_string_literal: true

module JsonLd
  # The lab detail that `download_json?extension=LLM` adds to a reaction's
  # JSON-LD: amounts, equivalents and conditions, for reading by language
  # models rather than by harvesters. Nothing in the UI asks for it.
  #
  # Formerly Metadata::Jsonldllm, which 3.0.0 deleted while keeping its three
  # callers in MetadataJsonld, so every such request raised NameError. It
  # cannot keep that name: Metadata is a model class, not a module.
  class LlmExtension
    class << self
      def reaction_ext(json, reaction)
        json['rfValue'] = reaction.rf_value
        json['tlcSolvents'] = reaction.tlc_solvents
        json['tlcDesc'] = reaction.tlc_description
        json['temperature'] = reaction.temperature
        json['duration'] = reaction.duration
        json['reactionStatus'] = reaction.status
        json['reactionType'] = reaction.rxno
        json
      end

      def sample_ext(json, sample, reaction)
        json.merge!(amounts(sample))
        return json if reaction.nil?

        rs = ReactionsSample.find_by(reaction_id: reaction.id, sample_id: sample.id)
        return json if rs.nil?

        json['rs_type'] = rs.type
        json['equiv'] = finite(rs.equivalent)&.round(2) unless rs.type == 'ReactionsSolventSample'
        json
      end

      # A sample of the reaction that has no publication of its own but is in
      # the public collection. It is nested under the reaction, so it carries
      # no @context and a blank node id: it has no DOI to be identified by.
      def all_samples(reaction, sample)
        service = BaseJsonLdService.new
        json = {
          '@type' => 'ChemicalSubstance',
          '@id' => "_:sample-#{sample.id}",
          'identifier' => sample.id,
          'name' => sample.molecule_name&.name,
          'alternateName' => sample.molecule&.inchistring,
          'description' => service.json_ld_description_from_quill(sample.description),
          'hasBioChemEntityPart' => service.json_ld_molecular_entity(sample.molecule, sample.molecule_name&.name),
        }
        svg = sample.sample_svg_file
        json['image'] = "#{MetadataJsonld::REPO_URL}/images/samples/#{svg}" if svg.present?
        sample_ext(json.compact, sample, reaction)
      end

      private

      # The amount as entered (real, else target) in g, l and mol, and in mg,
      # ml and mmol. Converting between mass and volume takes the molarity or
      # the density, whichever of the two is set; with neither, a volume stays 0.
      # As in the ELN, a zero purity counts as pure and an amount that needs an
      # unknown molecular weight is 0.
      def amounts(sample)
        value, unit = entered_amount(sample)
        props = material_properties(sample)
        grams = amount_g(value, unit, props)
        litres = amount_l(value, unit, grams, props)
        mols = amount_mol(value, unit, grams, litres, props)

        {
          'amount_g' => grams, 'amount_l' => litres, 'amount_mol' => mols,
          'molarity' => finite(sample.molarity_value), 'density' => finite(sample.density),
          'amount_mg' => grams * 1000, 'amount_ml' => litres * 1000, 'amount_mmol' => mols * 1000
        }
      end

      def entered_amount(sample)
        real = sample.real_amount_value
        return [sample.target_amount_value.to_f, sample.target_amount_unit] if real.nil? || real.zero?

        [real.to_f, sample.real_amount_unit]
      end

      def material_properties(sample)
        molarity = sample.molarity_value.to_f
        density = sample.density.to_f
        purity = sample.purity.to_f
        weight = sample.molecule&.molecular_weight.to_f
        {
          molarity: molarity, density: density,
          purity: purity.positive? ? purity : 1.0,
          weight: weight.positive? ? weight : 0.0,
          by_molarity: molarity.positive? && density.zero?,
          by_density: density.positive? && molarity.zero?
        }
      end

      def amount_g(value, unit, props)
        case unit
        when 'g' then value
        when 'mg' then value / 1000.0
        when 'mol' then value / props[:purity] * props[:weight]
        else
          return value * props[:molarity] * props[:weight] if props[:by_molarity]
          return 0.0 if unit == 'l' && !props[:by_density]

          value * props[:density] * 1000
        end
      end

      def amount_l(value, unit, grams, props)
        return value if unit == 'l'
        return 0.0 if props[:by_molarity] && props[:weight].zero?
        return grams * props[:purity] / (props[:molarity] * props[:weight]) if props[:by_molarity]
        return grams / (props[:density] * 1000) if props[:by_density]

        0.0
      end

      def amount_mol(value, unit, grams, litres, props)
        return value if unit == 'mol'
        return litres * props[:molarity] if props[:by_molarity]
        return 0.0 if props[:weight].zero?

        grams * props[:purity] / props[:weight]
      end

      # NULL stays nil instead of becoming 0, and NaN or Infinity, which JSON
      # cannot hold, become nil too.
      def finite(number)
        value = number&.to_f
        value if value&.finite?
      end
    end
  end
end
