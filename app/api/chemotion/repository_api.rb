# frozen_string_literal: true

require 'securerandom'
module Chemotion
  # Repository API
  class RepositoryAPI < Grape::API
    include Grape::Kaminari
    helpers RepoParamsHelpers
    helpers RepositoryHelpers

    namespace :repository do
      before do
        error!('404 user not found', 404) unless current_user
      end

      after_validation do
        @is_reviewer = User.reviewer_ids.include?(current_user.id)
        @is_embargo_viewer = User.embargo_viewer_ids.include?(current_user.id)
      end

      namespace :review_list do
        helpers ReviewHelpers
        desc 'Get review list'
        params do
          use :get_review_list_params
        end
        before do
        end
        paginate per_page: 10, offset: 0, max_per_page: 100
        get do
          get_review_list(params, current_user, @is_reviewer)
        end
      end

      ## Get embargo selection list for submission
      namespace :embargo_list do
        helpers EmbargoHelpers
        desc 'Get embargo list'
        params do
          optional :is_submit, type: Boolean, default: false, desc: 'Publication submission'
        end
        before do
        end
        get do
          embargo_select_list(params[:is_submit], current_user, @is_reviewer, @is_embargo_viewer)
        end
      end

      namespace :assign_embargo do
        helpers EmbargoHelpers
        desc 'assign to an embargo bundle'
        params do
          use :assign_embargo_params
        end
        after_validation do
          declared_params = declared(params, include_missing: false)
          @element = declared_params[:element]
          @embargo_id = declared_params[:new_embargo]
          pub = Publication.find_by(element_type: @element['type'], element_id: @element['id'])
          error!('404 Publication not found', 404) unless pub
          error!("404 Publication state must be #{Publication::STATE_REVIEWED}", 404) unless pub.state == Publication::STATE_REVIEWED
          error!('401 Unauthorized', 401) unless pub.published_by == current_user.id
          if @embargo_id.to_i.positive?
            e_col = Collection.find(@embargo_id.to_i)
            error!('404 This embargo has been released.', 404) unless e_col.parent_id == current_user.publication_embargo_collection&.id
          end
        end
        post do
          if @embargo_id.to_i >= 0
            embargo = Repo::EmbargoHandler.find_or_create_embargo(@embargo_id.to_i, current_user)
          end
          assign_embargo(@element, embargo, current_user, @embargo_id.to_i.zero?)
        rescue StandardError => e
          { error: e.message }
        end
      end

      ## TO BE CHECKED
      resource :compound do
        # helpers RepositoryHelpers
        desc 'compound'
        params do
          requires :id, type: Integer, desc: 'Element id'
          optional :data, type: String
          optional :xcomp, type: String
        end
        resource :request do
          post do
            PublicationMailer.mail_request_compound(current_user, params[:id], params[:data], 'request').deliver_now
            PublicationMailer.mail_request_compound(current_user, params[:id], params[:data], 'confirmation').deliver_now
          end
        end
        resource :update do
          # A compound's X-Vial number is set by the reviewers; reading the sample is not enough.
          after_validation do
            error!('401 Unauthorized', 401) unless User.reviewer_ids.include?(current_user.id)

            @pub = ElementTag.find_by(taggable_type: 'Sample', taggable_id: params[:id])
            error!('404 No data found', 404) unless @pub
          end
          post do
            update_compound(@pub, params, current_user)
          end
        end
      end

      resource :comment do
        # helpers RepositoryHelpers
        desc 'Publication comment (public)'
        params do
          requires :id, type: Integer, desc: 'Element id'
          optional :type, type: String, values: %w[Reaction Sample Container Collection]   ### TO BE CHECKED (Collection)
          requires :pageId, type: Integer, desc: 'Page Element id'
          optional :pageType, type: String, values: %w[reactions molecules]
          optional :comment, type: String
        end
        after_validation do
          @pub = Publication.find_by(element_type: params[:type], element_id: params[:id])
          error!('404 No data found', 404) unless @pub

          element_check = params[:type] == 'Container' ? @pub.root.element : @pub.element
          element_policy = ElementPolicy.new(current_user, element_check)
          error!('401 Unauthorized', 401) unless element_policy.read? || User.reviewer_ids.include?(current_user.id)
        end
        post 'user_comment' do
          PublicationMailer.mail_user_comment(current_user, params[:id], params[:type], params[:pageId], params[:pageType], params[:comment]).deliver_now
        end
        # Whoever can read the element may mail a comment on it (user_comment); the comment shown
        # on its published page is the reviewers' to write.
        post 'reviewer' do
          error!('401 Unauthorized', 401) unless User.reviewer_ids.include?(current_user.id)

          update_public_comment(params, current_user)
        end
      end

      resource :reaction do
        helpers ReviewHelpers
        desc 'Return Reviewing serialized reaction'
        params do
          requires :id, type: Integer, desc: 'Reaction id'
        end
        after_validation do
          @reaction = Reaction.find_by(id: params[:id])
          error!('404 No data found', 404) unless @reaction

          element_policy = ElementPolicy.new(current_user, @reaction)
          error!('401 Unauthorized', 401) unless element_policy.read? || User.reviewer_ids.include?(current_user.id)

          @publication = @reaction.publication
          error!('404 No data found', 404) if @publication.nil?

          error!('401 The submission has been published', 401) if @publication.state == 'completed'
        end
        get do
          fetch_reviewing_reaction(@reaction, @publication, current_user)
        end
      end

      resource :sample do
        helpers ReviewHelpers
        desc 'Return Review serialized Sample'
        params do
          requires :id, type: Integer, desc: 'Sample id'
        end
        after_validation do
          @sample = Sample.find_by(id: params[:id])
          error!('401 No data found', 401) unless @sample
          element_policy = ElementPolicy.new(current_user, @sample)
          error!('401 Unauthorized', 401) unless element_policy.read? || User.reviewer_ids.include?(current_user.id)
          @publication = @sample.publication
          error!('401 No data found', 401) if @publication.nil?
          error!('401 The submission has been published', 401) if @publication.state == 'completed'
        end
        get do
          fetch_reviewing_sample(@sample, @publication, current_user)
        end
      end

      resource :metadata do
        # helpers RepositoryHelpers
        desc 'metadata of publication'
        params do
          requires :id, type: Integer, desc: 'Id'
          requires :type, type: String, desc: 'Type', values: %w[sample reaction]
        end
        after_validation do
          @root_publication = Publication.find_by(
            element_type: params['type'].classify,
            element_id: params['id']
          ).root
          error!('404 Publication not found', 404) unless @root_publication
          error!('401 Unauthorized', 401) unless User.reviewer_ids.include?(current_user.id) || @root_publication.published_by == current_user.id || (@root_publication.review['reviewers'] && @root_publication.review['reviewers'].include?(current_user.id))
        end
        post :preview do
          metadata_preview(@root_publication, current_user)
        end
        post :preview_zip do
          env['api.format'] = :binary
          content_type('application/zip, application/octet-stream')
          metadata_preview_zip(@root_publication, current_user)
        end
      end

      # desc: data curation results of a reaction under review, for reviewers only
      namespace :curation do
        params do
          requires :id, type: Integer, desc: 'Reaction id'
        end
        after_validation do
          error!('401 Unauthorized', 401) unless @is_reviewer
          @publication = Publication.find_by(element_type: 'Reaction', element_id: params[:id], ancestry: '/')
          error!('404 Publication not found', 404) unless @publication
        end

        desc 'Curation runs of the reaction; an unfinished latest run is checked with the server now and then'
        get do
          latest = Repo::Curation.runs(@publication).last
          begin
            Repo::Curation.refresh_now_and_then(@publication, latest['run']) if Repo::Curation.enabled? && latest
          rescue StandardError => e # the stored runs are still worth showing
            Rails.logger.warn("[Curation] refresh pub #{@publication.id}: #{e.class} #{e.message}")
          end
          { enabled: Repo::Curation.enabled? && Repo::Curation.applies_to?(@publication),
            runs: Repo::Curation.runs(@publication) }
        end

        desc 'Check the reaction again, as a new record on the curation server'
        post :rerun do
          error!('400 Curation is not enabled', 400) unless Repo::Curation.enabled?
          error!('400 A scheme-only reaction is not checked', 400) unless Repo::Curation.applies_to?(@publication)
          error!('400 The submission has been published', 400) if @publication.state == Publication::STATE_COMPLETED
          error!('409 The latest check is still running', 409) if Repo::Curation.busy?(@publication)

          Repo::Curation.start_run(@publication, 'manual')
          { enabled: true, runs: Repo::Curation.runs(@publication) }
        end
      end

      # desc: rebuild the old dataset thumbnails of a reaction, a sample or an analysis, for reviewers only
      namespace :thumbnails do
        params do
          requires :id, type: Integer, desc: 'Element id'
          requires :type, type: String, values: %w[Reaction Sample Container], desc: 'Element type'
        end
        after_validation do
          error!('401 Unauthorized', 401) unless @is_reviewer
          @attachments = ThumbnailRegeneration.published_attachments(params[:type], params[:id])
          error!('404 Publication not found', 404) unless @attachments
        end

        desc 'Rebuild the thumbnails smaller than the configured size, of the element and all published under it'
        post :regenerate do
          ThumbnailRegeneration.regenerate_attachments(@attachments)
        end
      end

      namespace :review_search_options do
        helpers ReviewHelpers
        desc 'Find matched review values'
        params do
          requires :type, type: String, allow_blank: false, desc: 'Type', values: %w[All Submitter Embargo]
          optional :element_type, type: String, desc: 'Type', values: %w[All Samples Reactions]
          optional :state, type: String, desc: 'Type', values: %w[All reviewed accepted pending]
        end
        get do
          review_advanced_search(params, current_user)
        end
      end

      # desc: create a minimal sample from the public welcome-page "New Entry" form
      # and drop it into the review pipeline so reviewers can see it.
      namespace :quickEntry do
        helpers RepositoryHelpers
        helpers SubmissionHelpers
        desc 'Create a minimum sample and send it for review via Quick Entry'
        params do
          optional :name, type: String, default: '', desc: 'Sample name'
          optional :molfile, type: String, desc: 'Molfile (preferred over smiles)'
          optional :smiles, type: String, desc: 'SMILES string (used if molfile is blank)'
          optional :target_amount_value, type: Float, default: 0.0, desc: 'Target amount value'
          optional :target_amount_unit, type: String, default: 'g', desc: 'Target amount unit (e.g. g, mg, mol)'
          optional :purity, type: Float, default: 1.0, desc: 'Purity (0..1)'
          optional :description, type: String, default: '', desc: 'Free-text description'
          optional :external_label, type: String, default: '', desc: 'External label'
          optional :melting_point_lowerbound, type: Float, desc: 'Lower bound of melting point (°C)'
          optional :melting_point_upperbound, type: Float, desc: 'Upper bound of melting point (°C)'
          optional :boiling_point_lowerbound, type: Float, desc: 'Lower bound of boiling point (°C)'
          optional :boiling_point_upperbound, type: Float, desc: 'Upper bound of boiling point (°C)'
          optional :license, type: String, default: 'CC BY-SA', desc: 'Creative Commons License'
          optional :orcid, type: String, desc: 'Author ORCID iD'
          optional :coauthors, type: Array[String], default: [], desc: 'Collaborator user IDs to add as co-authors'
          optional :reviewers, type: Array[String], default: [], desc: 'Collaborator user IDs to add as additional reviewers'
          optional :add_group_lead, type: Boolean, default: false, desc: 'Also include current user group leads as authors'
          optional :analyses_meta, type: String, desc: 'JSON-encoded analysis entries: [{name, type, instrument, content, file_count}]'
          optional :analyses, type: Array[File], desc: 'Analytical files, flat order matching analyses_meta file_counts'
          optional :references_meta, type: String, desc: 'JSON-encoded reference entries: [{title, doi, url, isbn, litype}]'
        end
        post do
          missing_structure = params[:molfile].blank? && params[:smiles].blank?
          error!('400 Provide either molfile or smiles', 400) if missing_structure

          if params[:orcid].present?
            orcid_val = params[:orcid].strip
            error!('400 Invalid ORCID format', 400) unless orcid_val.match?(/\A\d{4}-\d{4}-\d{4}-\d{3}[0-9X]\z/)
            providers = current_user.providers || {}
            if providers['orcid'] != orcid_val
              providers['orcid'] = orcid_val
              current_user.update!(providers: providers)
            end
          end

          coauthor_ids = coauthor_validation(params[:coauthors]) || []
          reviewer_ids = coauthor_validation(params[:reviewers]) || []

          references = []
          if params[:references_meta].present?
            begin
              references = Array(JSON.parse(params[:references_meta]))
            rescue JSON::ParserError
              error!('400 Invalid references_meta JSON', 400)
            end
            references.each_with_index do |ref, idx|
              next if [ref['title'], ref['doi'], ref['url'], ref['isbn']].any? { |v| v.to_s.strip.present? }

              error!("400 Reference ##{idx + 1}: provide at least a title, DOI, URL, or ISBN", 400)
            end
          end

          entries = []
          if params[:analyses_meta].present?
            begin
              parsed = JSON.parse(params[:analyses_meta])
              entries = Array(parsed)
            rescue JSON::ParserError
              error!('400 Invalid analyses_meta JSON', 400)
            end
          end

          uploaded_files = Array(params[:analyses]).select { |f| f.is_a?(Hash) && f[:tempfile] }
          if entries.empty? && uploaded_files.any?
            entries = uploaded_files.map do |file|
              { 'name' => File.basename(file[:filename].to_s, '.*'), 'file_count' => 1 }
            end
          end

          error!('400 At least one analysis is required', 400) if entries.empty?
          entries.each_with_index do |entry, idx|
            kind = entry['type'].to_s
            error!("400 Analysis ##{idx + 1}: please select an analysis type", 400) unless kind.match?(/\A\w{3,4}:\d{6,7}\s\|\s\w+/)
            error!("400 Analysis ##{idx + 1}: instrument is required", 400) if entry['instrument'].to_s.strip.empty?
            content_value = entry['content']
            content_text = if content_value.is_a?(Hash) && content_value['ops']
                             Array(content_value['ops']).map { |op| op['insert'].to_s }.join
                           else
                             content_value.to_s
                           end
            error!("400 Analysis ##{idx + 1}: content is required", 400) if content_text.strip.empty?
            error!("400 Analysis ##{idx + 1}: please attach at least one file", 400) if entry['file_count'].to_i < 1
          end

          staging_dir = nil
          analysis_entries = []
          if entries.any?
            staging_dir = Rails.root.join('tmp', 'quick_entry', SecureRandom.hex(12))
            FileUtils.mkdir_p(staging_dir)
            file_cursor = 0
            entries.each_with_index do |entry, idx|
              file_count = entry['file_count'].to_i
              entry_files = uploaded_files.slice(file_cursor, file_count) || []
              file_cursor += file_count

              staged = entry_files.map do |file|
                safe_name = "#{SecureRandom.hex(6)}_#{File.basename(file[:filename].to_s)}"
                dest = staging_dir.join(safe_name)
                FileUtils.cp(file[:tempfile].path, dest)
                {
                  filename: file[:filename],
                  path: dest.to_s,
                  content_type: file[:type],
                }
              end

              analysis_entries << {
                name: entry['name'].to_s,
                type: entry['type'].to_s,
                instrument: entry['instrument'].to_s,
                content: entry['content'],
                files: staged,
              }
            end
          end

          job_payload = {
            user_id: current_user.id,
            name: params[:name],
            external_label: params[:external_label].to_s,
            target_amount_value: params[:target_amount_value],
            target_amount_unit: params[:target_amount_unit],
            purity: params[:purity],
            description: params[:description].to_s,
            molfile: params[:molfile],
            smiles: params[:smiles],
            melting_point_lowerbound: params[:melting_point_lowerbound],
            melting_point_upperbound: params[:melting_point_upperbound],
            boiling_point_lowerbound: params[:boiling_point_lowerbound],
            boiling_point_upperbound: params[:boiling_point_upperbound],
            license: params[:license],
            coauthor_ids: coauthor_ids,
            reviewer_ids: reviewer_ids,
            add_group_lead: params[:add_group_lead] ? true : false,
            analysis_entries: analysis_entries,
            references: references,
            staging_dir: staging_dir&.to_s,
          }

          QuickEntrySubmissionJob.send(perform_method, job_payload)

          { status: 'queued', creation_source: 'quick_entry' }
        end
      end

      # desc: submit sample data for publication
      namespace :publishSample do
        helpers SubmissionHelpers
        desc 'Publish Samples with chosen Dataset'
        params do
          use :publish_sample_params
        end
        after_validation do
          @sample = current_user.samples.find_by(id: params[:id])
          @sample = current_user.versions_collection.samples.find_by(id: params[:id]) unless @sample
          error!('You do not have permission to publish this sample', 403) unless @sample

          analyses = @sample&.analyses&.where(id: params[:analysesIds])
          links = @sample&.links&.where(id: params[:analysesIds])

          # To fix issue: Relation passed to #or must be structurally compatible. Incompatible values: [:joins]
          # Use Ruby Merge instead of ActiveRecord #or (Limitation: Performance, Sorting, DB Query Optimization)
          @analyses = (analyses.to_a + links.to_a).uniq # Avoid duplication
          ols_validation(@analyses)
          error!('No analysis data available for publication', 404) if @analyses.empty?

          @author_ids = if params[:addMe]
                          [current_user.id] + coauthor_validation(params[:coauthors])
                        else
                          coauthor_validation(params[:coauthors])
                        end

          if ENV['REPO_VERSIONING'] == 'true'
            previous_version = @sample&.tag&.taggable_data['previous_version']
            ## if previous_license && previous_license != params[:license]
            if previous_version && previous_version['license'] != params[:license]
              error!('License does not match previous version', 400)
            end
          end

          @author_ids |= current_user.group_leads.pluck(:id) if params[:addGroupLead]
        end

        post do
          validate_embargo_choice(params[:embargo])
          # Reserving its DOIs (put :dois) is still fine: the reaction's submission uses them.
          if ENV['REPO_VERSIONING'] == 'true' && @sample.product_of_reaction_version?
            error!('This sample is a product of a new reaction version: submit the reaction, ' \
                   'the product is submitted with it.', 400)
          end
          refuse_resubmission(@sample)
          declared_params = declared(params, include_missing: false)
          SubmittingJob.send(perform_method, declared_params, 'Sample', @author_ids, current_user.id)
          @sample.reload
          send_message_and_tag(@sample, current_user)
        end

        put :dois do
          @sample.reserve_suffix
          @sample.reserve_suffix_analyses(@analyses)
          @sample.reload
          @sample.tag_reserved_suffix(@analyses)
          ## { sample: SampleSerializer.new(@sample).serializable_hash.deep_symbolize_keys }
          present @samples, with: Entities::SampleEntity, root: :sample
        end
      end

      # desc: submit reaction data for publication
      namespace :publishReaction do
        helpers SubmissionHelpers
        desc 'Publish Reaction with chosen Dataset'
        params do
          use :publish_reaction_params
        end
        after_validation do
          @reaction = current_user.reactions.find_by(id: params[:id])
          @reaction = current_user.versions_collection.reactions.find_by(id: params[:id]) unless @reaction
          error!('You do not have permission to publish this reaction', 404) unless @reaction

          @analysis_set = @reaction.analyses.where(id: params[:analysesIds]) | @reaction&.links&.where(id: params[:analysesIds]) \
                          | Container.where(id: (@reaction.samples.map(&:analyses).flatten.map(&:id) & params[:analysesIds])) \
                          | Container.where(id: (@reaction.samples.map(&:links).flatten.map(&:id) & params[:analysesIds]))
          ols_validation(@analysis_set)
          error!('No analysis data available for publication', 404) unless @analysis_set.present?

          @author_ids = if params[:addMe]
                          [current_user.id] + coauthor_validation(params[:coauthors])
                        else
                          coauthor_validation(params[:coauthors])
                        end

          if ENV['REPO_VERSIONING'] == 'true'
            previous_version = @reaction&.tag&.taggable_data['previous_version']
            ## if previous_license && previous_license != params[:license]
            if previous_version && previous_version['license'] != params[:license]
              error!('License does not match previous version', 400)
            end
          end
          @author_ids |= current_user.group_leads.pluck(:id) if params[:addGroupLead]
        end
        post do
          validate_embargo_choice(params[:embargo])
          refuse_resubmission(@reaction)
          declared_params = declared(params, include_missing: false)
          declared_params[:scheme_only] = false
          SubmittingJob.send(perform_method, declared_params, 'Reaction', @author_ids, current_user.id)
          @reaction.reload
          send_message_and_tag(@reaction, current_user)
        end

        put :dois do
          analysis_set_ids = @analysis_set&.map(&:id)
          reserve_reaction_dois(@reaction, @analysis_set, analysis_set_ids)
        end
      end

      # desc: submit several samples and reactions at once, sharing the submission settings
      namespace :publishBulk do
        helpers SubmissionHelpers
        helpers CollectionHelpers
        helpers do
          def find_bulk_element(type, id)
            relation = type == 'Sample' ? :samples : :reactions
            current_user.send(relation).find_by(id: id) ||
              current_user.versions_collection.send(relation).find_by(id: id)
          end

          def bulk_analyses(element, analyses_ids)
            own = element.analyses.where(id: analyses_ids).to_a + element.links.where(id: analyses_ids).to_a
            return own.uniq unless element.is_a?(Reaction)

            sample_ids = element.samples.flat_map { |s| s.analyses.ids + s.links.ids }
            (own + Container.where(id: sample_ids & analyses_ids).to_a).uniq
          end

          def validate_bulk_element(entry, reaction_ids)
            element = find_bulk_element(entry[:type], entry[:id])
            label = "#{entry[:type]} #{element&.short_label || entry[:id]}"
            error!("You do not have permission to publish #{label}", 403) unless element
            refuse_resubmission(element, label)
            validate_bulk_product(element, label, reaction_ids)

            analyses = bulk_analyses(element, entry[:analysesIds])
            ols_validation(analyses)
            error!("No analysis data available for publication of #{label}", 404) if analyses.empty?

            validate_bulk_version(element, label) if ENV['REPO_VERSIONING'] == 'true'
            element
          end

          # One message for the whole submission; each element still gets its own
          # once it has been submitted or has failed.
          def notify_bulk_submitted(labels)
            notify_submitting(current_user, "Your submission of #{labels.join(', ')} is currently being processed. " \
                                            'You will receive a notification for each element upon completion.')
          rescue StandardError => e
            Publication.repo_log_exception(e, { user: current_user.id })
          end

          # Each element once, and a sample not also as a material of a selected
          # reaction: submitting the reaction copies every sample of it, so the
          # sample would be submitted a second time on its own.
          def validate_bulk_selection(elements)
            keys = elements.map { |e| [e[:type], e[:id]] }
            error!('An element is selected twice', 400) if keys.uniq.size < keys.size

            ids = ->(type) { keys.select { |t, _| t == type }.map(&:last) }
            sample, reaction = ReactionsSample.joins(:reaction, :sample)
                                              .where(reaction_id: ids.call('Reaction'), sample_id: ids.call('Sample'))
                                              .pick('samples.short_label', 'reactions.short_label')
            return unless sample

            error!("Sample #{sample} is submitted with reaction #{reaction}: deselect it", 400)
          end

          # A product goes with its reaction, or on its own from its own publish panel.
          # With its reaction selected, validate_bulk_selection says it goes with it.
          def validate_bulk_product(element, label, reaction_ids)
            return unless element.is_a?(Sample)

            products = element.reactions_as_product
            return if !products.exists? || products.exists?(id: reaction_ids)

            error!("#{label} is a reaction product: submit it from its own publish panel", 400)
          end

          # The same refusals the single-element endpoints make for a new version.
          def validate_bulk_version(element, label)
            if element.is_a?(Sample) && element.product_of_reaction_version?
              error!("#{label} is a product of a new reaction version: submit the reaction instead", 400)
            end

            previous_version = element.tag&.taggable_data&.dig('previous_version')
            return unless previous_version && previous_version['license'] != params[:license]

            error!("License does not match the previous version of #{label}", 400)
          end
        end

        desc 'Resolve the samples and reactions selected in the element list'
        params do
          requires :ui_state, type: Hash do
            requires :collection_id, type: Integer
            optional :is_sync_to_me, type: Boolean, default: false
            optional :sample, type: Hash
            optional :reaction, type: Hash
          end
        end
        post :selection do
          ui_state = params[:ui_state]
          cid = fetch_collection_id_w_current_user(ui_state[:collection_id], ui_state[:is_sync_to_me])
          # Ordered, so that a selection over the modal's cap is cut at the same place each time.
          sample_ids = Sample.by_collection_id(cid).by_ui_state(ui_state[:sample]).for_user(current_user.id)
                             .order(:id).ids
          # Products go with their reaction or on their own panel, never in a bulk submission.
          products = ReactionsProductSample.joins(:reaction).where(sample_id: sample_ids)
                                           .pluck(:sample_id, 'reactions.short_label')
          {
            samples: sample_ids,
            reactions: Reaction.by_collection_id(cid).by_ui_state(ui_state[:reaction]).for_user(current_user.id)
                               .order(:id).ids,
            products: products.each_with_object({}) { |(id, label), acc| (acc[id] ||= []) << label },
          }
        end

        desc 'Submit several samples and reactions with the same authors, licence and embargo'
        params do
          use :publish_bulk_params
        end
        post do
          error!('No element selected', 400) if params[:elements].empty?
          validate_embargo_choice(params[:embargo])
          reaction_ids = params[:elements].select { |e| e[:type] == 'Reaction' }.pluck(:id)
          found = params[:elements].map { |entry| validate_bulk_element(entry, reaction_ids) }
          validate_bulk_selection(params[:elements])

          author_ids = coauthor_validation(params[:coauthors])
          author_ids = [current_user.id] + author_ids if params[:addMe]
          author_ids |= current_user.group_leads.pluck(:id) if params[:addGroupLead]
          error!('At least one author is required', 400) if author_ids.empty?

          # Tagged before the job runs: outside production it runs right here, and
          # a failed element's pending tag is cleared by the job, not after it.
          elements = params[:elements].zip(found).map do |entry, element|
            tag_as_submitted(element)
            { type: entry[:type], id: entry[:id], short_label: element.short_label }
          end
          notify_bulk_submitted(elements.pluck(:short_label))

          declared_params = declared(params, include_missing: false)
          BulkSubmittingJob.send(perform_method, declared_params, author_ids, current_user.id)
          { elements: elements }
        end
      end

      # desc: submit reaction data (scheme only) for publication
      namespace :publishReactionScheme do
        helpers SubmissionHelpers
        desc 'Publish Reaction Scheme only'
        params do
          use :publish_reaction_scheme_params
        end
        after_validation do
          @reaction = current_user.reactions.find_by(id: params[:id])
          @reaction = current_user.versions_collection.reactions.find_by(id: params[:id]) unless @reaction
          error!('You do not have permission to publish this reaction', 404) unless @reaction

          # Analyses are optional for a scheme-only reaction. Those sent along are
          # published with it, and like the scheme their DOIs are never registered.
          ids = params[:analysesIds]
          ols_validation(@reaction.analyses.where(id: ids) |
                         Container.where(id: @reaction.samples.flat_map { |s| s.analyses.ids } & ids))

          @author_ids = if params[:addMe]
            [current_user.id] + coauthor_validation(params[:coauthors])
          else
            coauthor_validation(params[:coauthors])
          end
        end
        post do
          validate_embargo_choice(params[:embargo])
          refuse_resubmission(@reaction)
          declared_params = declared(params, include_missing: false)
          declared_params[:scheme_only] = true
          SubmittingJob.send(perform_method, declared_params, 'Reaction', @author_ids, current_user.id)
          @reaction.reload
          send_message_and_tag(@reaction, current_user)
        end
      end

      namespace :create_new_version do
        desc 'Create a new version of a published Sample'
        params do
          requires :id, type: Integer, desc: 'id'
          requires :type, type: String, desc: 'type', values: %w[samples reactions containers]
          optional :parent_id, type: Integer, desc: 'parent id'
          optional :parent_type, type: String, desc: 'parent type', values: %w[sample reaction]
          optional :link_id, type: Integer, desc: 'link id'
          optional :schemeOnly, type: Boolean, desc: 'schemeOnly', default: false
          optional :is_async, type: Boolean, desc: 'perform job method', default: false
        end
        after_validation do
          error!('400 type not supported', 400) if ENV['REPO_VERSIONING'] != 'true'

          @scheme_only = params[:schemeOnly] || false
          @id = params[:id]
          @element_type = params[:type]
          if params[:type] == 'containers'
            @element =  current_user.versions_collection.send(:"#{params[:parent_type]}s").find_by(id: params[:parent_id], created_by: current_user.id)
          else
            # scheme-only reactions are published into their own collection, not the public one
            scheme_only_reaction = @scheme_only && @element_type == 'reactions'
            published =
              scheme_only_reaction ? Collection.scheme_only_reactions_collection : Collection.public_collection
            # nil when this instance has no scheme-only reactions collection
            @element = published&.send(@element_type)&.find_by(id: @id, created_by: current_user.id)
          end
          error!('401 Unauthorized', 401) unless @element

          ## Analysis only
          if params[:type] == 'containers'
            # the link must belong to the element and point at the requested analysis
            @link = @element.links.find_by(id: params[:link_id]) if params[:link_id]
            target_matches = @link&.extended_metadata&.dig('target_id').to_s == params[:id].to_s
            error!('401 Unauthorized', 401) unless @link && target_matches

            # The analysis has to be the user's own, under a sample or reaction. The link's target
            # is written by the element update API, so it says which analysis to version, not whose.
            @analysis = Container.find_by(id: params[:id])
            root = @analysis&.root_element
            owned = (root.is_a?(Sample) || root.is_a?(Reaction)) && root.created_by == current_user.id
            error!('401 Unauthorized', 401) unless owned
          end

          ## Product only
          if params[:parent_id] && params[:type] == 'samples'
            @parent = Collection.public_collection.reactions.find_by(id: params[:parent_id]) ||
            current_user.versions_collection.reactions.find_by(id: params[:parent_id]) ||
            error!('Reaction not found', 404)

            error!('Sample not part of reaction', 400) unless @parent.samples.exists?(@element.id)
          end
        end
        post do
          # method = ENV['PUBLISH_MODE'] == 'production' ? :perform_later : :perform_now
          method = params[:is_async] ? :perform_later : :perform_now
          method = :perform_now unless ENV['PUBLISH_MODE'] == 'production'

          VersioningJob.send(method, params[:type], @element, @parent, @analysis, @link, current_user, @scheme_only)
          { newVerCol: current_user.version_sync_collection }
        end
      end

      namespace :reviewing do
        helpers ReviewHelpers
        helpers RepoCommentHelpers

        desc 'process reviewed publication'
        params do
          use :reviewing_params
        end

        helpers do
          def process_review(action)
            Repo::ReviewProcess.new(params, current_user.id, action).process
          end

          def extract_action
            env['api.endpoint'].routes.first.pattern.origin[/[^\/]+$/]
          end
        end

        before do
          @root_publication = Publication.find_by(element_type: params['type'].classify,element_id: params['id']).root
          reviewer_auth = User.reviewer_ids.include?(current_user.id) && (@root_publication.state == Publication::STATE_PENDING || @root_publication.state == Publication::STATE_ACCEPTED)
          grouplead_auth = @root_publication.review&.dig('reviewers')&.include?(current_user&.id) && @root_publication.state == Publication::STATE_PENDING
          submitter_auth = (@root_publication.published_by == current_user.id || @root_publication.review&.dig('submitters')&.include?(current_user&.id)) && @root_publication.state == Publication::STATE_REVIEWED
          error!('Unauthorized. The operation cannot proceed.', 401) unless reviewer_auth || grouplead_auth || submitter_auth
        end

        post :comment do
          process_review(extract_action)
        end

        post :comments do
          process_review(extract_action)
        end

        post :reviewed do
          process_review(extract_action)
        end

        post :submit do
          process_review(extract_action)
        end

        post :approved do
          process_review(extract_action)
        end

        post :accepted do
          process_review(extract_action)
        end

        post :revert do
          process_review(extract_action)
        end

        post :declined do
          process_review(extract_action)
        end
      end

      # namespace :revert_publication_state do
      #   helpers ReviewHelpers

      #   desc 'Revert publication state from accepted to pending'
      #   params do
      #     requires :id, type: Integer, desc: 'Element ID'
      #     requires :type, type: String, desc: 'Element Type (Sample or Reaction)'
      #     requires :reason, type: String, desc: 'Reason for reverting'
      #   end

      #   before do
      #     # Only reviewers can revert publication states
      #     @is_reviewer = User.reviewer_ids.include?(current_user.id)
      #     error!('Unauthorized. Only reviewers can revert publication states.', 401) unless @is_reviewer
      #   end

      #   after_validation do
      #     @publication = Publication.find_by(
      #       element_type: params[:type].classify,
      #       element_id: params[:id],
      #       ancestry: '/'
      #     )

      #     error!('Publication not found', 404) unless @publication
      #     error!('Publication must be in accepted state to revert', 400) unless @publication.state == Publication::STATE_ACCEPTED
      #   end

      #   post do
      #     begin
      #       byebug
      #       # Store the revert information in the review history
      #       review_data = @publication.review || {}
      #       review_data['history'] ||= []
      #       review_data['history'] << {
      #         action: 'reverted',
      #         state: 'pending',
      #         username: current_user.name,
      #         userid: current_user.id,
      #         comment: params[:reason],
      #         timestamp: Time.now.strftime('%d-%m-%Y %H:%M:%S'),
      #       }
      #       review_data['history'] << {
      #         action: 'reviewing',
      #         state: 'pending',
      #         type: 'reviewed',
      #       }

      #       @publication.review = review_data
      #       @publication.save!

      #       # Update the publication state to pending
      #       @publication.update_state(Publication::STATE_PENDING)

      #       # Move element back to reviewing collection
      #       element = @publication.element
      #       if element.present?
      #         reviewing_col = Collection.element_to_review_collection
      #         pub_user = User.with_deleted.find(@publication.published_by)
      #         pending_col = pub_user.pending_collection

      #         # Remove from accepted collection
      #         accepted_col = Collection.embargo_accepted_collection
      #         if element.is_a?(Reaction)
      #           CollectionsReaction.where(reaction_id: element.id, collection_id: accepted_col.id).destroy_all
      #         elsif element.is_a?(Sample)
      #           CollectionsSample.where(sample_id: element.id, collection_id: accepted_col.id).destroy_all
      #         end

      #         # Add to reviewing collection
      #         if element.is_a?(Reaction)
      #           reviewing_col.each do |col|
      #             CollectionsReaction.find_or_create_by!(
      #               reaction_id: element.id,
      #               collection: col,
      #             )
      #           end
      #         elsif element.is_a?(Sample)
      #           reviewing_col.each do |col|
      #             CollectionsSample.find_or_create_by!(
      #               sample_id: element.id,
      #               collection: col,
      #             )
      #           end
      #         end
      #       end

      #       # Send notification to submitter
      #       submitter = User.with_deleted.find(@publication.published_by)
      #       if submitter.present?
      #         # You can add email notification here if needed
      #         # PublicationMailer.revert_notification(submitter, @publication, params[:reason], current_user).deliver_later
      #       end

      #       {
      #         success: true,
      #         message: "Publication reverted to pending state successfully",
      #         publication_id: @publication.id,
      #         element_id: @publication.element_id,
      #         element_type: @publication.element_type,
      #         new_state: Publication::STATE_PENDING
      #       }
      #     rescue StandardError => e
      #       Publication.repo_log_exception(e, {
      #         params: params,
      #         user_id: current_user&.id,
      #         publication_id: @publication&.id
      #       })
      #       { error: e.message }
      #     end
      #   end
      # end

      namespace :save_repo_authors do
        helpers ReviewHelpers
        desc 'Save REPO authors'
        params do
          use :save_repo_authors_params
        end

        after_validation do
          if User.reviewer_ids.include?(current_user.id)
            @pub = Publication.find_by(element_id: params[:elementId], element_type: params[:elementType])
          else
            @pub = Publication.find_by(element_id: params[:elementId], element_type: params[:elementType], published_by: current_user.id)
          end
          if @pub.nil?
            pub_tmp = Publication.find_by(element_id: params[:elementId], element_type: params[:elementType])
            if pub_tmp&.review&.dig('submitters')&.include?(current_user.id)
              @pub = pub_tmp
            end
          end
          error!('404 No publication found', 404) unless @pub
        end

        post do
          save_repo_authors(params, @pub, current_user)
        end
      end

      namespace :save_repo_labels do
        helpers UserLabelHelpers
        desc 'Save REPO user labels'
        params do
          use :save_repo_labels_params
        end
        after_validation do
          if @is_reviewer
            @publication = Publication.find_by(element_id: params[:elementId], element_type: params[:elementType])
          else
            @publication = Publication.find_by(element_id: params[:elementId], element_type: params[:elementType], published_by: current_user.id)
          end
          error!('404 No publication found', 404) unless @publication
        end
        post do
          element = @publication.element
          update_element_labels(@publication.element, params[:user_labels], current_user.id)
        end
      end

      namespace :embargo do
        helpers EmbargoHelpers
        desc 'Generate account with chosen Embargo'
        params do
          requires :collection_id, type: Integer, desc: 'Embargo Collection Id'
        end

        after_validation do
          @embargo_collection = Collection.find_by(id: params[:collection_id])
          error!('Collection not found', 404) unless @embargo_collection

          unless User.reviewer_ids.include?(current_user.id)
            @sync_emb_col = @embargo_collection.sync_collections_users.where(user_id: current_user.id)&.first
            error!('Collection not found!', 404) unless @sync_emb_col
          end
        end

        # Declared ahead of the endpoints: an endpoint only gets the helpers declared before it.
        helpers do
          # The namespace check above lets anonymous embargo accounts read the bundle; changing
          # it - its metadata, its entries, its accounts - is for the reviewers and the submitters.
          def authorize_bundle_edit!
            col_pub = @embargo_collection.publication
            error!('404 No publication found', 404) if col_pub.nil?
            error!('401 Unauthorized', 401) unless User.reviewer_ids.include?(current_user.id) ||
                                                   col_pub.submitted_by?(current_user)
          end

          # The contributor shown in the authors modal can be another submitter of the bundle, whose
          # affiliations are not a submitter's to change: only a reviewer applies anyone's.
          def authorize_bundle_contributor!(contributor)
            return if contributor.nil? || User.reviewer_ids.include?(current_user.id)

            error!('401 Unauthorized', 401) unless contributor[:id] == current_user.id
          end
        end

        get :list do
          embargo_list(@embargo_collection, current_user)
        end

        post :account do
          authorize_bundle_edit!
          create_anonymous_user(@embargo_collection, current_user)
        end

        # Only requests the release; EmbargoReleaseJob runs it at night.
        post :release do
          Repo::EmbargoReleaseRequest.request(@embargo_collection.id, current_user.id)
        end

        post :cancel_release do
          authorize_bundle_edit!
          Repo::EmbargoReleaseRequest.cancel(@embargo_collection.id, current_user.id)
        end

        post :delete do
          authorize_bundle_edit!
          Repo::EmbargoHandler.delete(@embargo_collection.id, current_user.id)
        end

        post :refresh do
          col_pub = @embargo_collection.publication
          col_pub&.refresh_embargo_metadata
          col_pub&.seen_by(current_user)
        end

        desc "Apply one author list, the contributor's affiliations, or both to every submission of an embargo bundle"
        params do
          use :bundle_authors_params
        end
        post :authors do
          authorize_bundle_edit!
          # include_missing: false, or a left-out half would come back as [] / {} and read as given.
          args = declared(params, include_missing: false)
          authorize_bundle_contributor!(args[:contributor])
          Repo::EmbargoAuthors.new(@embargo_collection, args[:creators], current_user,
                                   contributor: args[:contributor]).apply
        end

        desc 'List the references of the submissions of an embargo bundle'
        params do
          requires :collection_id, type: Integer, desc: 'Embargo Collection Id'
        end
        get :references do
          Repo::EmbargoReferences.new(@embargo_collection, current_user).list
        end

        desc 'Put one reference on every submission of an embargo bundle'
        params do
          use :bundle_reference_params
        end
        post :references do
          authorize_bundle_edit!
          Repo::EmbargoReferences.new(@embargo_collection, current_user).apply(declared(params)[:ref])
        end

        desc 'Remove one reference from every submission of an embargo bundle'
        params do
          requires :collection_id, type: Integer, desc: 'Embargo Collection Id'
          requires :literature_id, type: Integer, desc: 'Literature id of the reference'
        end
        delete :references do
          authorize_bundle_edit!
          Repo::EmbargoReferences.new(@embargo_collection, current_user).remove(params[:literature_id])
        end

        post :move do
          authorize_bundle_edit!
          begin
            move_embargo(@embargo_collection, params, current_user)
          rescue StandardError => e
            { error: e.message }
          end
        end
      end
    end
  end
end
