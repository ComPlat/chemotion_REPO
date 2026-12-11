# frozen_string_literal: true

require 'rails_helper'

describe TemplateCommentMailer do
  let(:sender) { create(:person) }
  let(:template) { create(:element_klass, identifier: 'tpl-123', version: '1.2') }

  it 'treats a blank version as the current one in the subject and the link' do
    mail = described_class.user_comment(sender, template, 'element', 'Hi', { to: 'a@example.org' }, version: '')

    expect(mail.subject).to include('v1.2')
    expect(mail.text_part.body.decoded).to include('genericHub?id=tpl-123&type=element')
  end
end
