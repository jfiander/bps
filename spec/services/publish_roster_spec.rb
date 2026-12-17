# frozen_string_literal: true

require 'rails_helper'

RSpec.describe PublishRoster do
  include ActiveSupport::Testing::TimeHelpers

  let(:client) { Aws::S3::Client.new(stub_responses: true) }
  let(:pdf) { Rails.root.join('spec/Blank.pdf').open }
  let(:key) { 'roster/Birmingham_Power_Squadron_-_2026_Roster.pdf' }
  let(:bodies) { [] }
  let(:record_body) do
    lambda do |context|
      bodies << context.params[:body].read
      {}
    end
  end
  let(:uploads) do
    put_requests = client.api_requests.select { it[:operation_name] == :put_object }
    put_requests.map { it[:params].slice(:bucket, :key, :content_type) }
  end

  around { |example| travel_to(Date.new(2026, 12, 16)) { example.run } }

  before do
    allow(Aws::S3::Client).to receive(:new).and_return(client)
    allow(BPS::Invalidation).to receive(:submit)
  end

  after { pdf.close }

  it 'names the roster file for a year', :aggregate_failures do
    expect(described_class.filename(2024)).to eq('Birmingham_Power_Squadron_-_2024_Roster.pdf')
    expect(described_class.key).to eq(key)
  end

  it "uploads the PDF as this year's roster, and invalidates its cached copy", :aggregate_failures do
    client.stub_responses(:put_object, record_body)
    expect(BPS::Invalidation).to receive(:submit).with(:files, key)

    described_class.new(pdf).publish

    expect(uploads).to eq([{ bucket: BPS::S3.new(:files).full_bucket, key:, content_type: 'application/pdf' }])
    expect(bodies).to eq([File.binread(pdf.path)])
  end

  context 'when S3 rejects the first upload' do
    before do
      allow(ExpRetry).to(receive(:new).and_wrap_original { |original, **options| original.call(**options, wait: 0) })
      client.stub_responses(:put_object, 'BadDigest', record_body)
    end

    it 'uploads the whole file again', :aggregate_failures do
      described_class.new(pdf).publish

      expect(uploads.size).to eq(2)
      expect(bodies).to eq([File.binread(pdf.path)])
    end
  end
end
