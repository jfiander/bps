# frozen_string_literal: true

# Stores a generated roster PDF as the current year's roster file, which the members' Roster page shows.
class PublishRoster
  RETRY_EXCEPTIONS = [Aws::S3::Errors::BadDigest, Aws::S3::Errors::XAmzContentSHA256Mismatch].freeze

  def self.filename(year = Time.zone.today.year) = "Birmingham_Power_Squadron_-_#{year}_Roster.pdf"

  def self.key(year = Time.zone.today.year) = "roster/#{filename(year)}"

  def initialize(pdf)
    @pdf = pdf
  end

  # Uploads from the file's path, so a retry sends the whole file again.
  def publish
    ExpRetry.for(exception: RETRY_EXCEPTIONS) do
      BPS::S3.new(:files).upload(file: @pdf, key:, content_type: 'application/pdf')
    end
    BPS::Invalidation.submit(:files, key)
  end

private

  def key = @key ||= self.class.key
end
