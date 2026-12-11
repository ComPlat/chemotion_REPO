# frozen_string_literal: true

# Tells a user that a repository administrator (ENV REPO_ADMIN) added, changed or removed one of
# their affiliations through Chemotion::RepoAdminAPI.
#
# The affiliations arrive as text from `describe`, not as records: the mail is delivered later,
# and a removed user affiliation is soft-deleted by then, so it could not be loaded back.
class AffiliationChangeMailer < ApplicationMailer
  ACTIONS = %w[added updated removed].freeze
  # The repository team's list receives the user's reply. The mail itself goes out from the
  # ApplicationMailer sender (DEVISE_SENDER), the address the SMTP relay is set up for.
  REPOSITORY_EMAIL = 'chemotion-repository@lists.kit.edu'

  def changed_by_admin(user, admin, action, before: nil, after: nil)
    raise ArgumentError, "unknown action #{action}" unless ACTIONS.include?(action)

    @user = user
    @admin = admin
    @action = action
    @before = before
    @after = after
    @root_url = Rails.application.config.root_url

    mail(
      to: user.email,
      reply_to: REPOSITORY_EMAIL,
      subject: "Chemotion Repository: an administrator #{action} one of your affiliations",
    )
  end

  # Only people who can read it hear about the change. Collaborator accounts (authors added
  # through "My Collaboration") carry placeholder addresses, an address awaiting its
  # confirmation link may not be theirs (unless DEVISE_ALLOW_UNCONFIRMED is set, User confirms
  # every new person on creation), and an admin editing their own affiliations already knows.
  def self.notify?(user, admin)
    user.type == 'Person' && user.confirmed_at.present? && user.email.present? && user.id != admin.id
  end

  # One line per affiliation, e.g. "IBCS, KIT, Germany (2024-03 to present)".
  def self.describe(user_affiliation)
    [user_affiliation.affiliation&.output_full, period(user_affiliation.from, user_affiliation.to)].compact.join(' ')
  end

  def self.period(from, to)
    return if from.nil? && to.nil?

    "(#{from&.strftime('%Y-%m') || 'unknown'} to #{to&.strftime('%Y-%m') || 'present'})"
  end
  private_class_method :period
end
