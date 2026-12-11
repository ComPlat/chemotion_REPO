module Repo
  class Submission
    # Raised when the element already has a submission in review. Kept apart from
    # the other failures so the submitter can be told what to do about it.
    class DuplicateSubmissionError < StandardError; end

    IN_REVIEW_STATES = [Publication::STATE_PENDING, Publication::STATE_REVIEWED, Publication::STATE_ACCEPTED].freeze

    # The bundle the element went into: a bulk submission to a new bundle sends
    # the elements after the first one into the bundle the first one created.
    attr_reader :embargo_collection

    def initialize(args)
      @user_id = args[:user_id]
      @type = args[:type]
      @id = args[:id]
      @author_ids = args[:author_ids]
      @group_reviewers = args[:group_leaders]
      @analyses_ids = args[:analyses_ids]
      @init_comment = args[:init_comment]
      @literal_ids = args[:refs]
      @license = args[:license]
      @embargo_id = args[:embargo]
      @scheme_only = args[:scheme_only] || false
      @scheme_params = args[:scheme_params] || []
      @step = 0
      init_data
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end

    def next_step
      @step += 1
    end

    def submitting
      logger(next_step, __method__)
      return unless @type == 'Sample' || @type == 'Reaction'

      @element = @type.constantize.find_by(id: @id)
      refuse_duplicate_submission

      scheme_only_handling if @type == 'Reaction' && @scheme_only == true
      @analyses = @element&.analyses&.where(id: @analyses_ids)&.order(:id)
      @analysis_set = @analyses | Container.where(id: @element.samples.flat_map { |s| s.analyses.ids } & @analyses_ids) if @type == 'Reaction' && @analyses_ids.present?
      @analysis_set_ids = @analysis_set&.map(&:id) if @type == 'Reaction' && @analysis_set && @analysis_set.length > 0

      # Build the publication atomically. duplicate_sample / duplicate_analyses
      # re-raise on failure, and without a transaction that left a half-built
      # tree behind for the review flow (e.g. a reaction whose product never got
      # duplicated). All of this is plain DB work — Doi.create_for_element! only
      # does Doi.create!, and process_element only moves collections — so it
      # rolls back cleanly. Caveat: attachment files written by
      # Usecases::Attachments::Copy are not transactional, so a rollback leaves
      # unreferenced files on disk; that is garbage rather than bad data.
      #
      # Everything irreversible or outward-facing (DataCite, jobs, the user
      # notification) stays *after* the commit, so it can only run for a
      # submission that actually succeeded.
      #
      # The embargo bundle is created in here rather than in init_data: for a new
      # bundle it writes a collection, a DOI and a publication, and creating those
      # before the transaction opened meant a failed submission kept them. A job
      # that failed and was retried left one empty bundle per attempt.
      ActiveRecord::Base.transaction do
        logger(next_step, 'find_or_create_embargo')
        find_or_create_embargo

        logger(next_step, 'create_publication_tag')
        @publication_tag = create_publication_tag

        logger(next_step, 'reviewer_collections')
        reviewer_collections

        logger(next_step, "prepare_#{@type.downcase}_data")
        @publication = send("prepare_#{@type.downcase}_data")

        logger(next_step, 'process_element')
        @publication.process_element
      end

      # The transaction has committed: the submission exists and has succeeded.
      # What follows is outward-facing — DOI tags, notifications, e-mails, the
      # tracker — and none of it can make that untrue, so each step is run on
      # its own. An e-mail that does not go out or a notification that cannot be
      # written used to raise all the way out of #submitting, where the rescue
      # tells the submitter their submission could not be completed and fails
      # the job, over a publication that is committed and under review.
      after_commit_step('update_tag_doi') { Repo::SubmissionApis.update_tag_doi(@publication.element) }

      col_pub = @embargo_collection&.publication
      after_commit_step('refresh_embargo_metadata') { col_pub.refresh_embargo_metadata } if col_pub

      after_commit_step('process_new_state_job') { @publication.process_new_state_job }

      if ExternalServicesConfig.repo_tracker_enabled?
        after_commit_step('send_repo_tracker_job') { send_repo_tracker_job }
      end

      after_commit_step('send_message_to_user') { send_message_to_user }

      after_commit_step('start_curation') { Repo::Curation.start_run(@publication, 'submission') } if @type == 'Reaction'

      logger(next_step, "#{__method__} completed, submmited element [#{@new_root&.id&.to_s}]\n ", {}, :info)

    rescue StandardError => e
      log_exception(e, { step: @step, method: __method__ })
      handle_failed_submission(e)
      raise e
    end

    # The element's submission still in the review pipeline, if any. The API
    # asks before queueing the job, so the submitter is refused on the spot;
    # the job asks again, since nothing stops two requests racing.
    #
    # Only a root publication counts. The child publications a reaction
    # submission creates for its samples also carry original_element_type
    # 'Sample', and those must not block submitting such a sample on its own.
    # A declined submission does not count: it is meant to be re-submitted, and
    # its publication keeps pointing at the same original. One sent back for
    # revision does: it is revised through the review, not submitted again.
    #
    # A new version is not copied: it is published as itself and has no
    # original, so for it the publication of the element itself is what counts.
    def self.in_review_publication(type, element)
      Publication.where(ancestry: '/', state: IN_REVIEW_STATES,
                        original_element_type: type, original_element_id: element.id).first ||
        new_version_in_review(element)
    end

    def self.new_version_in_review(element)
      return unless element.tag&.taggable_data&.dig('previous_version')

      Publication.where(element: element, state: IN_REVIEW_STATES).first
    end

    private_class_method :new_version_in_review

    private

    # Runs one of the side effects that follow the commit. They are logged like
    # every other step and, unlike every other step, a failure in one is not a
    # failed submission: it is logged and the remaining steps still run.
    def after_commit_step(name)
      logger(next_step, name)
      yield
    rescue StandardError => e
      log_exception(e, { step: @step, method: name })
    end

    def show_params
      { user_id: @user_id, type: @type, id: @id, author_ids: @author_ids, group_leaders: @group_reviewers, analyses_ids: @analyses_ids, refs: @literal_ids, license: @license, embargo: @embargo_id }
    end

    def init_data
      logger(@step, 'init_data', show_params, :info)
      @current_user = User.find_by(id: @user_id)
      @literals = Literal.where(id: @literal_ids) if @literal_ids.present?
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end

    # Building a submission is not idempotent: run twice for the same element it
    # produces two complete, independent publications. Nothing in the job stops
    # that — a retry re-enters here from the top — and a failed SubmittingJob
    # retried eight times duplicated one reaction eight times over.
    def refuse_duplicate_submission
      return if @element.nil?

      in_flight = self.class.in_review_publication(@type, @element)
      return if in_flight.nil?

      raise DuplicateSubmissionError,
            "#{@type} #{@element.id} already has a pending submission (publication #{in_flight.id})"
    end

    # Called from inside the build transaction so a rolled-back submission does
    # not keep the bundle it created. Picking an existing bundle only reads.
    def find_or_create_embargo
      return unless @embargo_id.present? && @embargo_id >= 0

      @embargo_collection = EmbargoHandler.find_or_create_embargo(@embargo_id, @current_user)
    end

    def create_publication_tag
      authors = User.where(type: %w[Person Collaborator], id: @author_ids)
                    .includes(:affiliations)
                    .order(Arel.sql("position(users.id::text in '#{@author_ids}')"))
      # Get affiliations from both authors and current user
      affiliations = authors.map(&:current_affiliations)
      # Add current user's affiliations if they're not already included in authors
      unless @author_ids.include?(@current_user.id)
        affiliations << @current_user.current_affiliations
      end
      affiliations_output = {}
      rors = {}
      affiliations.flatten.each do |aff|
        affiliations_output[aff.id] = aff.output_full
        rors[aff.id] = aff.ror_id if aff.ror_id.present?
      end
      {
        published_by: @author_ids[0],
        author_ids: @author_ids,
        creators: authors.map do |author|
          {
            'givenName' => author.first_name,
            'familyName' => author.last_name,
            'name' => author.name,
            'ORCID' => author.orcid,
            'affiliationIds' => author.current_affiliations.map(&:id),
            'id' => author.id
          }
        end,
        contributors: {
          'givenName' => @current_user.first_name,
          'familyName' => @current_user.last_name,
          'name' => @current_user.name,
          'ORCID' => @current_user.orcid,
          'affiliations' => @current_user.current_affiliations.map(&:output_full),
          'affiliationIds' => @current_user.current_affiliations.map(&:id),
          'id' => @current_user.id
        },
        affiliations: affiliations_output,
        rors: rors,
        affiliation_ids: affiliations.map { |as| as.map(&:id) },
        queued_at: DateTime.now,
        license: @license,
        scheme_only: @scheme_only
      }
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end


    def prepare_reaction_data
      if @element.tag.taggable_data['previous_version']
        @new_root = Repo::VersionHandler.submit_new_reaction_version(@embargo_collection, @publication_tag, @author_ids, @current_user, @element)
      else
        @reaction_analysis_set = @element.analyses.where(id: @analysis_set_ids).order(:id)
        @new_root = duplicate_reaction
        @element.tag_as_published(@new_root, @reaction_analysis_set)
      end
      @new_root.create_publication_tag(@current_user, @author_ids, @license)
      @new_root.samples.each do |new_sample|
        unless new_sample.publication_tag.present?
          new_sample.create_publication_tag(@current_user, @author_ids, @license)
        end
      end
      @new_publication = Publication.find_by(element: @new_root)
      add_submission_history(@new_publication)
      @new_publication
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end

    def prepare_sample_data
      if @element.tag.taggable_data['previous_version']
        @new_root = Repo::VersionHandler.submit_new_sample_version(@embargo_collection, @publication_tag, @author_ids, @current_user, @element)
      else
        @new_root = duplicate_sample(@element, @analyses)
        @element.tag_as_published(@new_root, @analyses)
      end

      @new_root.create_publication_tag(@current_user, @author_ids, @license)
      @element.untag_reserved_suffix
      @new_publication = Publication.find_by(element: @new_root)
      add_submission_history(@new_publication)
      @new_publication
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end


    def add_submission_history(root)
      init_node = {
        state: 'submission',
        action: 'submission',
        timestamp: Time.now.strftime('%d-%m-%Y %H:%M:%S'),
        username: @current_user.name,
        user_id: @current_user.id,
        type: 'submit',
        comment: @init_comment || '',
      }
      review = root.review || {}
      history = review['history'] || []
      history << init_node

      current_node = {
        action: 'reviewing',
        type: 'reviewed',
        state: 'pending',
      }
      history << current_node
      review['history'] = history
      review['reviewers'] = @group_reviewers if @group_reviewers.present?
      root.update!(review: review)
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end

    def reviewer_collections
      c = @current_user.pending_collection
      User.reviewer_ids.each do |rev_id|
        SyncCollectionsUser.find_or_create_by(
          collection_id: c.id,
          user_id: rev_id,
          shared_by_id: c.user_id,
          permission_level: 3,
          sample_detail_level: 10,
          reaction_detail_level: 10,
          label: 'REVIEWING'
        )
      end
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end

    def duplicate_reaction
      new_reaction = @element.dup
      princhi_string, princhi_long_key, princhi_short_key, princhi_web_key = @element.products_rinchis

      new_reaction.collections << @current_user.pending_collection
      new_reaction.collections << Collection.element_to_review_collection
      new_reaction.collections << @embargo_collection unless @embargo_collection.nil?

      dir = File.join(Rails.root, 'public', 'images', 'reactions')
      rsf = @element.reaction_svg_file
      path = File.join(dir, rsf)
      new_rsf = "#{Time.now.to_i}-#{rsf}"
      dest = File.join(dir, new_rsf)

      new_reaction.save!
      new_reaction.copy_segments(segments: @element.segments, current_user_id: @user_id)
      Repo::SubmissionApis.duplicate_fundings(new_reaction, @element, @current_user.id)
      unless @literals.nil?
        lits = @literals&.select { |lit| lit['element_type'] == 'Reaction' && lit['element_id'] == @element.id }
        Repo::SubmissionApis.duplicate_literals(new_reaction, lits)
      end
      if File.exists? path
        FileUtils.cp(path, dest)
        new_reaction.update_columns(reaction_svg_file: new_rsf)
      end
      # new_reaction.save!
      et = new_reaction.tag
      data = et.taggable_data || {}
      # data[:products_rinchi] = {
      #   rinchi_string: princhi_string,
      #   rinchi_long_key: princhi_long_key,
      #   rinchi_short_key: princhi_short_key,
      #   rinchi_web_key:  princhi_web_key
      # }
      et.update!(taggable_data: data)

      if (d = @element.doi) && @scheme_only != true
        d.update!(doiable: new_reaction)
      else
        # NB: the reaction has still no sample, so it cannot get a proper rinchi needed for the doi
        # => use the one from original reaction
        d = Doi.create_for_element!(new_reaction, doi_key("reaction/#{@element.products_short_rinchikey_trimmed}"))
      end

      # create concept and concept doi
      if ENV['REPO_VERSIONING'] == 'true'
        c = Concept.create_for_doi!(d)

        pub = Publication.create!(
          state: Publication::STATE_PENDING,
          element: new_reaction,
          original_element: @element,
          published_by: @user_id,
          doi: d,
          concept: c,
          taggable_data: @publication_tag.merge(
            author_ids: @author_ids,
            original_analysis_ids: @analysis_set_ids,
            products_rinchi: {
              rinchi_string: princhi_string,
              rinchi_long_key: princhi_long_key,
              rinchi_short_key: princhi_short_key,
              rinchi_web_key: princhi_web_key
            }
          )
        )

        # update the concept with the taggable_data from the publication
        c.update_tag
      else
        pub = Publication.create!(
          state: Publication::STATE_PENDING,
          element: new_reaction,
          original_element: @element,
          published_by: @user_id,
          doi: d,
          taggable_data: @publication_tag.merge(
            author_ids: @author_ids,
            original_analysis_ids: @analysis_set_ids,
            products_rinchi: {
              rinchi_string: princhi_string,
              rinchi_long_key: princhi_long_key,
              rinchi_short_key: princhi_short_key,
              rinchi_web_key: princhi_web_key
            }
          )
        )
      end

      reaction_key = doi_key("reaction/#{@element.products_short_rinchikey_trimmed}")
      duplicate_analyses(new_reaction, @reaction_analysis_set, reaction_key)
      @element.reactions_samples.each  do |rs|
        new_rs = rs.dup
        sample = @current_user.samples.find_by(id: rs.sample_id)
        sample_analysis_set = sample.analyses.where(id: @analysis_set_ids).order(:id)
        new_sample = duplicate_sample(sample, sample_analysis_set, pub.id)
        sample.tag_as_published(new_sample, sample_analysis_set)
        new_rs.sample_id = new_sample
        new_rs.reaction_id = new_reaction.id
        new_rs.sample_id = new_sample.id
        new_rs.reaction_id = new_reaction.id
        new_rs.save!
      end

      new_reaction.update_svg_file!
      new_reaction.reload
      new_reaction.save!
      new_reaction.reload
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end

    def duplicate_sample(sample = @sample, analyses = @analyses, parent_publication_id = nil)
      new_sample = sample.dup
      Repo::SubmissionApis.strip_inventory_fields(new_sample)
      new_sample.reprocess_svg if new_sample.sample_svg_file.blank?
      new_sample.collections << @current_user.pending_collection
      new_sample.collections << Collection.element_to_review_collection
      new_sample.collections << @embargo_collection unless @embargo_collection.nil?
      new_sample.save!
      new_sample.copy_segments(segments: sample.segments, current_user_id: @current_user.id) if sample.segments
      duplicate_residues(new_sample, sample) if sample.residues
      duplicate_elemental_compositions(new_sample, sample) if sample.elemental_compositions
      Repo::SubmissionApis.duplicate_components(new_sample, sample)
      duplicate_user_labels(new_sample, sample, @current_user&.id)
      Repo::SubmissionApis.duplicate_fundings(new_sample, sample, @current_user.id)
      unless @literals.nil?
        lits = @literals&.select { |lit| lit['element_type'] == 'Sample' && lit['element_id'] == sample.id }
        Repo::SubmissionApis.duplicate_literals(new_sample, lits)
      end
      duplicate_analyses(new_sample, analyses, doi_key(new_sample.molecule.inchikey))
      has_analysis = new_sample.analyses.present?
      if (has_analysis = new_sample.analyses.present?)
        if (d = sample.doi) && @scheme_only != true
          d.update!(doiable: new_sample)
        else
          d = Doi.create_for_element!(new_sample, doi_key(new_sample.molecule.inchikey))
        end

        if ENV['REPO_VERSIONING'] == 'true'
          # create concept and concept doi
          c = Concept.create_for_doi!(d)

          pub = Publication.create!(
            state: Publication::STATE_PENDING,
            element: new_sample,
            original_element: sample,
            published_by: @current_user.id,
            doi: d,
            concept: c,
            parent_id: parent_publication_id,
            taggable_data: @publication_tag.merge(
              author_ids: @author_ids,
              user_labels: sample.tag.taggable_data['user_labels'],
              original_analysis_ids: analyses.pluck(:id),
              analysis_ids: new_sample.analyses.pluck(:id)
            )
          )

          # update the concept with the taggable_data from the publication
          c.update_tag
        else
          pub = Publication.create!(
            state: Publication::STATE_PENDING,
            element: new_sample,
            original_element: sample,
            published_by: @current_user.id,
            doi: d,
            parent_id: parent_publication_id,
            taggable_data: @publication_tag.merge(
              author_ids: @author_ids,
              user_labels: sample.tag.taggable_data['user_labels'],
              original_analysis_ids: analyses.pluck(:id),
              analysis_ids: new_sample.analyses.pluck(:id)
            )
          )
        end

      end
      new_sample.analyses.each do |ana|
        Publication.find_by(element: ana).update(parent: pub)
      end
      new_sample.update_tag!(analyses_tag: true)
      new_sample
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end

    def duplicate_residues(newSample, originalSample)
      originalSample&.residues&.each do |res|
        newRes = Residue.find_or_create_by(sample_id: newSample.id, residue_type: res.residue_type)
        newRes.update_columns(custom_info: res.custom_info)
      end
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end

    def duplicate_elemental_compositions(newSample, originalSample)
      originalSample&.elemental_compositions&.each do |ec|
        newComposition = ElementalComposition.find_or_create_by(sample_id: newSample.id, composition_type: ec.composition_type)
        newComposition.update_columns(data: ec.data, loading: ec.loading)
      end
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end

    def duplicate_user_labels(new_element, original_element, current_user_id)
      user_labels = original_element.tag&.taggable_data&.dig('user_labels')
      return if user_labels.nil?

      tag = new_element.tag
      taggable_data = tag.taggable_data || {}
      taggable_data['user_labels'] = user_labels
      tag.update!(taggable_data: taggable_data)

      if new_element.respond_to?(:publication) && pub = new_element.publication
        pub.update_user_labels(data['user_labels'], current_user_id) if pub.present?
      end
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end


    def duplicate_analyses(new_element, analyses_arr, ik = nil)
      unless new_element.container
        Container.create_root_container(containable: new_element)
        new_element.reload
      end
      analyses = Container.analyses_container(new_element.container.id).first
      parent_publication = new_element.publication
      analyses_arr&.each do |ana|
        new_ana = analyses.children.create(
          name: ana.name,
          container_type: ana.container_type,
          description: ana.description
        )
        new_ana.extended_metadata = ana.extended_metadata
        new_ana.save!

        # move reserved doi
        if (d = ana.doi) && @scheme_only != true
          d.update(doiable: new_ana)
        else
          d = Doi.create_for_analysis!(new_ana, ik)
        end
        # create concept and concept doi
        if ENV['REPO_VERSIONING'] == 'true'
          c = Concept.create_for_doi!(d)
          pub = Publication.create!(
            state: Publication::STATE_PENDING,
            element: new_ana,
            original_element: ana,
            published_by: @current_user.id,
            doi: d,
            concept: c,
            parent: new_element.publication,
            taggable_data: @publication_tag.merge(
              author_ids: @author_ids
            )
          )
          # update the concept with the taggable_data from the publication
          c.update_tag
        else
          pub = Publication.create!(
            state: Publication::STATE_PENDING,
            element: new_ana,
            original_element: ana,
            published_by: @current_user.id,
            doi: d,
            parent: new_element.publication,
            taggable_data: @publication_tag.merge(
              author_ids: @author_ids
            )
          )
        end


        # duplicate datasets and copy attachments
        ana.children.where(container_type: 'dataset').each do |ds|
          new_dataset = new_ana.children.create(container_type: 'dataset')
          new_dataset.name = ds.name
          new_dataset.extended_metadata = ds.extended_metadata
          new_dataset.save!
          new_dataset.copy_dataset(ds)
          clone_attachs = ds.attachments
          Usecases::Attachments::Copy.execute!(clone_attachs, new_dataset, @current_user.id) if clone_attachs.present?
        end
      end
    rescue StandardError => e
      log_exception(e, method: __method__)
      raise e
    end

    # def update_tag_doi(element)
    #   unless element.nil? || element&.doi.nil? || element&.tag.nil?
    #     mds = Repo::Datacite::Mds.new
    #     et = element.tag
    #     tag_data = (et.taggable_data && et.taggable_data['publication']) || {}
    #     tag_data['doi'] = "#{mds.doi_prefix}/#{element&.doi.suffix}"
    #     et.update!(
    #       taggable_data: (et.taggable_data || {}).merge(publication: tag_data)
    #     )
    #     if element&.class&.name == 'Reaction'
    #       element&.publication.children.each do |child|
    #         next unless child&.element&.class&.name == 'Sample'

    #         update_tag_doi(child.element)
    #       end
    #     end
    #   end
    # rescue StandardError => e
    #   log_exception(e, method: __method__)
    #   raise e
    # end

    # A scheme-only submission's DOIs are never registered. They are reserved under their own key
    # (Doi::SCHEME_ONLY_PREFIX), and the original keeps the DOI it had reserved, for a full
    # submission to use later.
    def doi_key(inchikey)
      @scheme_only == true ? Doi.scheme_only_key(inchikey) : inchikey
    end

    def scheme_only_handling
      return unless @type == 'Reaction' && @scheme_only == true

      @element.reactions_samples.select { |rs| rs.type == 'ReactionsProductSample' }.map do |p|
        py = @scheme_params[:scheme_yield].select { |o| o['id'] == p.sample_id }
        # p.equivalent = py[0]['_equivalent'] if py && !py.empty?
        p.scheme_yield = py[0]['_equivalent'] if py && !py.empty?
      end

      @element.reactions_samples.select{ |rs| rs.type != 'ReactionsProductSample' }.map do |p|
        p.equivalent = 0
      end
      @element.name = ''
      @element.purification = '{}'
      @element.dangerous_products = '{}'
      @element.description = { 'ops' => [{ 'insert' => '' }] } unless @scheme_params[:schemeDesc]
      @element.observation = { 'ops' => [{ 'insert' => '' }] }
      @element.tlc_solvents = ''
      @element.tlc_description = ''
      @element.rf_value = 0
      @element.rxno = nil
      @element.role = ''
      @element.temperature = @scheme_params[:temperature]
      @element.duration = "#{@scheme_params[:duration][:dispValue]} #{@scheme_params[:duration][:dispUnit]}" unless @scheme_params[:duration].nil?
    end

    def send_repo_tracker_job
      return unless @new_root && @new_root.persisted? && @user_id

      @new_root.reload
      if ExternalServicesConfig.repo_tracker_enabled?
        RepoTrackerService.new(@element, @new_root, @user_id, 'submitted').call
      end

    rescue StandardError => e
      log_exception(e, method: __method__)
    end

    def send_message_to_user
      is_scheme_ony = @scheme_only == true ? 'scheme-only ' : ''
      Message.create_msg_notification(
        channel_id: Channel.find_by(subject: Channel::SUBMITTING)&.id,
        message_from: @user_id,
        autoDismiss: 5,
        message_content: { 'data': "The submission [#{is_scheme_ony}#{@type}: #{@new_root.short_label}] has been generated from the original submission [#{@type}: #{@element.short_label}]" },
      )
    rescue StandardError => e
      log_exception(e, method: __method__)
    end

    # log_exception only reaches the admin account. The submitter was told at
    # submit time that a notification would follow on completion, so a failure
    # has to reach them as well, and the pending badge the API put on the
    # original element before queueing the job has to come off: the build
    # transaction cannot roll that one back, and left behind it makes a failed
    # element look like it is under review for good.
    #
    # Called from the rescue of #submitting, which re-raises afterwards, so
    # neither step may raise on its own account.
    def handle_failed_submission(exception)
      notify_user_of_failure(exception)
      clear_publish_pending
    end

    def notify_user_of_failure(exception)
      return if @user_id.blank?

      label = @element&.short_label || @id
      data =
        if exception.is_a?(DuplicateSubmissionError)
          "#{@type} [#{label}] was not submitted again: it already has a submission awaiting review."
        else
          "Your submission for #{@type} [#{label}] could not be completed, and nothing has been published. " \
            'The repository team has been notified. Please try again later.'
        end

      Message.create_msg_notification(
        channel_id: Channel.find_by(subject: Channel::SUBMITTING)&.id,
        message_from: @user_id,
        message_content: { data: data, level: 'error', autoDismiss: 10 },
      )
    rescue StandardError => e
      submit_logger.error("notify_user_of_failure: #{e.message}")
    end

    def still_in_review?
      self.class.in_review_publication(@type, @element).present?
    end

    def clear_publish_pending
      return if @element.nil?

      # A publication still in the review pipeline owns the badge — only the
      # publishing and decline flows may take it back. This also covers the
      # refused duplicate, whose badge belongs to the submission already pending.
      return if still_in_review?

      # tag_as_published wrote to this tag inside the transaction, so the cached
      # association still carries the values the rollback undid — writing those
      # back is exactly what must not happen here.
      @element.reload
      tag = @element.tag
      return unless tag&.taggable_data&.key?('publish_pending')

      tag.taggable_data.delete('publish_pending')
      tag.save!
    rescue StandardError => e
      submit_logger.error("clear_publish_pending: #{e.message}")
    end

    def logger(step, msg, options = {}, log_level = :debug)
      submit_logger.send(log_level, "step: [#{step}], message: [#{msg}]\n ")
      submit_logger.send(log_level, "options [#{options}]\n ") if options.present?
    end

    def log_exception(exception, options = {})
      submit_logger.error(self.class.name);
      submit_logger.error("options [#{options}] \n ")
      submit_logger.error(show_params);
      submit_logger.error("exception: #{exception.message}")
      submit_logger.error(Array(exception.backtrace).join("\n"))

      notify_admin_of_exception(exception)
    end

    # Every caller is a rescue block that re-raises afterwards, so this may not
    # raise on its own account — and it did. Called from inside the build
    # transaction, where the failure being logged has usually just aborted that
    # transaction, the queries below hit a connection PostgreSQL refuses every
    # command on until rollback: the resulting PG::InFailedSqlTransaction
    # replaced the exception it was called to log, so the job, Sentry and the
    # submitter all saw "current transaction is aborted" and the real cause was
    # left only in submission.log.
    #
    # The admin still hears about it: the rescue in #submitting logs a second
    # time, after the transaction has rolled back and the connection is usable.
    def notify_admin_of_exception(exception)
      # Without an admin account the message would be written with a nil author
      # and hit the NOT NULL on messages.created_by.
      admin_id = User.find_by(name_abbreviation: 'CHI')&.id
      return if admin_id.nil?

      Message.create_msg_notification(
        channel_id: Channel.find_by(subject: Channel::SUBMITTING)&.id,
        message_from: admin_id,
        autoDismiss: 5,
        message_content: { 'data': "Exception, User: [#{@user_id}], the original submission [#{@type}: #{@id}],  new submission [#{@new_root&.id}] #{@new_root&.short_label}] got error, #{exception.message}" },
      )
    rescue StandardError => e
      submit_logger.error("notify_admin_of_exception: #{e.message}")
    end

    def submit_logger
      @@submit_logger ||= Logger.new(Rails.root.join('log/submission.log'))
    end

  end
end