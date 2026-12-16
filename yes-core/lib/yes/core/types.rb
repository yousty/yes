# frozen_string_literal: true

require 'date'
require 'dry-types'

module Yes
  module Core
    # Type definitions for the Yes event sourcing framework.
    #
    # Provides generic types built on Dry::Types for use in commands, events,
    # and attribute definitions. Domain-specific types can be registered by
    # consuming applications via {.register}.
    #
    # @example Registering a custom type
    #   Yes::Core::Types.register(:team_role, Yes::Core::Types::String.enum('lead', 'member'))
    module Types
      include Dry.Types()

      # @!group Constants

      EMPTY_STRING = /\A\s*\z/

      # Version nibble is [1-8], not a hard-coded 4. pg_eventstore 3.0.0 moved event-id
      # generation off the database's gen_random_uuid() (always v4) to
      # SecureRandom.uuid_v7, and those ids reach us as causation_id / correlation_id.
      # A v4-only pattern makes TransactionDetails raise Dry::Struct::Error, which fails
      # the event handler and kills the subscription once its restarts run out.
      #
      # Still a real constraint, per RFC 9562: version 1-8 and variant nibble 8/9/a/b.
      UUID_REGEXP_BASE = /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}/
      UUID_REGEXP = /\A#{UUID_REGEXP_BASE}\z/i

      # Date and time, separated by a space or `T`, with optional seconds and fraction, and no zone.
      ZONELESS_DATE_TIME_REGEXP = /\A\d{4}-\d{1,2}-\d{1,2}[ T]([0-1][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9](\.\d+)?)?\z/i

      # The same with an optional zone: `Z` or an offset such as `+01:00`.
      DATE_TIME_REGEXP =
        /\A\d{4}-\d{1,2}-\d{1,2}[ T]([0-1][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9](\.\d+)?)?(Z|[+-][0-1][0-9]:?[0-5][0-9])?\z/i

      EMAIL_REGEXP = Regexp.union(::URI::MailTo::EMAIL_REGEXP, /^$/)

      URL_REGEXP = Regexp.new("^#{URI::DEFAULT_PARSER.make_regexp(%w[https])}").freeze

      # @!endgroup

      # @!group Generic Types

      UUID = Types::Strict::String.constrained(format: UUID_REGEXP)

      ORDERED_ARRAY_ASC = ->(value) { value == value.sort }

      UUIDS = Types::Array.of(UUID).constrained(case: ORDERED_ARRAY_ASC)

      # A date and time as a string. A value without a zone is UTC and gets a `Z` appended, so it reads the same
      # whatever `Time.zone` the application uses. A value with a zone is kept as given.
      ASSUME_UTC = lambda { |value|
        value.is_a?(::String) && value.match?(ZONELESS_DATE_TIME_REGEXP) ? "#{value}Z" : value
      }

      DATE_TIME = Types::Strict::String.constrained(format: DATE_TIME_REGEXP).constructor(ASSUME_UTC)

      START_BEFORE_END = ->(value) { ::DateTime.parse(value[:start]) < ::DateTime.parse(value[:end]) }
      PERIOD = Types::Hash.schema(start: DATE_TIME, end: DATE_TIME).constrained(case: START_BEFORE_END)

      EMAIL = Types::Strict::String.constrained(format: EMAIL_REGEXP)
      EMAILS = Types::Array.of(EMAIL).constrained(case: ORDERED_ARRAY_ASC)

      URL = Types::Strict::String.constrained(format: URL_REGEXP)
      OPTIONAL_URL = Types::Strict::String.constrained(format: Regexp.union(EMPTY_STRING, URL_REGEXP))

      FileName = Types::String.constructor { |str| str ? str.strip.chomp : str }

      DateValue = Types::String.constrained(format: /^\d{4}-\d{2}-\d{2}$/)

      YEAR_FORMAT = ->(value) { value.to_s =~ /^\d{4}$/ }
      YEAR_RANGE = ->(value) { value.to_s.to_i.between?(2000, 2050) }
      YearAvailabilityRange = Types::Any.constrained(case: YEAR_FORMAT).constrained(case: YEAR_RANGE)

      YEAR = YearAvailabilityRange
      YEARS = Types::Array.of(YearAvailabilityRange).constrained(case: ORDERED_ARRAY_ASC)

      YEAR_DATE_HASH_CONSTRAINT = lambda { |hash|
        hash.keys.all? { |key| YearAvailabilityRange.valid?(key.to_s) } &&
          hash.values.all? { |value| DateValue.valid?(value) }
      }
      PRESENT = ->(value) { value.size.positive? }
      YEAR_DATE_HASH = Types::Hash.constrained(case: YEAR_DATE_HASH_CONSTRAINT).constrained(case: PRESENT)

      LOCALE = Types::String.enum('de-CH', 'fr-CH', 'it-CH').constructor(&:to_s)

      DimensionValue = Types::Coercible::Integer.constrained(gteq: 0)
      DIMENSIONS = Types::Hash.schema(width: DimensionValue, height: DimensionValue)

      PAYLOAD_STORE_TYPE = Types::String.constrained(
        format: Regexp.new("\\Apayload-store:#{UUID_REGEXP_BASE}\\z", 'i')
      )

      # @!endgroup

      class << self
        # Registers a custom type that can be looked up by name.
        #
        # @param name [Symbol] the type name (e.g. :team_role)
        # @param type [Dry::Types::Type] the type definition
        # @return [void]
        # @example
        #   Yes::Core::Types.register(:subscription_type, Yes::Core::Types::String.enum('premium', 'basic'))
        def register(name, type)
          custom_types[name] = type
          const_set(name.to_s.upcase, type) unless const_defined?(name.to_s.upcase)
        end

        # Looks up a registered custom type by name.
        #
        # @param name [Symbol] the type name
        # @return [Dry::Types::Type, nil] the type or nil if not found
        def lookup(name)
          custom_types[name]
        end

        # @return [Hash{Symbol => Dry::Types::Type}] all registered custom types
        def custom_types
          @custom_types ||= {}
        end
      end
    end
  end
end
