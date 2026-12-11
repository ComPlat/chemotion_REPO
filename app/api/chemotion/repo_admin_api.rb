# frozen_string_literal: true

module Chemotion
  # Lets the repository administrators named in ENV['REPO_ADMIN'] (comma-separated user ids)
  # maintain other accounts' affiliations. The endpoints mirror the user's own /affiliations
  # endpoints (Chemotion::AffiliationAPI), scoped to the user named in the path.
  class RepoAdminAPI < Grape::API
    # The accounts whose affiliations end up on publications: registered people, and the
    # author-only accounts created through "My Collaboration".
    MANAGED_USER_TYPES = %w[Person Collaborator].freeze
    USER_SEARCH_LIMIT = 20
    # users.id is a 32-bit serial: a longer number in the search box can only match as text.
    MAX_USER_ID = 2_147_483_647

    helpers AffiliationHelpers

    helpers do
      params :affiliation_fields do
        requires :organization, type: String, allow_blank: false, desc: 'organization'
        optional :country, type: String, desc: 'country'
        optional :department, type: String, desc: 'department'
        optional :group, type: String, desc: 'working group'
        optional :from, type: String, desc: 'first month, YYYY-MM'
        optional :to, type: String, desc: 'last month, YYYY-MM; blank for a current affiliation'
      end

      # Every change is quiet unless the admin asks for the user to be emailed.
      params :notification do
        optional :quiet, type: Boolean, default: true, desc: 'do not email the user about the change'
      end

      def managed_user
        @managed_user ||= User.where(type: MANAGED_USER_TYPES).find_by(id: params[:user_id]) ||
                          error!('404 User Not Found', 404)
      end

      def managed_user_affiliation
        managed_user.user_affiliations.find_by(id: params[:id]) || error!('404 Affiliation Not Found', 404)
      end

      def parse_month(value, end_of_month: false)
        return nil if value.blank?

        date = Date.strptime(value, '%Y-%m')
        end_of_month ? date.end_of_month : date
      rescue ArgumentError
        error!("400 Invalid date '#{value}', expected YYYY-MM", 400)
      end

      # Unlike the user's own endpoint, a blank date is stored as nil rather than ignored, so
      # clearing "to" makes an ended affiliation current again.
      def affiliation_period
        from = parse_month(params[:from])
        to = parse_month(params[:to], end_of_month: true)
        error!('400 "to" must not be before "from"', 400) if from && to && to < from

        { from: from, to: to }
      end

      # Affiliation rows are shared between users and quoted in publications, so they are never
      # edited in place: the user is pointed at a matching row, created when there is none.
      # A blank field matches NULL or '' (existing rows hold either) but never a value, so that
      # "KIT" alone does not pick up "KIT, IBCS". The user's current row wins over an equal one,
      # so a change of dates alone keeps it.
      def resolve_affiliation(current_id = nil)
        typed = %i[organization country department group].index_with { |key| params[key].presence }
        attributes = typed.merge(ror_attributes(typed))
        matches = Affiliation.where(attributes.transform_values { |value| value.nil? ? [nil, ''] : value })

        (current_id && matches.find_by(id: current_id)) || matches.order(:id).first ||
          Affiliation.create!(attributes.merge(original_organization: (typed[:organization] if attributes[:ror_id])))
      end

      # As in AffiliationAPI: an organization found in ROR takes its ROR name, and the ROR country
      # wins. It then only matches rows carrying its ROR id.
      def ror_attributes(typed)
        ror = lookup_ror_data(typed[:organization], typed[:country])
        return {} if ror.blank? || ror[:ror_id].blank?

        { organization: ror[:name].presence || typed[:organization], country: ror[:country], ror_id: ror[:ror_id] }
          .compact
      end

      def user_affiliations_json(scope)
        scope.includes(:affiliation)
             .order(to: :desc, from: :desc, created_at: :desc)
             .as_json(methods: %i[country organization department group ror_id])
      end

      def user_search_scope(query)
        term = "%#{ActiveRecord::Base.sanitize_sql_like(query.strip.downcase)}%"
        scope = User.where(type: MANAGED_USER_TYPES)
        matches = scope.where(
          "LOWER(CONCAT_WS(' ', first_name, last_name)) LIKE :term " \
          'OR LOWER(name_abbreviation) LIKE :term OR LOWER(email) LIKE :term',
          term: term,
        )
        id = query.strip.to_i if query.strip.match?(/\A\d+\z/)
        if id && id <= MAX_USER_ID
          # The user with that id comes first, ahead of the emails and abbreviations that only contain the digits.
          matches = matches.or(scope.where(id: id)).order(Arel.sql(User.sanitize_sql_array(['users.id = ? DESC', id])))
        end
        matches.order(:last_name, :first_name).limit(USER_SEARCH_LIMIT)
      end

      # Mails only when the request is not quiet; see AffiliationChangeMailer.notify? for the users
      # who are never mailed.
      def notify_user(action, before: nil, after: nil)
        return if params[:quiet] || !AffiliationChangeMailer.notify?(managed_user, current_user)

        AffiliationChangeMailer.changed_by_admin(managed_user, current_user, action, before: before, after: after)
                               .deliver_later
      end

      # An update also names the values it replaced, which the link row no longer holds.
      def log_admin_change(action, user_affiliation)
        Rails.logger.info(
          "[RepoAdminAPI] user #{current_user.id} #{action} user_affiliation #{user_affiliation.id} " \
          "(user #{user_affiliation.user_id}, affiliation #{user_affiliation.affiliation_id}, " \
          "from #{user_affiliation.from || '-'}, to #{user_affiliation.to || '-'})" \
          "#{replaced_values(user_affiliation) if action == 'updated'}",
        )
      end

      def replaced_values(user_affiliation)
        changes = user_affiliation.saved_changes.slice('affiliation_id', 'from', 'to')
        return '; nothing changed' if changes.empty?

        "; was #{changes.map { |field, (old, _new)| "#{field.delete_suffix('_id')} #{old || '-'}" }.join(', ')}"
      end
    end

    namespace :repo_admin do
      before do
        error!('401 Unauthorized', 401) unless current_user.is_repo_admin
      end

      namespace :users do
        desc 'Find people and collaborators by name, name abbreviation, email or id'
        params do
          requires :query, type: String, allow_blank: false, desc: 'search term'
        end
        get do
          user_search_scope(params[:query]).map do |user|
            {
              id: user.id,
              name: user.name,
              name_abbreviation: user.name_abbreviation,
              email: user.email,
              type: user.type,
              current_affiliations: user.current_affiliations.map(&:output_full),
            }
          end
        end

        route_param :user_id, type: Integer do
          namespace :affiliations do
            desc "List a user's affiliations"
            get do
              user_affiliations_json(managed_user.user_affiliations)
            end

            desc 'Add an affiliation to a user'
            params do
              use :affiliation_fields, :notification
            end
            post do
              # The dates are checked first, so a rejected request leaves no new Affiliation row behind.
              period = affiliation_period
              user_affiliation = UserAffiliation.create!(user: managed_user, affiliation: resolve_affiliation, **period)
              log_admin_change('created', user_affiliation)
              notify_user('added', after: AffiliationChangeMailer.describe(user_affiliation))
              status 201
              user_affiliation.as_json(methods: %i[country organization department group ror_id])
            end

            route_param :id, type: Integer do
              desc "Change one of a user's affiliations"
              params do
                use :affiliation_fields, :notification
              end
              put do
                user_affiliation = managed_user_affiliation
                period = affiliation_period
                before = AffiliationChangeMailer.describe(user_affiliation)
                user_affiliation.update!(affiliation: resolve_affiliation(user_affiliation.affiliation_id), **period)
                log_admin_change('updated', user_affiliation)
                after = AffiliationChangeMailer.describe(user_affiliation)
                notify_user('updated', before: before, after: after) unless after == before
                user_affiliation.as_json(methods: %i[country organization department group ror_id])
              end

              desc 'Remove an affiliation from a user (the shared affiliation row is kept)'
              params do
                use :notification
              end
              delete do
                user_affiliation = managed_user_affiliation
                before = AffiliationChangeMailer.describe(user_affiliation)
                user_affiliation.destroy!
                log_admin_change('deleted', user_affiliation)
                notify_user('removed', before: before)
                body false
              end
            end
          end
        end
      end
    end
  end
end
