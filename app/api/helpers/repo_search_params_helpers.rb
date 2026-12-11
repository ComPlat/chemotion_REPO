# frozen_string_literal: true

# Grape params for the publication search API (RepoSearchAPI), kept in one place
# the way RepoParamsHelpers keeps them for RepositoryAPI.
module RepoSearchParamsHelpers
  extend Grape::API::Helpers

  # The filter set. /facets and /results must accept the same one, so both use
  # this block.
  params :repo_search_filter_params do
    optional :years, type: [Integer]
    optional :authors, type: [Integer]
    optional :contributors, type: [Integer]
    optional :institutions, type: [String]
    optional :element_types, type: [String]
    optional :ontologies, type: [String]
    optional :reaction_types, type: [String]
    optional :embargoes, type: [String]
    optional :user_labels, type: [Integer]
    optional :scheme_only, type: Boolean
    optional :q, type: String
    optional :structure_query, type: String
    optional :structure_match, type: String, values: %w[sub sim]
    optional :tanimoto, type: Float
  end

  params :repo_search_facet_values_params do
    requires :facet, type: String,
                     values: %w[year author contributor institution ontology reaction_type embargo user_label]
    optional :q, type: String, default: ''
    optional :limit, type: Integer, default: RepoSearchFacetHelpers::DEFAULT_FACET_VALUE_LIMIT
  end

  params :repo_search_results_params do
    use :repo_search_filter_params
    optional :page, type: Integer, default: 1
    optional :per_page, type: Integer, default: 20
    optional :sort, type: String, values: %w[recent oldest], default: 'recent'
  end
end
