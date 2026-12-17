# frozen_string_literal: true

require 'rails_helper'

RSpec.describe RosterGenerateJob do
  let(:pdf) { instance_double(File) }
  let(:publisher) { instance_double(PublishRoster, publish: nil) }

  before do
    allow(BPS::PDF::Roster).to receive(:detailed).and_return(pdf)
    allow(PublishRoster).to receive(:new).with(pdf).and_return(publisher)
  end

  it 'publishes the detailed roster' do
    expect(publisher).to receive(:publish)

    described_class.new.perform
  end

  it 'runs from its schedule entry, after the round trip through Sidekiq' do
    entry = YAML.safe_load_file(Rails.root.join('config/sidekiq_scheduler.yml')).fetch(described_class.name)
    data = SidekiqScheduler::Utils.initialize_active_job(described_class, Array(entry['args'])).serialize
    expect(publisher).to receive(:publish)

    ActiveJob::Base.execute(data)
  end
end
