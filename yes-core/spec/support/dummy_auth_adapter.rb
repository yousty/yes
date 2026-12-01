# frozen_string_literal: true

# Simple auth adapter for testing. Does not verify JWT tokens —
# just extracts the bearer token and returns it as identity_id.
# For JWT-based testing, see yes-command-api/spec/support/dummy_auth_adapter.rb
class DummyAuthAdapter
  AuthError = Class.new(Yes::Core::AuthenticationError)
  VerifiedToken = Struct.new(:token, keyword_init: true)

  # @param request [ActionDispatch::Request]
  # @raise [AuthError] if no valid token is present
  # @return [Hash] auth data with identity_id and host
  def authenticate(request)
    token = extract_token(request)
    raise AuthError, 'Authentication token missing' unless token

    { identity_id: token, host: request.host }
  end

  def verify_token(token)
    VerifiedToken.new(token: [{ 'identity_id' => token }])
  end

  def error_classes
    [AuthError]
  end

  private

  def extract_token(request)
    header = request.headers['Authorization']
    return nil unless header&.start_with?('Bearer ')

    header.delete_prefix('Bearer ')
  end
end
