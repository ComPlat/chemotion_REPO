# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::LabimotionTemplateCommentAPI do
  let(:sender) { create(:person) }
  let(:owner) { create(:person) }
  let!(:template) { create(:element_klass, created_by: owner.id, identifier: 'tpl-123', released_at: Time.current) }
  let(:url) { '/api/v1/labimotion_template_comment' }

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(sender) # rubocop:disable RSpec/AnyInstance
    stub_const('ENV', ENV.to_h.merge('LABIMOTION_ADMIN_EMAIL' => 'labimotion-admin@example.org'))
    # The sign-up mails of sender and owner are not part of what is tested.
    ActionMailer::Base.deliveries.clear
    described_class::SENT_COUNTS.clear
  end

  # The mail is enqueued; deliver it within the example so its content can be checked.
  around { |example| perform_enqueued_jobs { example.run } }

  context 'with a released template' do
    let(:mail) { ActionMailer::Base.deliveries.last }

    before { post url, params: { type: 'element', identifier: template.identifier, comment: 'Nice template' } }

    it 'mails the comment to LABIMOTION_ADMIN_EMAIL and the template owner' do
      expect(response).to have_http_status(:created)
      expect(mail.to).to eq(['labimotion-admin@example.org'])
      expect(mail.bcc).to eq([owner.email])
    end

    it 'keeps the owner address out of the headers the sender sees' do
      expect(mail.encoded).not_to include(owner.email)
    end

    it 'copies the sender and lets recipients reply to them' do
      expect(mail.cc).to eq([sender.email])
      expect(mail.reply_to).to eq([sender.email])
    end

    it 'includes the comment and the template label' do
      expect(mail.html_part.body.decoded).to include('Nice template', template.label)
    end
  end

  it 'renders commenter markup as text in the HTML mail' do
    post url, params: { type: 'element', identifier: template.identifier, comment: '<a href="https://evil.example">x</a>' }

    body = ActionMailer::Base.deliveries.last.html_part.body.decoded
    expect(body).not_to include('<a href="https://evil.example"')
    expect(body).to include('&lt;a href=')
  end

  it 'does not nest the comment paragraphs in another paragraph' do
    post url, params: { type: 'element', identifier: template.identifier, comment: "One\n\nTwo" }

    expect(ActionMailer::Base.deliveries.last.html_part.body.decoded).not_to include('<p><p>')
  end

  it 'keeps the comment verbatim in the text mail' do
    post url, params: { type: 'element', identifier: template.identifier, comment: "<b> & it's" }

    expect(ActionMailer::Base.deliveries.last.text_part.body.decoded).to include("<b> & it's")
  end

  it 'links to the template in the Hub under PUBLIC_URL' do
    allow(Rails.application.config).to receive(:root_url).and_return('https://repo.example.org/')
    post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

    expect(ActionMailer::Base.deliveries.last.text_part.body.decoded)
      .to include('https://repo.example.org/home/genericHub?id=tpl-123&type=element')
  end

  it 'escapes the identifier in the Hub link' do
    template.update_columns(identifier: 'a b&c') # rubocop:disable Rails/SkipsModelValidations
    post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

    expect(ActionMailer::Base.deliveries.last.text_part.body.decoded).to include('genericHub?id=a+b%26c&type=element')
  end

  it 'leaves the version out for a template released without one' do
    template.update_columns(version: nil) # rubocop:disable Rails/SkipsModelValidations
    post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

    mail = ActionMailer::Base.deliveries.last
    expect(mail.subject).to eq("Chemotion Repository: comment on element template [#{template.label}] " \
                               "from #{sender.name}")
    expect(mail.text_part.body.decoded).not_to include('Version:')
    expect(mail.html_part.body.decoded).not_to include('Version:')
  end

  context 'with an older released version' do
    before do
      template.update_columns(version: '1.2') # rubocop:disable Rails/SkipsModelValidations
      Labimotion::ElementKlassesRevision.create!(element_klass_id: template.id, uuid: SecureRandom.uuid,
                                                 version: '1.0', released_at: 1.day.ago,
                                                 properties_release: {})
    end

    it 'names that version and links to it in Find a Template' do
      allow(Rails.application.config).to receive(:root_url).and_return('https://repo.example.org/')
      post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi', version: '1.0' }

      mail = ActionMailer::Base.deliveries.last
      expect(response).to have_http_status(:created)
      expect(mail.subject).to include('v1.0')
      expect(mail.text_part.body.decoded).to include('Version: 1.0')
        .and include('https://repo.example.org/home/genericHub?id=tpl-123&kind=element&type=finder&version=1.0')
    end

    it 'takes the current version' do
      post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi', version: '1.2' }

      expect(response).to have_http_status(:created)
      expect(ActionMailer::Base.deliveries.last.text_part.body.decoded)
        .to include('genericHub?id=tpl-123&kind=element&type=finder&version=1.2')
    end

    it 'refuses a revision that was saved but not released' do
      Labimotion::ElementKlassesRevision.create!(element_klass_id: template.id, uuid: SecureRandom.uuid,
                                                 version: '1.1', released_at: nil, properties_release: {})
      post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi', version: '1.1' }

      expect(response).to have_http_status(:not_found)
    end

    it 'refuses a version that was never released' do
      post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi', version: '0.9' }

      expect(response).to have_http_status(:not_found)
      expect(ActionMailer::Base.deliveries).to be_empty
    end
  end

  {
    'segment' => [:segment_klass, Labimotion::SegmentKlassesRevision, :segment_klass_id, {}],
    'dataset' => [:dataset_klass, Labimotion::DatasetKlassesRevision, :dataset_klass_id,
                  { ols_term_id: 'CHMO:0000593' }],
  }.each do |type, (factory, rev_model, foreign_key, attrs)|
    it "takes an older released #{type} version" do
      klass = create(factory, created_by: owner.id, identifier: "#{type}-1", version: '2.0', is_active: true,
                              released_at: Time.current, **attrs)
      rev_model.create!(foreign_key => klass.id, uuid: SecureRandom.uuid, version: '1.0', released_at: 1.day.ago,
                        properties_release: {})
      post url, params: { type: type, identifier: klass.identifier, comment: 'Hi', version: '1.0' }

      expect(response).to have_http_status(:created)
      expect(ActionMailer::Base.deliveries.last.subject).to include('v1.0')
    end
  end

  it 'refuses an unreleased template' do
    template.update_columns(released_at: nil) # rubocop:disable Rails/SkipsModelValidations
    post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

    expect(response).to have_http_status(:not_found)
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  it 'refuses an inactive template' do
    template.update_columns(is_active: false) # rubocop:disable Rails/SkipsModelValidations
    post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

    expect(response).to have_http_status(:not_found)
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  it 'refuses a built-in element template' do
    template.update_columns(is_generic: false) # rubocop:disable Rails/SkipsModelValidations
    post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

    expect(response).to have_http_status(:not_found)
  end

  it 'finds a template by uuid' do
    post url, params: { type: 'element', identifier: template.uuid, comment: 'Hi' }

    expect(response).to have_http_status(:created)
  end

  it 'takes comments on segment templates' do
    segment = create(:segment_klass, created_by: owner.id, is_active: true, released_at: Time.current)
    post url, params: { type: 'segment', identifier: segment.uuid, comment: 'Hi' }

    expect(response).to have_http_status(:created)
    expect(ActionMailer::Base.deliveries.last.subject).to include('segment template')
  end

  it 'takes comments on dataset templates' do
    dataset = create(:dataset_klass, created_by: owner.id, ols_term_id: 'CHMO:0000593', is_active: true,
                                     released_at: Time.current)
    post url, params: { type: 'dataset', identifier: dataset.uuid, comment: 'Hi' }

    expect(response).to have_http_status(:created)
    expect(ActionMailer::Base.deliveries.last.subject).to include('dataset template')
  end

  it 'addresses the sender when no admin is configured' do
    stub_const('ENV', ENV.to_h.except('LABIMOTION_ADMIN_EMAIL'))
    post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

    mail = ActionMailer::Base.deliveries.last
    expect([mail.to, mail.cc, mail.bcc]).to eq([[sender.email], nil, [owner.email]])
  end

  it 'answers 422 when neither the admin nor the owner has an address' do
    stub_const('ENV', ENV.to_h.except('LABIMOTION_ADMIN_EMAIL'))
    template.update_columns(created_by: nil) # rubocop:disable Rails/SkipsModelValidations
    post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

    expect(response).to have_http_status(:unprocessable_entity)
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  it 'sends the owner a single copy when they are the admin' do
    stub_const('ENV', ENV.to_h.merge('LABIMOTION_ADMIN_EMAIL' => owner.email))
    post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

    mail = ActionMailer::Base.deliveries.last
    expect([mail.to, mail.bcc]).to eq([[owner.email], nil])
  end

  it 'sends the sender a single copy when they own the template' do
    template.update_columns(created_by: sender.id) # rubocop:disable Rails/SkipsModelValidations
    post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

    mail = ActionMailer::Base.deliveries.last
    expect([mail.to, mail.cc, mail.bcc]).to eq([['labimotion-admin@example.org'], [sender.email], nil])
  end

  it 'answers 422 when the sender owns the template and no admin is configured' do
    stub_const('ENV', ENV.to_h.except('LABIMOTION_ADMIN_EMAIL'))
    template.update_columns(created_by: sender.id) # rubocop:disable Rails/SkipsModelValidations
    post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

    expect(response).to have_http_status(:unprocessable_entity)
    expect(JSON.parse(response.body)['error']).to eq('You own this template and no LabIMotion admin is configured')
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  it 'refuses comments over the per-user limit' do
    stub_const("#{described_class}::COMMENT_LIMIT", 2)
    3.times { post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' } }

    expect(response).to have_http_status(:too_many_requests)
    expect(ActionMailer::Base.deliveries.size).to eq(2)
  end

  it 'does not count refused comments against the limit' do
    stub_const("#{described_class}::COMMENT_LIMIT", 1)
    post url, params: { type: 'element', identifier: 'unknown', comment: 'Hi' }
    post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

    expect(response).to have_http_status(:created)
  end

  it 'answers 401 without a session' do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(nil) # rubocop:disable RSpec/AnyInstance
    post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

    expect(response).to have_http_status(:unauthorized)
  end

  context 'with an anonymous reviewer' do
    let(:sender) { create(:anonymous) }

    it 'refuses the comment' do
      post url, params: { type: 'element', identifier: template.identifier, comment: 'Hi' }

      expect(response).to have_http_status(:forbidden)
      expect(ActionMailer::Base.deliveries).to be_empty
    end
  end

  it 'refuses a blank comment' do
    post url, params: { type: 'element', identifier: template.identifier, comment: '' }

    expect(response).to have_http_status(:bad_request)
  end

  it 'refuses a comment over the length limit' do
    post url, params: { type: 'element', identifier: template.identifier, comment: 'a' * 5001 }

    expect(response).to have_http_status(:bad_request)
    expect(JSON.parse(response.body)['error']).to eq('comment must be at most 5000 characters')
    expect(ActionMailer::Base.deliveries).to be_empty
  end
end
