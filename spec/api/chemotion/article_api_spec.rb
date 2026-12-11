# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::ArticleAPI do
  let!(:user) { create(:person) }
  let(:warden_authentication_instance) { instance_double(WardenAuthentication) }
  let(:image) { fixture_file_upload(Rails.root.join('spec/fixtures/upload.jpg'), 'image/jpeg') }

  # is_article_editor / is_howto_editor are not columns: they match the user id
  # against the NEWSROOM_EDITOR / HOWTO_EDITOR environment variables.
  def grant(newsroom: false, howto: false)
    stub_const('ENV', ENV.to_hash.merge(
                        'NEWSROOM_EDITOR' => newsroom ? user.id.to_s : '',
                        'HOWTO_EDITOR' => howto ? user.id.to_s : '',
                      ))
  end

  before do
    allow(WardenAuthentication).to receive(:new).and_return(warden_authentication_instance)
    allow(warden_authentication_instance).to receive(:current_user).and_return(user)
  end

  describe 'POST /api/v1/articles/editor_image' do
    # Regression: a namespace-level `before` filter guarding the howto endpoints
    # also applied to every endpoint declared after it, so a newsroom editor was
    # rejected here unless they were a howto editor too.
    context 'when the user is a newsroom editor but not a howto editor' do
      before { grant(newsroom: true) }

      it 'accepts a newsroom upload' do
        post '/api/v1/articles/editor_image', params: { file: [image], editor_type: 'newsroom' }

        expect(response).to have_http_status(:created)
      end

      it 'rejects a howto upload' do
        post '/api/v1/articles/editor_image', params: { file: [image], editor_type: 'howto' }

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when the user is a howto editor but not a newsroom editor' do
      before { grant(howto: true) }

      it 'rejects a newsroom upload' do
        post '/api/v1/articles/editor_image', params: { file: [image], editor_type: 'newsroom' }

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when the user holds neither role' do
      before { grant }

      it 'rejects the upload' do
        post '/api/v1/articles/editor_image', params: { file: [image], editor_type: 'newsroom' }

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when editor_type is not a known editor' do
      before { grant(newsroom: true) }

      it 'rejects the value instead of building a path from it' do
        post '/api/v1/articles/editor_image', params: { file: [image], editor_type: '../../config' }

        expect(response).to have_http_status(:bad_request)
      end
    end
  end

  describe 'DELETE /api/v1/articles/:key' do
    # Same regression: deleting a news article required the howto role.
    context 'when the user is a newsroom editor but not a howto editor' do
      before { grant(newsroom: true) }

      it 'does not reject the request as unauthorized' do
        delete '/api/v1/articles/does-not-exist'

        expect(response).not_to have_http_status(:unauthorized)
      end
    end

    context 'when the user is a howto editor but not a newsroom editor' do
      before { grant(howto: true) }

      it 'rejects the request' do
        delete '/api/v1/articles/does-not-exist'

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end
end
