# frozen_string_literal: true

require 'rails_helper'

RSpec.describe MembersController do
  include ActiveSupport::Testing::TimeHelpers

  describe 'GET roster' do
    let(:client) { Aws::S3::Client.new(stub_responses: true) }
    let(:uploaded) { [] }
    let(:requested_keys) do
      client.api_requests.select { it[:operation_name] == :get_object }.map { it[:params][:key] }
    end

    around { |example| travel_to(Date.new(2026, 12, 16)) { example.run } }

    before do
      sign_in(create(:user))
      allow(Aws::S3::Client).to receive(:new).and_return(client)
      client.stub_responses(:head_object, lambda do |context|
        if context.params[:key].in?(uploaded.map { "roster/Birmingham_Power_Squadron_-_#{it}_Roster.pdf" })
          {}
        else
          { status_code: 404, headers: {}, body: '' }
        end
      end)
    end

    context 'when the newest roster is from an earlier year' do
      let(:uploaded) { [2023, 2024] }

      render_views

      it 'frames the newest roster', :aggregate_failures do
        get :roster

        expect(response).to have_http_status(:ok)
        expect(response.body).to match(
          %r{<iframe id="roster" src="https://files\.\w+\.bpsd9\.org/roster/Birmingham_Power_Squadron_-_2024_Roster\.pdf\?}
        )
      end

      it 'downloads the newest roster', :aggregate_failures do
        get :roster, format: :pdf

        expect(requested_keys).to eq(['roster/Birmingham_Power_Squadron_-_2024_Roster.pdf'])
        expect(response.headers['Content-Disposition']).to include('Birmingham Power Squadron - 2024 Roster.pdf')
      end
    end

    context 'when no roster has been uploaded in the last three years' do
      let(:uploaded) { [2022] }

      it 'redirects to the home page' do
        get :roster

        expect(response).to redirect_to(root_path)
      end
    end
  end
end
