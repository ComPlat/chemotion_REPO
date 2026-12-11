# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ApplicationController, type: :controller do
  controller do
    def index
      render plain: 'ok'
    end
  end

  let(:user) { create(:person) }

  # sign__in, not sign_in: LoginMacros takes the latter for the Capybara feature specs.
  before { sign__in(user) }

  describe 'no-store headers' do
    it 'keeps a rendered page out of the browser cache' do
      get :index

      expect(response.headers['Cache-Control']).to include('no-store')
      expect(response.headers['Pragma']).to eq('no-cache')
      expect(response.headers['Expires']).to eq('0')
    end

    it 'leaves non-HTML responses cacheable' do
      get :index, format: :json

      expect(response.headers['Cache-Control'].to_s).not_to include('no-store')
      expect(response.headers['Pragma']).to be_nil
    end
  end
end
