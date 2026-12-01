# frozen_string_literal: true

module Yes
  module Core
    # Source reported to Rails.error for rescued authentication errors, so subscribers
    # (e.g. an error tracker) can filter all of them at once.
    AUTHENTICATION_ERROR_SOURCE = 'yes.authentication'

    # Raised when authentication fails in API controllers
    class AuthenticationError < Error; end
  end
end
