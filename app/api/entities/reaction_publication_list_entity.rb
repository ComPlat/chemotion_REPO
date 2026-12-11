# frozen_string_literal: true

# Entity module
module Entities
  class ReactionPublicationListEntity < Grape::Entity
    expose :id, :reaction_svg_file, :name
    expose :new_version if ENV['REPO_VERSIONING'] == 'true'

    expose :embargo do |obj|
      obj[:embargo] || ''
    end

    # A scheme-only reaction's reserved DOI is never registered (Publication#public_doi).
    expose :taggable_data do |obj|
      data = obj[:taggable_data] || {}
      data['scheme_only'] == true ? data.except('doi') : data
    end

    expose :pub_id do |obj|
      obj[:pub_id] || ''
    end

    expose :published_at do |obj|
      obj[:published_at] || ''
    end

    expose :ana_cnt do |obj|
      obj[:ana_cnt] || ''
    end
  end
end
