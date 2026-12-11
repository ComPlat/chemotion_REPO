# frozen_string_literal: true

# module API
require 'grape-entity'
require 'grape-swagger'

class API < Grape::API
  include LogidzeModule

  format :json
  prefix :api
  version 'v1'

  # TODO: needs to be tested,
  # source: http://funonrails.com/2014/03/api-authentication-using-devise-token/
  helpers do # rubocop:disable Metrics/BlockLength
    def present(*args)
      options = args.many? ? args.extract_options! : {}

      options[:current_user] = current_user

      super(*args, options)
    end

    def current_user
      @current_user ||= detect_current_user
    end

    def detect_current_user
      detect_current_user_from_session || detect_current_user_from_jwt
    end

    def detect_current_user_from_session
      ::WardenAuthentication.new(env).current_user
    end

    def detect_current_user_from_jwt
      decoded_token = JsonWebToken.decode(current_token)
      user_id = decoded_token[:user_id]

      User.find(user_id)
    rescue StandardError
      nil
    end

    def current_token
      request.headers['Authorization'].split.last if token_in_header?
    end

    def token_in_header?
      request.headers['Authorization'].present?
    end

    def user_ids
      @user_ids ||= current_user ? (current_user.group_ids + [current_user.id]) : [0]
    end

    def authenticate!
      error!('401 Unauthorized', 401) unless current_user
    end

    def public_request?
      request.path.start_with?(
        '/api/v1/public/',
        '/api/v1/chemspectra/',
        '/api/v1/ketcher/layout',
        '/api/v1/gate/receiving',
        '/api/v1/gate/ping',
        *Chemotion::RepoAPI::PUBLIC_URLS
      )
    end

    def cache_key(search_method, arg, molfile, collection_id, molecule_sort, opt) # rubocop:disable Metrics/ParameterLists
      molecule_sort = molecule_sort == 1
      inchikey = Chemotion::OpenBabelService.inchikey_from_molfile molfile

      [
        latest_updated,
        search_method,
        arg,
        inchikey,
        collection_id,
        molecule_sort,
        opt,
      ]
    end

    def to_snake_case_key(key)
      key.to_s.underscore.to_sym
    end

    def to_rails_snake_case(val)
      case val
      when Array
        val.map { |v| to_rails_snake_case(v) }
      when Hash
        Hash[val.map { |k, v| [to_snake_case_key(k), to_rails_snake_case(v)] }] # rubocop:disable Style/HashConversion
      else
        val
      end
    end

    def to_camelcase_key(key)
      key.to_s.camelcase(:lower).to_sym
    end

    def to_json_camel_case(val)
      case val
      when Array
        val.map { |v| to_json_camel_case(v) }
      when Hash
        Hash[val.map { |k, v| [to_camelcase_key(k), to_json_camel_case(v)] }] # rubocop:disable Style/HashConversion
      else
        val
      end
    end
  end

  helpers PaginationGuardHelpers

  before do
    enforce_public_page_cap!
    authenticate! unless public_request?
  end

  # Every element the user sees arrives through this API, so its responses are
  # the ones that must not survive in the browser cache after logout. The
  # ApplicationController filter cannot do this: Grape is not an
  # ActionController. Public endpoints are exempt -- they serve no session data.
  #
  # finally, not after: Grape runs after filters only on the success path, so
  # error!/rescue_from responses -- 401 included -- would go out uncached.
  # Binary bodies are left alone; making every thumbnail re-download on each
  # render costs more than it protects.
  finally do
    next if public_request?
    next if header['Content-Type'].present? && header['Content-Type'].exclude?('json')

    header 'Cache-Control', 'no-store'
  end

  # desc: whitelisted tables and columns for advanced_search
  WL_TABLES = {
    'samples' => %w[
      name short_label external_label xref content is_top_secret decoupled
      stereo boiling_point melting_point density molarity_value target_amount_value
      description location purity solvent inventory_sample sum_formula molecular_mass
      dry_solvent
    ],
    'reactions' => %w[
      name short_label status conditions rxno content temperature duration
      role purification tlc_solvents tlc_description rf_value dangerous_products
      plain_text_description plain_text_observation
    ],
    'wellplates' => %w[name short_label readout_titles content plain_text_description],
    'screens' => %w[name collaborator requirements conditions result content plain_text_description],
    'research_plans' => %w[name body content],
    'elements' => %w[name short_label],
    'sequence_based_macromolecule_samples' => %w[
      name function_or_application obtained_by supplier concentration_value molarity_value activity_per_volume_value
      activity_per_mass_value formulation purity purity_detection purification_method organism taxon_id strain tissue
    ],
  }.freeze

  TARGET = Rails.env.production? ? 'https://www.chemotion-repository.net/' : 'http://localhost:3000/'

  # TODO: unify ELEMENTS and ELEMENT_CLASS. ELEMENTS is only used to iterate over ELEMENT_CLASS, which can be simply
  #       replaced by ELEMENT_CLASS.keys if required
  # Chemotion Repository narrows this set. The upstream ELN list is
  # `research_plan screen wellplate reaction sample cell_line
  #  device_description sequence_based_macromolecule_sample vessel`.
  # Iterated by collection_api / element_api / permission_api / profile_api.
  ELEMENTS = Chemotion::RepoAPI::ELEMENTS

  # Chemotion Repository narrows this map to research_plan / reaction /
  # sample. Upstream ELN also exposes screen, wellplate, cell_line,
  # device_description, vessel, and sequence_based_macromolecule_sample.
  ELEMENT_CLASS = Chemotion::RepoAPI::ELEMENT_CLASS

  mount Chemotion::LiteratureAPI
  mount Chemotion::CasLookupAPI
  mount Chemotion::ContainerAPI
  mount Chemotion::MoleculeAPI
  mount Chemotion::CollectionAPI
  mount Chemotion::SyncCollectionAPI
  mount Chemotion::SampleAPI
  mount Chemotion::ReactionAPI
  mount Chemotion::WellplateAPI
  mount Chemotion::ResearchPlanAPI
  mount Chemotion::ResearchPlanMetadataAPI
  mount Chemotion::ScreenAPI
  mount Chemotion::UserAPI
  mount Chemotion::ReactionSvgAPI
  mount Chemotion::PermissionAPI
  mount Chemotion::SuggestionAPI
  mount Chemotion::SearchAPI
  mount Chemotion::ReportAPI
  mount Chemotion::AttachmentAPI
  mount Chemotion::PublicAPI
  mount Chemotion::ProfileAPI
  mount Chemotion::CodeLogAPI
  mount Chemotion::DeviceAPI
  mount Chemotion::InboxAPI
  mount Chemotion::IconNmrAPI
  mount Chemotion::DevicesAnalysisAPI
  mount Chemotion::GateAPI
  mount Chemotion::ElementAPI
  mount Chemotion::ChemSpectraAPI
  mount Chemotion::InstrumentAPI
  mount Chemotion::MessageAPI
  mount Chemotion::AdminAPI
  mount Chemotion::AdminUserAPI
  mount Chemotion::EditorAPI
  mount Chemotion::UiAPI
  mount Chemotion::OlsTermsAPI
  mount Chemotion::PredictionAPI
  mount Chemotion::ComputeTaskAPI
  mount Chemotion::TextTemplateAPI
  mount Chemotion::ReportTemplateAPI
  mount Chemotion::PrivateNoteAPI
  mount Chemotion::NmrdbAPI
  mount Chemotion::MeasurementsAPI
  mount Chemotion::AttachableAPI
  mount Chemotion::SampleTaskAPI
  mount Chemotion::ThirdPartyAppAPI
  mount Chemotion::CalendarEntryAPI
  mount Chemotion::CommentAPI
  mount Chemotion::CellLineAPI
  mount Labimotion::LabimotionAPI
  mount Chemotion::InventoryAPI
  mount Chemotion::AffiliationAPI
  mount Chemotion::AdminDeviceAPI
  mount Chemotion::AdminDeviceMetadataAPI
  mount Chemotion::ChemicalAPI
  mount Chemotion::DeviceDescriptionAPI
  mount Chemotion::VersionAPI
  mount Chemotion::ComponentAPI
  mount Chemotion::VesselAPI
  mount Chemotion::SequenceBasedMacromoleculeAPI
  mount Chemotion::SequenceBasedMacromoleculeSampleAPI

  # Chemotion Repository-only API aggregator — mounts all repo-specific APIs.
  mount Chemotion::RepoAPI

  add_swagger_documentation(
    info: {
      "title": "Chemotion Repository",
      "version": "1.0"
    },
    host: Rails.env.production? ? 'www.chemotion-repository.net' : 'localhost:3000',
    schemes: [Rails.env.production? ? 'https' : 'http']
  ) if Rails.env.development?
end
