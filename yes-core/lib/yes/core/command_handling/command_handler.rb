# frozen_string_literal: true

module Yes
  module Core
    module CommandHandling
      # Handles the complete command execution flow for aggregates
      # This class orchestrates command preparation, execution, and read model updates
      #
      # @example
      #   handler = CommandHandler.new(aggregate)
      #   response = handler.call(:approve_documents, { document_ids: '123', another: 'value' })
      #
      class CommandHandler
        # Span attribute naming the command that ran. The span keeps a fixed name so its
        # latency histogram stays one series per service; this is how the command is identified.
        #
        # Not the bare `command`: CommandCerbosAuthorizer already puts the serialised command
        # on an attribute of that name, and a metrics pipeline that exports span attributes by
        # name cannot tell the two apart. It would export the payload, one series per payload.
        COMMAND_ATTRIBUTE = 'command.name'

        include Yes::Core::OpenTelemetry::Trackable

        # Initializes a new CommandHandler
        #
        # @param aggregate [Yes::Core::Aggregate] The aggregate instance to handle commands for
        def initialize(aggregate)
          @aggregate = aggregate
          @command_utilities = aggregate.send(:command_utilities)
          @read_model = aggregate.read_model if aggregate.class.read_model_enabled?
        end

        # Executes a command and updates the aggregate state
        #
        # @param command_name [Symbol] The name of the command to execute
        # @param payload [Hash] The command payload
        # @param guards [Boolean] Whether to evaluate guards (default: true)
        # @param metadata [Hash] Optional custom metadata to add to the event
        # @return [Yes::Core::Commands::Response] The command response
        def call(command_name, payload, guards: true, metadata: nil)
          prepared_payload = prepare_payload(command_name, payload, metadata)
          cmd = command_utilities.build_command(command_name, prepared_payload)
          otl_record_command(cmd)

          guard_evaluator_class = command_utilities.fetch_guard_evaluator_class(command_name)

          ReadModelRecoveryService.check_and_recover_with_retries(read_model, aggregate:) if aggregate.class.read_model_enabled?

          response = CommandExecutor.new(aggregate).
                     call(cmd, command_name, guard_evaluator_class, skip_guards: !guards)

          # The read model must get the same values as the event. Only `cmd.payload` has them: the types have processed it,
          # e.g. added the `Z` to a `:datetime` without a zone. With the raw `prepared_payload` the read model would read
          # that time in the application's zone and differ from what a rebuild from the event gives.
          #
          # `prepared_payload` stays underneath because it also holds keys the command does not declare, such as a
          # `locale:`, which selects the locale the read model is written in.
          read_model_payload = prepared_payload.merge(cmd.payload)
          ReadModelUpdater.new(aggregate).call(response.event, read_model_payload, command_name) if aggregate.class.read_model_enabled? && response.success?

          response
        end
        otl_trackable :call,
                      Yes::Core::OpenTelemetry::OtlSpan::OtlData.new(span_name: 'Execute command')

        private

        attr_reader :aggregate, :command_utilities, :read_model

        # Records which command the span ran. The span itself keeps a fixed name so its latency
        # histogram stays a single series per service; the command goes on an attribute instead.
        #
        # @param cmd [Object] the built command
        # @return [void]
        def otl_record_command(cmd)
          name = cmd.class.name
          return if name.nil?

          self.class.current_span&.add_attributes({ COMMAND_ATTRIBUTE => name })
        end

        # Prepares the command payload
        #
        # @param command_name [Symbol] The command name
        # @param payload [Hash] The raw payload
        # @param metadata [Hash, nil] Optional custom metadata
        # @return [Hash] The prepared payload
        def prepare_payload(command_name, payload, metadata = nil)
          prepared = command_utilities.prepare_default_payload(
            command_name,
            payload,
            aggregate.class
          )
          prepared = command_utilities.prepare_command_payload(
            command_name,
            prepared,
            aggregate.class
          )
          prepared = command_utilities.prepare_assign_command_payload(
            command_name,
            prepared
          )

          add_console_origin(prepared)
          add_draft_metadata(prepared) if aggregate.draft?
          add_otl_metadata(prepared)
          add_custom_metadata(prepared, metadata)

          prepared
        end

        # Adds console origin to payload when not already present and running in Rails console
        #
        # @param payload [Hash] The payload to modify
        # @return [void]
        def add_console_origin(payload)
          return if payload[:origin].present?

          console_origin = Utils::CallerUtils.console_origin
          payload[:origin] = console_origin if console_origin
        end

        # Adds draft metadata to payload if aggregate is draft
        #
        # @param payload [Hash] The payload to modify
        # @return [void]
        def add_draft_metadata(payload)
          payload[:metadata] ||= {}
          payload[:metadata][:draft] = true
        end

        def add_otl_metadata(payload)
          return if payload.dig(:metadata, :otl_contexts).blank?

          payload[:metadata][:otl_contexts][:timestamps][:command_handling_started_at_ms] = (Time.now.utc.to_f * 1000).to_i
        end

        # Adds custom metadata to payload
        #
        # @param payload [Hash] The payload to modify
        # @param metadata [Hash, nil] The custom metadata to add
        # @return [void]
        def add_custom_metadata(payload, metadata)
          return if metadata.blank?

          payload[:metadata] ||= {}
          payload[:metadata].merge!(metadata)
        end
      end
    end
  end
end
