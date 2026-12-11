# frozen_string_literal: true

module Chemotion
  # Template Hub "Leave a comment": a logged-in user mails a comment about a
  # released LabIMotion template to LABIMOTION_ADMIN_EMAIL and the template owner.
  class LabimotionTemplateCommentAPI < Grape::API
    KLASS_BY_TYPE = {
      'element' => Labimotion::ElementKlass,
      'segment' => Labimotion::SegmentKlass,
      'dataset' => Labimotion::DatasetKlass,
    }.freeze
    # type => [revision model, foreign key to the klass], for comments on older releases.
    REVISION_BY_TYPE = Labimotion::LabimotionTemplateBrowseAPI::REVISION_BY_TYPE
    COMMENT_MAX_LENGTH = 5000
    # Comments one user may send per window, counted per Puma worker in memory
    # (Rails.cache is :null_store in development and the file store in production;
    # see config/initializers/rack_attack.rb).
    COMMENT_LIMIT = 10
    COMMENT_PERIOD = 1.hour
    SENT_COUNTS = ActiveSupport::Cache::MemoryStore.new(size: 1.megabyte)

    helpers do
      def comment_count_key
        "#{current_user.id}:#{Time.current.to_i / COMMENT_PERIOD.to_i}"
      end

      def comment_limit_reached?
        SENT_COUNTS.read(comment_count_key).to_i >= COMMENT_LIMIT
      end

      def count_comment
        SENT_COUNTS.write(comment_count_key, SENT_COUNTS.read(comment_count_key).to_i + 1, expires_in: COMMENT_PERIOD)
      end

      # The current version, or one of the template's released revisions: the versions
      # Find a Template offers (gem LabimotionTemplateBrowseAPI#released_versions).
      def released_version?(template, type, version)
        return true if version == template.version

        rev_model, foreign_key = REVISION_BY_TYPE[type]
        rev_model.where(foreign_key => template.id, version: version).where.not(released_at: nil).exists?
      end
    end

    namespace :labimotion_template_comment do
      desc 'Send a comment about a released template to the LabIMotion admin and the template owner'
      params do
        requires :type, type: String, values: KLASS_BY_TYPE.keys
        requires :identifier, type: String, desc: 'Template identifier or uuid'
        requires :comment, type: String, allow_blank: false,
                           values: {
                             value: ->(v) { v.length <= COMMENT_MAX_LENGTH },
                             message: "must be at most #{COMMENT_MAX_LENGTH} characters",
                           }
        optional :version, type: String, desc: 'Released version commented on; defaults to the current one'
      end
      post do
        error!('403 Forbidden', 403) if current_user.type == 'Anonymous'
        error!('Too many comments, please try again later', 429) if comment_limit_reached?

        # The templates the Hub lists (labimotion_hub list): active, released, generic elements.
        scope = KLASS_BY_TYPE[params[:type]].where(is_active: true).where.not(released_at: nil)
        scope = scope.where(is_generic: true) if params[:type] == 'element'
        template = scope.find_by(identifier: params[:identifier]) || scope.find_by(uuid: params[:identifier])
        error!('404 Template not found', 404) unless template
        version = params[:version].presence
        error!('404 Version not found', 404) if version && !released_version?(template, params[:type], version)
        recipients = TemplateCommentMailer.recipients(template, current_user)
        if recipients.empty?
          own = template.created_by == current_user.id
          error!(own ? 'You own this template and no LabIMotion admin is configured' : 'No recipient configured', 422)
        end

        TemplateCommentMailer.user_comment(current_user, template, params[:type], params[:comment], recipients,
                                           version: version)
                             .deliver_later
        count_comment
        { sent: true }
      end
    end
  end
end
