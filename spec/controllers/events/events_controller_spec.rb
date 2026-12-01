# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Events::EventsController do
  let(:event_type) { 'event' }

  it 'renders the schedule view' do
    get :schedule

    expect(response).to render_template('event/schedule')
  end

  context 'with an event editor signed in' do
    let(:user) { create(:user) }

    before do
      admin = create(:role, name: 'admin')
      create(:role, name: 'event', parent: admin)
      user.permit!(:event)
      sign_in(user)
    end

    it 'renders the registrations view' do
      get :registrations

      expect(response).to render_template('event/registrations')
    end

    describe 'grouping additional registrations under their main registration' do
      let(:event) { create(:event, event_type: create(:event_type, event_category: 'meeting')) }
      let!(:first) { create(:registration, event:, email: 'first@example.com') }
      let!(:second) { create(:registration, event:, email: 'second@example.com') }
      let!(:additional) { first.additional_registrations.create!(event:, email: 'additional@example.com') }

      it 'groups them on the schedule' do
        get :schedule

        expect(assigns(:registered_users)[event.id]).to eq([first, additional, second])
      end

      context 'with rendered views' do
        render_views

        it 'groups them on the registrations page', :aggregate_failures do
          get :registrations

          expect(response.body).to include('first@example.com, additional@example.com, second@example.com')
          expect(response.body.scan(/id="registration_(\d+)"/).flatten.map(&:to_i)).to eq(
            [first, additional, second].map(&:id)
          )
        end
      end
    end
  end
end
