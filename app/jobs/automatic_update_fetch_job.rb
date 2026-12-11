# frozen_string_literal: true

require 'open3'
require 'rubygems/package'

# Fetches the eight member data TSVs from the USPS bastion, stores each one in the automatic updates bucket, and then
# queues the import (or its dry run) that reads them. Scheduled in config/sidekiq_scheduler.yml.
#
# The bastion's authorized_keys entry for this key forces bps/member_export.sh (unitedstatespowersquadrons/aws), which
# writes a tar of the TSVs to stdout. Every file is stored on every run, because the import refuses any file older than
# 23 hours.
class AutomaticUpdateFetchJob < ApplicationJob
  FILES = %w[member_info courses seminars training boc squad_jobs dist_jobs nat_jobs].map { "#{it}.tsv" }.freeze
  BASTION = 'jfiander@ssh.aws.usps.org'
  KEY_PATH = '~/.ssh/usps_member_export'
  TIMEOUT = '5m'

  class FetchError < StandardError; end

  queue_as :automatic_update
  sidekiq_options retry: 3

  # The AWS SDK logs a String body (up to 1,000 characters of member data per file), but an IO only by its class.
  def perform(dryrun: true)
    files.each { |key, body| bucket.object(key).put(body: StringIO.new(body)) }
    AutomaticUpdateJob.perform_later(nil, dryrun:, via: 'Scheduler')
  end

private

  def bucket = @bucket ||= BPS::S3.new(:automatic_updates)

  def files
    files = untar(export)
    missing = FILES - files.keys
    raise FetchError, "Missing from the member export: #{missing.join(', ')}" if missing.any?

    files.slice(*FILES)
  end

  def export
    stdout, stderr, status = Open3.capture3(*ssh_command, binmode: true)
    raise FetchError, "Member export failed (#{status}): #{stderr.strip}" unless status.success?

    stdout
  end

  # The forced command ignores any command the client sends, so none is sent.
  def ssh_command
    [
      'timeout', TIMEOUT, 'ssh', '-T', '-i', File.expand_path(KEY_PATH),
      '-o', 'BatchMode=yes', '-o', 'IdentitiesOnly=yes', '-o', 'StrictHostKeyChecking=yes', '-o', 'ConnectTimeout=30',
      BASTION
    ]
  end

  # The export names its entries ./<file>.tsv.
  def untar(tar)
    Gem::Package::TarReader.new(StringIO.new(tar)).to_h { [File.basename(it.full_name), it.read] }
  end
end
