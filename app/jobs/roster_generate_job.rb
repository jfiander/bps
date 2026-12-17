# frozen_string_literal: true

# Generates the detailed roster and publishes it as the current year's roster file, so the members' Roster page has one
# for each new year. Scheduled in config/sidekiq_scheduler.yml.
class RosterGenerateJob < ApplicationJob
  def perform = PublishRoster.new(BPS::PDF::Roster.detailed).publish
end
