# frozen_string_literal: true

# Generates the detailed roster and publishes it as the current year's roster file, so the members' Roster page reflects
# the weekly member data import. Scheduled in config/sidekiq_scheduler.yml, an hour after that import.
class RosterGenerateJob < ApplicationJob
  def perform = PublishRoster.new(BPS::PDF::Roster.detailed).publish
end
