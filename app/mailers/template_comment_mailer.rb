# frozen_string_literal: true

# Mails a user's comment on a released LabIMotion template (Template Hub
# "Leave a comment") to the LabIMotion admin (LABIMOTION_ADMIN_EMAIL) and the template owner.
class TemplateCommentMailer < ApplicationMailer
  # A `version` (an older release, from Find a Template) links to that release;
  # without one the comment is on the current version.
  def user_comment(sender, template, type, comment, recipients, version: nil) # rubocop:disable Metrics/ParameterLists
    @sender = sender
    @template = template
    @type = type
    @comment = comment
    version = version.presence
    @version = (version || template.version).presence
    @hub_url = hub_url(type, template, version)

    # Without an admin the sender is the visible addressee, so the mail never lacks a To: header.
    mail(
      to: recipients[:to] || sender.email,
      cc: (sender.email if recipients[:to]),
      bcc: recipients[:bcc],
      reply_to: sender.email,
      subject: "Chemotion Repository: comment on #{type} template [#{template.label}]" \
               "#{" v#{@version}" if @version} from #{sender.name}",
    )
  end

  # LABIMOTION_ADMIN_EMAIL as `to:` and the template creator as `bcc:`, so the
  # sender's copy does not reveal the owner's address; either may be absent.
  # An owner who is the admin or the sender is not added again as `bcc:`.
  def self.recipients(template, sender)
    admin = ENV.fetch('LABIMOTION_ADMIN_EMAIL', nil).presence
    owner = User.find_by(id: template.created_by)&.email
    { to: admin, bcc: (owner unless [admin, sender.email].include?(owner)) }.compact
  end

  private

  # Rooted at PUBLIC_URL (config.root_url), the documented base of links in mails.
  def hub_url(type, template, version)
    root = Rails.application.config.root_url.chomp('/')
    id = template.identifier || template.uuid
    query = version ? { type: 'finder', kind: type, id: id, version: version } : { type: type, id: id }
    "#{root}/home/genericHub?#{query.to_query}"
  end
end
