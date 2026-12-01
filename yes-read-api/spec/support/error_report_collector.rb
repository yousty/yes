# frozen_string_literal: true

# Rails.error subscriber that records every report, for asserting on what reaches error reporters.
class ErrorReportCollector
  Report = Struct.new(:error, :handled, :severity, :context, :source)

  # @return [Array<Report>] the reports received so far
  def reports
    @reports ||= []
  end

  # Called by Rails.error (the ActiveSupport::ErrorReporter subscriber interface).
  def report(error, handled:, severity:, context:, source: nil)
    reports << Report.new(error, handled, severity, context, source)
  end
end
