module Repo
  class SubmissionApis
    # A scheme-only element keeps no DOI in its tag: its reserved DOI is never registered.
    def self.update_tag_doi(element)
      unless element.nil? || element&.doi.nil? || element&.tag.nil? || element.publication&.scheme_only
        mds = Repo::Datacite::Mds.new
        et = element.tag
        tag_data = (et.taggable_data && et.taggable_data['publication']) || {}
        tag_data['doi'] = "#{mds.doi_prefix}/#{element&.doi.suffix}"
        et.update!(
          taggable_data: (et.taggable_data || {}).merge(publication: tag_data)
        )
        if element&.class&.name == 'Reaction'
          element&.publication.children.each do |child|
            next unless child&.element&.class&.name == 'Sample'

            Repo::SubmissionApis.update_tag_doi(child.element)
          end
        end
      end
    rescue StandardError => e
      Rails.logger.error(e)
      raise e
    end

    # A publication is a public record, not a stock item: the chemical inventory a
    # sample belongs to is the submitter's own bookkeeping and has no meaning once
    # the copy leaves their collection. `sample.dup` carries both the label and the
    # flag that puts the Inventory tab on the copy, so drop them before it is saved.
    #
    # These two are the whole inventory footprint of a duplicated sample: the
    # `chemicals` row holding the rest of the inventory data (safety, storage,
    # vendor, price) is never duplicated by a submission in the first place.
    def self.strip_inventory_fields(new_sample)
      new_sample.xref = (new_sample.xref || {}).except('inventory_label')
      new_sample.inventory_sample = false
      # Nothing in the model assigns a label on save today -- only the sample API
      # does -- but the copy lands in collections the submitter does not own, so
      # keep it out of that path for good.
      new_sample.skip_inventory_label_update = true
      new_sample
    end

    def self.duplicate_literals(element, literals)
      literals&.each do |lit|
        attributes = {
          literature_id: lit.literature_id,
          element_id: element.id,
          element_type: lit.element_type,
          category: 'detail',
          user_id: lit.user_id,
          litype: lit.litype
        }
        Literal.create(attributes)
      end
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end

    def self.duplicate_fundings(new_element, original_element, current_user_id)
      return unless original_element.fundings.present?

      original_element.fundings.each do |funding|
        Funding.create!(
          element_type: new_element.class.name,
          element_id: new_element.id,
          metadata: funding.metadata,
          created_by: current_user_id
        )
      end
    rescue StandardError => e
      Rails.logger.error(e)
      raise e
    end

    # A mixture's real molar mass lives on its components as
    # relative_molecular_weight; its own molecule is only a placeholder. Without
    # the components the copy falls back to that placeholder weight and shows
    # equivalents off by relative_molecular_weight / molecular_weight.
    #
    # `sample.dup` copies the samples row alone, so the association has to be
    # duplicated explicitly -- like residues and elemental compositions.
    def self.duplicate_components(new_sample, original_sample)
      return if original_sample&.components.blank?

      original_sample.create_components_for_mixture_subsample(new_sample)
    rescue StandardError => e
      Rails.logger.error(e)
      raise e
    end
  end
end