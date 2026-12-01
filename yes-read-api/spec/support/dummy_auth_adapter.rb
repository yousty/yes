# frozen_string_literal: true

# JWT-based auth adapter for testing read API request specs.
class DummyAuthAdapter
  AuthError = Class.new(Yes::Core::AuthenticationError)
  VerifiedToken = Struct.new(:token, keyword_init: true)
  # Deliberately not an AuthenticationError, like the error classes of real token verifiers.
  TokenExpiredError = Class.new(StandardError)

  # @param request [ActionDispatch::Request]
  # @raise [AuthError] if no valid token is present
  # @raise [TokenExpiredError] if the token has expired
  # @return [Hash] auth data with identity_id and host
  def authenticate(request)
    token = extract_token(request)
    raise AuthError, 'Authentication token missing' unless token

    decoded = decode_token(token)
    raise AuthError, 'Invalid authentication token' unless decoded

    decoded.slice(:identity_id, :host).compact
  end

  def verify_token(token)
    decoded = decode_token(token)
    VerifiedToken.new(token: [decoded&.stringify_keys || {}])
  end

  def error_classes
    [AuthError, TokenExpiredError]
  end

  private

  def extract_token(request)
    header = request.headers['Authorization']
    return nil unless header&.start_with?('Bearer ')

    header.delete_prefix('Bearer ')
  end

  def decode_token(token)
    public_key = RbNaCl::Signatures::Ed25519::VerifyKey.new(
      [ENV.fetch('JWT_TOKEN_AUTH_PUBLIC_KEY')].pack('H*')
    )
    decoded = JWT.decode(token, public_key, true, algorithm: 'ED25519')
    decoded.first.deep_symbolize_keys
  rescue JWT::ExpiredSignature
    raise TokenExpiredError, 'Token expired'
  rescue JWT::DecodeError, RbNaCl::CryptoError
    nil
  end
end
