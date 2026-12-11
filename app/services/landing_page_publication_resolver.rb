# frozen_string_literal: true

# Finds the completed publication a public landing page shows, from the page's
# path, so the server can describe it to machines before the SPA renders it.
# The paths are the targets of the /inchikey and /pid redirects in routes.rb.
class LandingPagePublicationResolver
  ELEMENT_PATHS = {
    %r{\A/home/publications/reactions/(\d+)/?\z} => 'Reaction',
    %r{\A/home/publications/datasets/(\d+)/?\z} => 'Container',
    %r{\A/home/publications/collections/(\d+)/?\z} => 'Collection',
    %r{\A/home/collection/(\d+)/?\z} => 'Collection',
  }.freeze
  # A molecule page names its sample by DOI suffix; without one it lists
  # several samples and has no single publication.
  MOLECULE_PATH = %r{\A/home/publications/molecules/\d+/(.+?)/?\z}.freeze
  MAX_ID = 2_147_483_647

  def self.call(path)
    new(path).call
  end

  def initialize(path)
    @path = path.to_s
  end

  def call
    match = MOLECULE_PATH.match(@path)
    return by_sample_suffix(match[1]) if match

    ELEMENT_PATHS.each do |pattern, element_type|
      match = pattern.match(@path)
      return by_element(element_type, match[1].to_i) if match
    end
    nil
  end

  private

  # A scheme-only reaction has no registered DOI for the page to describe.
  def completed
    Publication.not_scheme_only.where(state: Publication::STATE_COMPLETED)
  end

  def by_element(element_type, id)
    return if id > MAX_ID

    completed.find_by(element_type: element_type, element_id: id)
  end

  def by_sample_suffix(suffix)
    doi = Doi.find_by(suffix: suffix, doiable_type: 'Sample')
    doi && completed.find_by(element_type: 'Sample', doi_id: doi.id)
  end
end
