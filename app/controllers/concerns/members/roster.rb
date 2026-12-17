# frozen_string_literal: true

module Members
  module Roster
    def roster
      return redirect_to(root_path) unless roster_filename

      respond_to do |format|
        format.html
        format.pdf do
          roster_file = BPS::S3.new(:files).download("roster/#{roster_filename}")
          send_data(roster_file, filename: roster_filename.dup.tr('_', ' '), disposition: :inline)
        end
      end
    end

    def update_roster; end

    def upload_roster
      BPS::S3.new(:files).upload(
        file: roster_params[:roster],
        key: "roster/#{roster_filename}",
        content_type: 'application/pdf'
      )
      BPS::Invalidation.submit(:files, "roster/#{roster_filename}")

      flash[:success] = 'Roster file succesfully updated!'
      flash[:notice] = 'There may be a delay in the live file changing.'
      redirect_to root_path
    end

    def roster_gen
      respond_to do |format|
        format.pdf { generate_and_send_roster }
        format.html { redirect_to roster_gen_path(format: :pdf) }
      end
    end

  private

    def reject_invalid_file
      return if roster_params[:roster].blank?
      return unless roster_params[:roster].content_type == 'application/pdf'

      flash[:alert] = 'You must upload a valid file.'
      redirect_to update_roster_path
    end

    # Returns the most recent already-existing roster filename, looking
    # back up to three years; nil if none of those years has an upload.
    def roster_filename
      return @roster_filename if @roster_filename

      current_year = Time.zone.today.strftime('%Y').to_i
      current_year.downto(current_year - 3).each do |year|
        return @roster_filename = PublishRoster.filename(year) if BPS::S3.new(:files).has?(PublishRoster.key(year))
      end

      nil
    end

    def roster_params
      params.permit(:roster, :orientation, :include_blank)
    end

    def roster_orientation
      if roster_params[:orientation].in?(%w[portrait landscape detailed])
        roster_params[:orientation]
      else
        'portrait'
      end
    end

    def generate_and_send_roster
      pdf = BPS::PDF::Roster.send(
        roster_orientation, include_blank: roster_params[:include_blank].present?
      )

      send_file(pdf, disposition: :inline, filename: PublishRoster.filename)

      PublishRoster.new(pdf).publish
    end
  end
end
