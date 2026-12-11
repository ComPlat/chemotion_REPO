# == Schema Information
#
# Table name: dois
#
#  id             :integer          not null, primary key
#  analysis_count :integer
#  analysis_type  :string
#  doiable_type   :string
#  inchikey       :string
#  metadata       :jsonb
#  minted         :boolean          default(FALSE)
#  minted_at      :datetime
#  molecule_count :integer
#  suffix         :string
#  version_count  :integer          default(0)
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  analysis_id    :integer
#  doiable_id     :integer
#  molecule_id    :integer
#
# Indexes
#
#  index_dois_on_suffix  (suffix) UNIQUE
#  index_on_dois         (inchikey,molecule_count,analysis_type,analysis_count,version_count) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (molecule_id => molecules.id)
#

class Doi < ApplicationRecord
  belongs_to :doiable, polymorphic: true, optional: true
  belongs_to :molecule, class_name: 'Molecule', optional: true
  belongs_to :analysis, class_name: 'Container', optional: true

  # LabIMotion template DOI class methods (build_labimotion_suffix,
  # labimotion_dois, labimotion_version_segment, ...) used by the gem's
  # template DOI usecases and APIs. Owned by the gem; see the concern.
  include Labimotion::TemplateDoi

  SUFFIX_INPUTS = %w[inchikey molecule_count analysis_type analysis_count version_count].freeze
  # A scheme-only reaction, its products and their analyses reserve DOIs that are never
  # registered. They are keyed under this prefix, so they count among themselves and take no
  # number from the DOIs that are: the next registered DOI of the molecule follows the last
  # registered one.
  SCHEME_ONLY_PREFIX = 'scheme-only/'.freeze

  def self.scheme_only_key(inchikey)
    return inchikey if inchikey.blank? || inchikey.start_with?(SCHEME_ONLY_PREFIX)

    "#{SCHEME_ONLY_PREFIX}#{inchikey}"
  end

  # The key a new reservation for the element takes: under the scheme-only prefix when the
  # element is published scheme-only (Publishing#scheme_only_doi?).
  def self.key_for(element, inchikey)
    return inchikey if inchikey.blank? || inchikey.start_with?(SCHEME_ONLY_PREFIX)

    element.try(:scheme_only_doi?) ? scheme_only_key(inchikey) : inchikey
  end

  # The key without the scheme-only prefix, to compare with the element's structure.
  def self.structure_key(inchikey)
    inchikey.to_s.delete_prefix(SCHEME_ONLY_PREFIX)
  end

  def scheme_only?
    inchikey.to_s.start_with?(SCHEME_ONLY_PREFIX)
  end

  # Moves an unregistered DOI of a scheme-only publication under the scheme-only key, which frees
  # its number when it is the molecule's last. A registered DOI is DataCite's and stays.
  def move_to_scheme_only!
    return self if scheme_only? || minted? || minted_at.present? || suffix.to_s.end_with?('/concept')

    key = self.class.scheme_only_key(inchikey)
    field = analysis_type.present? ? :analysis_count : :molecule_count
    count = self.class.send(:build_doi_suffix, key, type: analysis_type.presence, count_field: field)[:count]
    update!(inchikey: key, field => count)
    self
  end

  before_save :align_suffix

  def build_suffix
    return suffix if suffix&.match?(/concept\z/)

    s = "#{inchikey}"
    s += ".#{molecule_count}" if molecule_count.to_i > 0
    if analysis_type.present?
      s += "/#{self.class.term_id(analysis_type)}"
      s += ".#{analysis_count}" if analysis_count.to_i > 0
    end
    # s += "/#{version_count}" if version_count.to_i > 0
    if version_count.nil?
      s += '/concept'
    elsif version_count.to_i.positive?
      s += "/V#{version_count}"
    end
    s
  end

  def generate_doi
    "#{Repo::Datacite::Mds.new.doi_prefix}/#{suffix}"
  end

  def full_doi
    "#{Repo::Datacite::Mds.new.doi_prefix}/#{suffix}"
  end

  # The suffix segment for an analysis kind: the ontology term id without its
  # colon ('CHMO:0000593|1HNMR' -> 'CHMO0000593'), or the kind as it is when it
  # has no term id ('nd', legacy '1HNMR').
  def self.term_id(analysis_type)
    analysis_type.split('|').first.delete(':')
  end

  def self.find_by_doi(doi)
    d = split_doi(doi)
    find_by(suffix: d[:suffix])
  end

  def self.find_by_split_suffix(suffix)
    split_suffix = split_suffix(suffix)
    find_by(split_suffix)
  end

  def self.create_for_analysis!(analysis, ik = nil)
    if !ik
      rt = analysis.root_element
      ik = (rt.is_a?(Sample) && rt.molecule.inchikey) ||
        (rt.is_a?(Reaction) && rt.products_short_rinchikey_trimmed)
      raise 'only works with sample/reaction analysis' unless ik
    end
    ik = key_for(analysis, ik)
    type = analysis.extended_metadata['kind']&.delete(' ') || analysis.extended_metadata['kind']
    type = type.presence || 'nd'

    term_id = term_id(type)

    if (previous_version_doi_id = analysis.extended_metadata['previous_version_doi_id'])
      previous_doi = Doi.find_by(id: previous_version_doi_id)
      suffix_data = build_versioned_suffix(previous_doi, ik, term_id)
    else
      suffix_data = build_doi_suffix(ik, term_id: term_id, type: type, count_field: :analysis_count)
    end
    term_id = type.split('|').first.sub!(':','')

    if (previous_version_doi_id = analysis.extended_metadata['previous_version_doi_id'])
      previous_doi = Doi.find_by(id: previous_version_doi_id)
      ac = previous_doi.analysis_count
      ac_string = ".#{ac}"
      vc = previous_doi.version_count.to_i + 1
      vc_string = "/#{vc}"
      suffix = "#{ik}/#{term_id}#{ac_string}#{vc_string}"
    else
      ds = Doi.select("*, coalesce(analysis_count, 0) as real_count")
              .where(inchikey: ik, analysis_type: type)
              .order('real_count desc')
      if ds.blank?
        ac = 0
        ac_string = ''
      else
        ac = ds.first.analysis_count.to_i.next
        ac_string = ".#{ac}"
      end
      vc = 0
      suffix = "#{ik}/#{term_id}#{ac_string}"
    end

    Doi.create!(
      inchikey: ik,
      doiable_id: analysis.id,
      doiable_type: analysis.class.name,
      analysis_count: suffix_data[:count],
      version_count: suffix_data[:version],
      suffix: suffix_data[:suffix],
      analysis_type: type,
    )
  end

  def self.create_for_element!(element, ik = nil)
    klass = element.class.name
    ik ||= case klass
           when 'Sample'
             element.molecule.inchikey
           when 'Collection'
             "collection/" + element.label
           when 'Reaction'
             "reaction/" + element.products_short_rinchikey_trimmed
           end
    ik = key_for(element, ik)

    if ENV['REPO_VERSIONING'] == 'true' && klass != 'Collection' && (previous_version = element.tag&.taggable_data['previous_version'])
      previous_doi = Doi.find_by(id: previous_version['doi']['id'])
      suffix_data = build_versioned_suffix(previous_doi, ik)
    else
      suffix_data = build_doi_suffix(ik, count_field: :molecule_count)
    end

    Doi.create!(
      inchikey: ik,
      doiable_id: element.id,
      doiable_type: klass,
      molecule_count: suffix_data[:count],
      version_count: suffix_data[:version],
      suffix: suffix_data[:suffix],
    )
  end

  private

  def self.extract_suffix(doi)
    if doi.match(/(10\..+?)\//)
      $'
    end
  end

  def self.split_doi(doi)
    if doi.match(/(10\..+?)\//)
      { prefix: $1, suffix: $', split_suffix: split_suffix($') }
    else
      {}
    end
  end

  def self.split_suffix(suffix)
    if suffix.match(/([\w-]+)(?:\.(\d+))?(?:\/((?:.+62\.5)|(?:[^.]+))?(?:\.(\d+))?)?(?:\/V(\d+))?\z/)
      {
        inchikey: $1,
        molecule_count: $2,
        analysis_type: $3,
        analysis_count: $4,
        version: $5,
      }
    else
      {}
    end
  end

  def align_suffix
    if suffix_changed? && !inchikey_changed? && !analysis_type_changed?
      s = self.class.split_suffix(suffix)
      self.inchikey = s[:inchikey]
      self.molecule_count = s[:molecule_count]
      self.analysis_type = s[:analysis_type]
      self.analysis_count = s[:analysis_count]
    # Rebuild only when an input moved: a save that touches nothing else (e.g.
    # minted) must not rename a DOI whose stored suffix predates build_suffix.
    elsif new_record? || suffix_inputs_changed?
      self.suffix = build_suffix
    end
    # throw(:abort) unless suffix == build_suffix
    suffix == build_suffix
  end

  def suffix_inputs_changed?
    (changed & SUFFIX_INPUTS).any?
  end

  def self.build_versioned_suffix(previous_doi, inchikey, term_id = nil)
    count = previous_doi.respond_to?(:molecule_count) ? previous_doi.molecule_count : previous_doi.analysis_count
    version = previous_doi.version_count.to_i + 1

    count_suffix = ".#{count}"
    version_suffix = "/V#{version}"

    suffix = [inchikey, term_id, count_suffix, version_suffix].compact.join

    { suffix: suffix, count: count, version: version }
  end

  def self.build_doi_suffix(inchikey, term_id: nil, type: nil, count_field: :molecule_count)
    ds = Doi.select("*, coalesce(#{count_field}, 0) as real_count")
            .where(inchikey: inchikey)
            .order('real_count desc')

    ds = ds.where(analysis_type: type) if type

    count = ds.present? ? ds.first.send(count_field).to_i.next : 0
    count_suffix = count.positive? ? ".#{count}" : ''

    suffix = [inchikey, term_id, count_suffix].compact.join

    { suffix: suffix, count: count, version: 0 }
  end

  private_class_method :extract_suffix, :split_doi, :split_suffix, :build_versioned_suffix, :build_doi_suffix
end
