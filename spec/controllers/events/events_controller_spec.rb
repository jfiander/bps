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
  end
end
