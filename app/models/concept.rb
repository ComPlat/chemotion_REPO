# == Schema Information
#
# Table name: concepts
#
#  id            :bigint           not null, primary key
#  taggable_data :jsonb
#  doi_id        :integer
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  deleted_at    :datetime
#  metadata_xml  :text
#

class Concept < ApplicationRecord
  acts_as_paranoid

  has_many :publications
  belongs_to :doi

  # Newest version first. The version number is counted in dois.version_count; the suffix
  # carries it as text, where '/V9' would sort after '/V10'.
  def publications_newest_first
    publications.includes(:doi).order(Arel.sql('dois.version_count DESC NULLS LAST, publications.id DESC'))
  end

  def latest_publication
    publications_newest_first.first
  end

  def update_for_doi!(doi)
    self.metadata_xml = nil
    self.save!
  end

  def update_tag
    self.taggable_data = publications_newest_first.map(&:taggable_data)
    self.save!
  end

  def self.create_for_doi!(doi)
    return unless ENV['REPO_VERSIONING'] == 'true'

    # concept_doi = doi.dup
    # concept_doi.doiable = nil
    # concept_doi.version_count = nil
    # concept_doi.suffix = doi.suffix + "/concept"
    # concept_doi.save!

    # Create a new DOI for the concept
    concept_doi = Doi.find_or_create_by(
      inchikey: doi.inchikey,
      molecule_count: doi.molecule_count,
      doiable: nil,
      version_count: nil,
      suffix: doi.suffix + "/concept"
    )
    Concept.create!(doi: concept_doi)
  end
end