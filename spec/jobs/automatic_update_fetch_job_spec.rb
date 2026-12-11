# frozen_string_literal: true

require 'rails_helper'

RSpec.describe AutomaticUpdateFetchJob do
  let(:log) { StringIO.new }
  let(:client) { Aws::S3::Client.new(stub_responses: true, logger: Logger.new(log)) }
  let(:files) { described_class::FILES.index_with { "certno\t#{it}\n1234\tPRIVATE\n" } }
  let(:status) { instance_double(Process::Status, success?: true) }
  let(:key_path) { File.expand_path('~/.ssh/usps_member_export') }
  let(:stored) do
    put_requests = client.api_requests.select { it[:operation_name] == :put_object }
    put_requests.to_h { [it[:params][:key], it[:params][:body].string] }
  end

  before do
    allow(Aws::S3::Client).to receive(:new).and_return(client)
    allow(Open3).to receive(:capture3).and_return([tar(files), '', status])
    allow(AutomaticUpdateJob).to receive(:perform_later)
  end

  def tar(files)
    io = StringIO.new
    Gem::Package::TarWriter.new(io) do |writer|
      files.each { |name, body| writer.add_file_simple("./#{name}", 0o600, body.bytesize) { it.write(body) } }
    end
    io.string
  end

  it 'connects with its own key, without prompting or trusting a new host key', :aggregate_failures do
    expect(Open3).to receive(:capture3) do |*command, binmode:|
      expect(command).to include(key_path, 'BatchMode=yes', 'StrictHostKeyChecking=yes')
      expect(command.last).to eq('jfiander@ssh.aws.usps.org')
      expect(binmode).to be(true)
      [tar(files), '', status]
    end

    described_class.new.perform
  end

  it 'stores every file in the automatic updates bucket', :aggregate_failures do
    described_class.new.perform

    expect(stored).to eq(files)
    expect(client.api_requests.map { it[:params][:bucket] }.uniq).to eq(['bps-automatic-updates'])
  end

  it 'keeps the member data out of the AWS SDK log', :aggregate_failures do
    described_class.new.perform

    expect(log.string).to include('put_object')
    expect(log.string).not_to include('PRIVATE')
  end

  it 'queues the dry run by default' do
    expect(AutomaticUpdateJob).to receive(:perform_later).with(nil, dryrun: true, via: 'Scheduler')

    described_class.new.perform
  end

  it 'queues the import' do
    expect(AutomaticUpdateJob).to receive(:perform_later).with(nil, dryrun: false, via: 'Scheduler')

    described_class.new.perform(dryrun: false)
  end

  context 'when scheduled' do
    let(:schedule) { YAML.safe_load_file(Rails.root.join('config/sidekiq_scheduler.yml')) }
    let(:job) { described_class.new }

    { 'AutomaticUpdateDryrun' => true, 'AutomaticUpdateImport' => false }.each do |name, dryrun|
      it "performs #{name} with its keyword argument, after the round trip through Sidekiq" do
        entry = schedule.fetch(name)
        data = SidekiqScheduler::Utils.initialize_active_job(
          entry['class'].constantize, entry['args'], entry['keyword_argument']
        ).serialize
        allow(described_class).to receive(:new).and_return(job)
        expect(job).to receive(:perform).with(dryrun:)

        ActiveJob::Base.execute(data)
      end
    end
  end

  context 'when the export fails' do
    let(:status) { instance_double(Process::Status, success?: false, to_s: 'pid 1 exit 1') }

    before { allow(Open3).to receive(:capture3).and_return(['', "ERROR 2003 (HY000): Can't connect\n", status]) }

    it 'raises with its output, and stores and queues nothing', :aggregate_failures do
      expect(AutomaticUpdateJob).not_to receive(:perform_later)

      expect { described_class.new.perform }.to raise_error(
        described_class::FetchError, "Member export failed (pid 1 exit 1): ERROR 2003 (HY000): Can't connect"
      )
      expect(stored).to be_empty
    end
  end

  context 'when a file is missing from the export' do
    before { allow(Open3).to receive(:capture3).and_return([tar(files.except('boc.tsv')), '', status]) }

    it 'raises, and stores and queues nothing', :aggregate_failures do
      expect(AutomaticUpdateJob).not_to receive(:perform_later)

      expect { described_class.new.perform }.to raise_error(
        described_class::FetchError, 'Missing from the member export: boc.tsv'
      )
      expect(stored).to be_empty
    end
  end
end
