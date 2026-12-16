# Changelog

All notable changes to this project will be documented in this file.

## [Unreleased]

### yes-core

#### Changed
- The `:datetime` payload type (`Yes::Core::Types::DATE_TIME`, also used by `:period`) now says which zone a value is in.
  A value without a zone is UTC and gets `Z` appended (`2026-12-16 13:00:00` becomes `2026-12-16 13:00:00Z`); a value
  with a zone (`Z`, `+01:00`) is kept. Before, only zoneless text was accepted, and an application whose
  `config.time_zone` is not UTC read it in that zone. `T` as separator and fractional seconds are accepted too.
  Invalid text, `nil` and non-strings fail as before.
- The read model is now updated from the command's typed payload, the same values the event carries, and no longer from
  the raw input. A `:datetime` given without a zone therefore reaches the read model as the UTC instant.
- The default `no_change` guard now recognises the same instant for attributes that read back as a Time: it compared
  the Time with the zoneless text read as UTC, which only matched in an application running in UTC.

#### Upgrade notes
- Event data emitted by commands now carries `Z` for zoneless input. External consumers that check the format strictly
  (for example with a regular expression for `YYYY-MM-DD HH:MM:SS`) must accept the zone.
- Events already stored are not changed. A rebuild reads an old zoneless value as before, in the application time zone.
- A dynamic default that formats a clock time with `strftime` is now read as UTC. Where the application time zone is not
  UTC, format it in UTC (`.utc.strftime(...)`).
- Text comparisons of a value with an old stored zoneless value no longer match the same instant written with `Z`:
  - The default `no_change` guard compares a `:period` (its `start` and `end`) and a `:datetime` kept in a text column
    as text. Resubmitting an unchanged old value publishes one more event; later ones match again.
  - The stateless `no_change?` helper recovers the same way, once a newer event holds the zone.
  - The stateless `item_added?`, `item_removed?`, `item_assigned?` and `item_unassigned?` helpers compare text with
    the old item and do not recover: a caller that passes a `:datetime` to them must normalise it itself
    (`Yes::Core::Types::DATE_TIME[value]`). The same holds for custom guards that compare a payload with stored data.

## [2.11.0] - 2026-12-01

### All gems

#### Changed
- The minimum supported Ruby version is now 3.3 (`required_ruby_version >= 3.3`); Ruby 3.2 is end-of-life.
- CI now runs every gem's specs on Ruby 3.3, 3.4 and 4.0.
- Local development now uses Ruby 4.0 (`.ruby-version` is `4.0`, which floats on the newest 4.0.x with rvm, chruby, mise and setup-ruby; rbenv and asdf need an exact version). RuboCop runs on 4.0 in CI.

### yes-command-api

#### Changed
- Authentication errors rescued by the commands controller (the auth adapter's `error_classes` and
  `Yes::Core::AuthenticationError`) are now reported to `Rails.error` (`handled: true`, `severity: :warning`, source
  `Yes::Core::AUTHENTICATION_ERROR_SOURCE` = `'yes.authentication'`). The 401 response is unchanged. Consumers filter
  expected errors, such as expired tokens, in their error reporter. Reports only arrive where a `Rails.error`
  subscriber is registered, e.g. sentry-rails with `config.rails.register_error_subscriber = true`.

### yes-read-api

#### Fixed
- `QueriesController` answers `400 Bad Request` (`{ "title": "Bad Request", "detail": ... }`) when the `include`
  parameter names a relationship the read model's serializer does not define, for both basic and advanced queries.
  It answered `500` before, because the `JSONAPI::Serializer::UnsupportedIncludeError` raised while the serializer
  is built was not rescued.

#### Changed
- Authentication errors rescued by the queries controller are now reported to `Rails.error` in the same way
  (`handled: true`, `severity: :warning`, source `'yes.authentication'`). The 401 response is unchanged.

### yes-core

#### Added
- `Yes::Core::AUTHENTICATION_ERROR_SOURCE`, the `Rails.error` source of reported authentication errors.

## [2.10.0] - 2026-11-19

### All gems

#### Changed
- The development and test bundles now run on Rails 8.1.4.1 (previously 7.2 for yes-core, yes-command-api and
  yes-read-api), because Rails 7.2 has no patched release for recent Active Storage advisories. The gemspecs still
  allow `rails >= 7.1`, but Rails 7.x is no longer tested in CI.

### yes-core

#### Added
- Guard errors now carry the name of the failed guard in `extra[:code]` (for example `'no_change'` or
  `'not_removed'`), and therefore in `error_details[:extra][:code]` of command responses. The code does not depend on
  the locale or the wording of the error message. A Hash `error_extra` keeps its entries and gets the code added (the
  guard name wins over an entry called `code`).

#### Changed
- A guard's non-Hash `error_extra` is no longer returned as given in `error.extra` / `error_details[:extra]`; it is
  wrapped as `{ value: <the extra>, code: <guard name> }`.
- Guard errors without an `error_extra` now always have `error_details[:extra]` (`{ code: <guard name> }`); it used to
  be absent.

## [2.9.0] - 2026-11-12

### yes-command-api

#### Changed
- The `message_bus` gem is no longer a runtime dependency. Applications that use the MessageBus notifier add
  `gem 'message_bus'` to their own Gemfile; the gem's initializer only configures MessageBus when it is loaded.

### yes-core

#### Changed
- The spec suite declares `message_bus` itself instead of getting it through `yes-command-api`.

## [2.8.2] - 2026-11-04

### yes-core

#### Fixed
- `ReadModelRevisionGuard` raised `Locking a record with unpersisted changes is not supported` when a transaction
  retry extension (serialization failure, deadlock) re-ran the guarded block after an earlier attempt had assigned
  attributes to the read model. The guard now locks the row with `reload(lock: true)`, which discards the stale
  assignments, instead of `with_lock`.

## [2.8.1] - 2026-10-30

### yes-core

#### Fixed
- Two writers applying the same event to one read model row (for example a slow command and a concurrent
  recovery of the same aggregate) could overwrite the newer state and reset the revision, so every later command
  on that aggregate failed with a revision error. `ReadModelRevisionGuard` now locks the row, reloads it and
  re-checks the revision right before the write; the already applied event is skipped.

## [2.8.0] - 2026-10-29

### yes-read-api

#### Security
- `QueriesController` answers `400 Bad Request` (`{ "title": "Bad Request", "detail": ... }`)
  instead of silently ignoring a filter parameter its query does not apply. A basic query (`GET`/`HEAD`)
  applies `filters` only, an advanced query (`POST`) applies `filter_definition` only. Rejected are a `GET`
  or `HEAD` carrying `filter_definition`, a `POST` carrying `filters`, a `POST` without `filter_definition`, and
  a `GET` with a `filter_id` whose stored body has no `filter_definition` (`the stored filter has no
  filter_definition`), since a stored filter runs as an advanced query too.
  Request authorizers commonly decide what to check by which parameter is present, so an ignored parameter could
  be authorized while the query returned rows it never bounded. The check runs for subclass actions too.
  Clients must send `filters` on `GET` and `filter_definition` on `POST`; other parameters (`page`, `order`,
  `include`, `filter_id`, ...) are unaffected. Requests that relied on the ignored parameter now receive `400`.

## [2.7.0] - 2026-10-29

### yes-core

#### Added
- `Yes::Core::Commands::Bus#call` accepts `extra_notifier_classes:`, a list of command notifier classes that
  run for that call only. They are appended to the configured `command_notifier_classes`, get the same
  `notifier_options`, and also run when commands are processed inline. `Yes::Core::Commands::Processor#perform`
  takes their names as an optional last argument. No new argument is passed to the processor unless per-call
  notifiers are given, so jobs enqueued before the upgrade and custom processors keep working.

## [2.6.1] - 2026-10-28

### yes-core

#### Changed
- `CerbosGrpcRetryPolicy.channel_args` now also caps the gRPC reconnect backoff (100ms initial/min, 1s max).
  After a refused connection (e.g. a Cerbos pod that is shutting down) the channel otherwise stays in its
  default reconnect backoff, longer than the retry window, and fails every call of the process for many seconds.

### yes-command-api

#### Changed
- `CommandsController` responds with `503 Service Unavailable` and `Retry-After: 1` instead of a 500 when
  Cerbos is unavailable (`Cerbos::Error::Unavailable`, `Cerbos::Error::DeadlineExceeded`). No command was
  executed, so the request can be retried. The error is still recorded on the span and reported via `Rails.error`.

### yes-read-api

#### Changed
- `QueriesController` responds with `503 Service Unavailable` and `Retry-After: 1` instead of a 500 when
  Cerbos is unavailable (`Cerbos::Error::Unavailable`, `Cerbos::Error::DeadlineExceeded`). The error is still
  reported via `Rails.error`.

## [2.6.0] - 2026-10-28

### yes-core

#### Added
- `Yes::Core::ReadModel::Builder#call` now writes the stream revision of the handled event into the read
  model's `revision` column, if it has one. The column only moves forward, so replaying older events does
  not lower it, and a rebuild ends at the last revision of the stream. Events that were not handled (no
  handler, locale not available) leave it unchanged. Per-aggregate revision columns such as
  `shop_order_revision` are not touched. The builder writes `revision` for every event of the read model's own
  stream, so a read model whose `revision` column an aggregate writes must not also be fed by a builder (use
  per-aggregate revision columns or project the events through the aggregate instead). Only events of the
  read model's own stream are considered, compared by stream id only: a read model fed by two streams with
  the same id (different context or stream name) would get a mixed revision and must not rely on it. This lets a consumer of a read model fed by a
  subscription compare its `revision` with the stream's last revision to know whether the projection has caught up.

## [2.5.0] - 2026-10-08

### yes-core

#### Added
- `Configuration#auth_error_classes` returns `Yes::Core::AuthenticationError` plus the error classes
  of the configured auth adapter. The command API now uses it to decide which errors it rescues.

### yes-read-api

#### Fixed
- The read API now rescues the error classes of the configured auth adapter like the command API
  does, so e.g. an expired token yields 401 instead of an unhandled error.
- A malformed bearer token no longer fails the request with an unhandled error when tracing is
  enabled; the controller answers 401.

#### Security
- `QueriesController` now hands the request authorizer only the filter parameter the query applies.
  It used to pass the raw params, with both `filters` and `filter_definition`, although a basic
  query applies only `filters` and an advanced query (the `advanced` action, or a persisted filter
  given by `filter_id`) applies only `filter_definition`. A request authorizer that chooses what to
  authorize by which of the two is present could therefore authorize parameters the query ignores,
  for example `GET /:model?filter_definition[scope][company_ids]=<own company>` passing the check
  while the query returned unscoped rows. The query is built from the same reduced params, so
  authorizers that bound a request by changing them keep working. Subclasses that call the request
  authorizer from their own actions should drop the ignored parameter the same way.

### yes-command-api

#### Fixed
- A malformed bearer token no longer fails the request with an unhandled error when tracing is
  enabled; the controller answers 401.

## [2.4.5] - 2026-09-23

### yes-core

#### Added
- `CommandHandling::EventPublisher` records every scalar top-level event metadata entry (string,
  symbol, number, boolean) on the `Publish Event` span as its own `event.metadata.<key>`
  attribute, next to the existing `event.metadata` JSON attribute. A tracing backend that
  exports span attributes by name can then derive metrics dimensioned by a metadata key.
  Symbols are recorded as strings; nil, hash and array values, and numerics other than Integer
  and Float, are skipped (they stay in the JSON attribute). Stateless command handlers
  (`Commands::Stateless::Handler`) are not covered: their `Publish Event` spans still carry only
  the JSON metadata attribute.

## [2.4.4] - 2026-09-15

### yes-core

#### Changed
- The span attribute added in 2.4.3 is now named `command.name` instead of `command`.
  `CommandCerbosAuthorizer` already sets a `command` attribute holding the serialised command,
  so the two collided: a metrics pipeline that exports span attributes by name got the payload
  rather than the class name, and with it one time series per distinct payload. The attribute
  name is available as `CommandHandling::CommandHandler::COMMAND_ATTRIBUTE`.

## [2.4.3] - 2026-09-15

### yes-core

#### Added
- `CommandHandling::CommandHandler` and `CommandGroupHandler` record which command they ran on
  the `Execute command` / `Execute command group` span, as a `command` attribute holding the
  command class name (for example `Shop::Order::Commands::Place::Command`). Previously the span
  named only the operation, so a trace showed that a command had run and how many retries it
  needed, but not which command it was. The span name is unchanged on purpose: it is a metric
  dimension, and naming it per command would multiply the latency histogram series per service.

## [2.4.2] - 2026-09-15

### yes-core

#### Changed
- A `PgEventstore::WrongExpectedRevisionError` raised while publishing no longer marks the
  `Publish Event` span as failed. The command executor retries the command, so the conflict is a
  contention signal, not an error: the span keeps a non-error status, records the exception as an
  event and gets `outcome = "revision_conflict"` as an attribute. Any other exception still fails
  the span. Applies to both `CommandHandling::EventPublisher` and the stateless handler's publish.

#### Added
- `OpenTelemetry::OtlSpan::OtlData#tolerated_errors`: a hash of exception class to outcome label.
  A tolerated error is re-raised exactly as before, but the span is not marked as failed and
  carries the label as its `outcome` attribute. `OtlSpan::REVISION_CONFLICT` is the mapping used
  by the publish spans.
- `CommandExecutor` and `CommandGroupExecutor` stamp the number of retries a command needed on
  the span they run in (`retries` attribute, only when at least one retry happened), so
  per-command contention can be charted from span metrics.

## [2.4.1] - 2026-09-07

### yes-auth

#### Fixed
- The `auth_principals_*` FactoryBot factories are now included in the released gem.
  They live in `spec/factories`, which no gemspec packaged, so an application that
  installed yes-auth from a gem server got a gem without them while one that resolved
  the same version from git got them on disk. Applications load these factories by
  path to build principals for their own authorization specs, and the usual loader
  guards on the directory existing — so the gem install failed silently at load and
  only surfaced later as `Factory not registered: "auth_principals_user"`.

  `spec/factories/dummy_resources.rb` stays unpackaged on purpose: it defines generic
  `:company` / `:apprenticeship` / `:location` factories for this gem's own dummy app,
  which would collide with an application's factories of the same name.

## [2.4.0] - 2026-09-07

### yes-core

#### Added
- `Authorization::CerbosGrpcRetryPolicy` and the `cerbos_grpc_channel_args` configuration option.
  The Cerbos client now carries a gRPC retry policy that retries `UNAVAILABLE` calls (up to 4
  attempts, exponential backoff from 100ms) so a PDP pod that is killed or restarting mid-check
  no longer surfaces as `Cerbos::Error::Unavailable`.

#### Changed
- `Authorization::CerbosClientProvider` keeps one `Cerbos::Client` (one gRPC channel) per
  process instead of building a new client, and opening new connections, on every check. The
  client is rebuilt after a fork; `CerbosClientProvider.reset!` drops it explicitly (tests).

## [2.3.0] - 2026-09-03

### yes-core

#### Added
- `CommandHandling::RevisionConflictBackoff` and `RevisionConflictWaiting`: an
  exponential, jittered backoff (10 ms → 1 s per attempt, 2 s in total) applied
  between revision-conflict retries while the read model still lags the stream.

#### Changed
- `CommandExecutor` and `CommandGroupExecutor` wait for the read model to catch up
  before retrying a `PgEventstore::WrongExpectedRevisionError` instead of retrying
  immediately; conflicts the same process caused still retry at once.
- The `ConcurrentUpdateError` retries take their delay from
  `RevisionConflictBackoff.schedule`; timing unchanged.

#### Fixed
- `EventPublisher#verify_external_revisions!` and `Stateless::Handler#revision_error!`
  raise `WrongExpectedRevisionError` with pg_eventstore's field order: `revision` is the
  store's value, `expected_revision` the caller's. Both were inverted.


## [2.2.0] - 2026-09-01

### yes-core

#### Added
- `Authorization::LookupCache` — scoped memoization for the read-only lookups an
  authorization pass repeats.

  Caching is opt-in per scope: outside `LookupCache.with_scope` its `fetch` just yields,
  so nothing changes for callers that do not open a scope. The store lives in
  `ActiveSupport::IsolatedExecutionState`, so it is per thread/fiber, and `with_scope`
  clears it on the way out — including when the block raises — so nothing leaks into the
  next request. Nested scopes reuse the outermost cache.

#### Changed
- `Authorization::CommandCerbosAuthorizer` resolves the principal data and the
  authorized resource through `LookupCache`.

  Authorizing a batch of commands used to repeat both lookups once per command. The
  principal data is derived purely from the request's auth data, and the commands of a
  batch commonly act on the same resource, so both were re-read from the database for
  every command — for an N-command batch, N times the queries for N identical results.
  In production traces the two lookups accounted for the large majority of the authorize
  span, dwarfing the Cerbos call itself.

  This is safe because a batch is authorized in full before any of its commands is
  executed, so no write can invalidate either lookup while the pass is running. Cached
  values are shared between the commands of a pass and must be treated as read-only;
  the per-command Cerbos payload is still built, and checked, per command.

- The `Cerbos Authorize Command` span now tracks SQL, so the time it spends in-process
  can be attributed to queries rather than guessed at.

### yes-command-api

#### Changed
- `Commands::BatchAuthorizer` authorizes a batch inside a single
  `Yes::Core::Authorization::LookupCache` scope, which is what lets the authorizers of
  one batch share their principal and resource lookups.

## [2.1.1] - 2026-08-22

### yes-core

- `Types::UUID` now accepts any RFC 9562 UUID version (1-8), not only v4.

  pg_eventstore 3.0.0 moved event-id generation off the database's `gen_random_uuid()`
  (always v4) to `SecureRandom.uuid_v7`. Those ids reach the gem as `causation_id` /
  `correlation_id`, and a v4-only pattern makes `TransactionDetails.new` raise
  `Dry::Struct::Error` — which fails the event handler and kills the subscription once
  its restarts are exhausted.

  Still a real constraint: version must be 1-8 and the variant nibble 8/9/a/b, so
  arbitrary hex in UUID shape is rejected as before.

  **Required for anything running pg_eventstore 3.x.**

- Register a `failed_subscription_notifier` so a dead subscription reports to Sentry.

  `config.failed_subscription_notifier` is pg_eventstore's only death signal — it is
  called once, when a subscription exhausts its restarts and stays dead. Without it that
  death is silent: per-failure errors are only recorded on the subscription row and are
  never raised, so a subscription can stop processing indefinitely with no alert.

  Registered only when the host application has loaded Sentry.

  Shipped alongside the UUID fix deliberately: that fix addresses a bug which *kills*
  subscriptions, and this is what tells you when one has died.

## [2.1.0] - 2026-07-31

### yes-core

#### Added
- `Middlewares::WriteEncryptor` — encrypts on `#serialize` exactly like `Middlewares::Encryptor`
  (it subclasses it), but its `#deserialize` is a no-op.
- `Middlewares.register_encryptor(key_repository, config:)` — registers `:encryptor` and
  `:write_encryptor` together. Host applications should call this instead of assigning
  `config.middlewares[:encryptor]` by hand; registering the decrypting encryptor on its own doubles
  the encryptor round trips of every encrypted append.
- `Middlewares.for_write` — the middleware keys to pass to `#append_to_stream`: every configured
  middleware, with `:encryptor` swapped for `:write_encryptor`. Derived from the live config rather
  than hard-coded, because `PgEventstore::Client` resolves a passed list with
  `config.middlewares.slice(*list)`, which silently drops unregistered names — a literal list could
  therefore resolve to one with no encryptor at all and write plaintext at rest. Falls back to the
  full list when `:write_encryptor` is missing, and the railtie warns about that at boot.
- `Middlewares::ENCRYPTOR` / `Middlewares::WRITE_ENCRYPTOR` config-key constants, and
  `DataEncryptor::CIPHERTEXT_KEY` for the `es_encrypted` data key.

#### Changed
- Every write site now appends with `middlewares: Middlewares.for_write`, so an append no longer
  decrypts the event it returns: `CommandHandling::EventPublisher`,
  `CommandHandling::CommandGroupExecutor`, `Commands::Stateless::Handler` and
  `TestSupport::EventHelpers#append_event`. This covers both `PgEventstore#multiple` paths, whose
  sub-events publish through those same call sites.

  pg_eventstore 3.0 runs every registered middleware's `#deserialize` on the events returned by
  `#append_to_stream`, not only on reads. Nothing in yes-core reads `data` off that returned event —
  `otl_record_response` records only type, revision, stream and positions, and `ReadModelUpdater`
  always receives the command payload on the write path — so each encrypted append was paying an
  uncached key lookup plus a decrypt against the encryptor service for a payload it discarded. Those
  calls also ran inside the SERIALIZABLE transaction opened by `#multiple`, widening the window for
  `PG::TRSerializationFailure` and its retries.

  ⚠️ Consumers that relied on the appended event coming back decrypted must read the event instead.

#### Fixed
- `Middlewares::Encryptor#serialize` is now idempotent: it returns the event untouched when the data
  is already encrypted. Required because the default middleware list holds two serialize-capable
  encryptors once `:write_encryptor` is registered, so an append that omits `middlewares:` would
  otherwise encrypt twice — the second pass encrypting the first pass's sentinels and overwriting the
  real ciphertext irrecoverably. It also makes re-appending an event that was read at rest
  (`middlewares: Middlewares.without(:encryptor)`) safe, which it was not before.

## [2.0.0] - 2026-07-28

Major bump because `yes-core` now requires `pg_eventstore` v3, whose schema is
incompatible with v1. Released as 2.0.0 rather than 1.5.0 deliberately: consumers
constrain these gems at `~> 1.3`, which 1.5.0 would satisfy, so a minor bump could
be pulled in by an unrelated `bundle update` and put v3 code against a v1 store.
2.0.0 makes that impossible.

⚠️ **Do not adopt until your event store has been migrated to v3.** Migrating is a
one-way, downtime-requiring operation — see the `pg_eventstore` upgrade notes.

### yes-core

#### Changed
- **Breaking change**: `pg_eventstore` dependency `~> 1.0` → `~> 3.0`.
- **Breaking change**: OpenTelemetry span attribute `event.link_id` is now
  `event.link_global_position`, in `Commands::Stateless::Handler` and
  `CommandHandling::EventPublisher`. `pg_eventstore` v3 drops `events.link_id`
  (migration 13) in favour of the bigint `link_global_position`, so `Event#link_id`
  raises `NoMethodError`.
  **Update any dashboards or trace queries keyed on `event.link_id`.**

### yes-auth

#### Changed
- **Breaking change**: `yes-core` dependency `~> 1.0` → `~> 2.0`, required to stay
  resolvable alongside yes-core 2.0.0.

## [1.4.0] - 2026-06-24

### yes-command-api

#### Added
- Dispatch aggregate-DSL command groups over the HTTP command API. The deserializer now resolves the `<Context>::<Subject>::CommandGroups::<Name>::Command` class-name convention (generated by the `command_group` macro) in addition to the legacy top-level group, V2, and V1 conventions. The controller expands a `Yes::Core::Commands::CommandGroup` into its sub-commands for batch authorization and validation, while still passing the wrapped group to the command bus so the Processor dispatches it as one atomic unit.

### yes-core

#### Added
- `Yes::Core::Commands::CommandGroup#to_h` now returns the flat input payload merged with reserved keys, so a group round-trips cleanly through `Class.new(to_h)` (used by the command bus' `add_metadata` and by the ActiveJob serializer). Reserved keys (`origin`, `batch_id`, `command_id`, `metadata`, `transaction`) now propagate to the aggregate group method through that round-trip.
- `Yes::Core::ActiveJobSerializers::CommandGroupSerializer` now serializes aggregate-DSL `CommandGroup`s as well as the legacy stateless `Group`, so groups survive the async command queue.
- `Yes::Core::Configuration#command_group_guard_evaluator_class` resolves a command group's guard evaluator from the `:command_group_guard_evaluator` registry, and `Processor#guard_evaluator_exists?` uses it for `CommandGroup` instances. A group registers its guard evaluator under that dedicated registry type, so without this the existence check raised `UnregisteredCommand` when a group was dispatched.

#### Changed
- `Yes::Core::Commands::Processor#run_command` no longer special-cases `CommandGroup` payloads; the flat `#to_h` makes a single code path correct for both single commands and groups (drops the `reinstantiate_with_reserved_keys` helper).

## [1.3.1] - 2026-06-16

### yes-auth

#### Added
- Rebuild the principals mirror rows on resource-access `Restored` events, so a restored read/write resource access re-materializes the principal it grants.

### yes-core

#### Fixed
- `Yes::Core::Utils::HashUtils.deep_flatten_hash` now applies the `prefix` to array-valued keys, consistently with scalar and nested-hash keys. Previously an array value was keyed by its bare name (e.g. `deep_flatten_hash({ tags: [...] }, 'span')` produced `"tags"` instead of `"span.tags"`), so callers passing a prefix got a mix of namespaced and un-namespaced keys. Callers that pass no prefix are unaffected.

## [1.3.0] - 2026-05-18

### yes-core

#### Added
- `command_group :name do … end` DSL macro on `Yes::Core::Aggregate` for declaring aggregate-scoped command groups that execute several existing aggregate commands as one atomic, transactionally-published unit. Inside the block: `command :sub_name` lists existing commands by symbol (declaration order = execution order; sub-command guards are bypassed), and `guard(:name) { … }` declares group-level guards using the same DSL as per-command guards. All sub-events publish inside a single `PgEventstore.client.multiple` block at serializable isolation; the first event uses optimistic locking against the read model revision + external-aggregate revision tracking, and subsequent events use `expected_revision: :any`. Read-model updates run after the eventstore commit, in declaration order, so each sub-command's state-updater sees the cumulative state of the previous ones. Per `command_group :foo` the DSL generates `Context::Aggregate::CommandGroups::Foo::Command`, `Context::Aggregate::CommandGroups::Foo::GuardEvaluator`, plus `Aggregate#foo(payload, guards:, metadata:)`, `Aggregate#can_foo?(payload)`, and `Aggregate#foo_error`. Initial scope is single-aggregate groups; the legacy stateless `Yes::Core::Commands::Group` / `GroupHandler` are unchanged and continue to serve cross-aggregate use cases.
- Test DSL extension: `command_group 'name' do … end` block in `Yes::Core::TestSupport::Aggregate::CommandTestDsl` with `success_group`, `invalid_group`, `no_change_group` helpers and three matching shared examples that mirror the per-command DSL.
- `Yes::Core::Commands::GroupPayloadNormalizer` — standalone module extracted from `Yes::Core::Commands::Group#normalized_payloads` that normalizes the three legacy payload shapes (flat / subject-nested / context-nested). `Group` now delegates to it; the new `CommandGroup` reuses it. Existing `Group`/`GroupHandler` behavior is preserved.

#### Fixed
- `Yes::Core::TestSupport::Aggregate::CommandTestDsl` now resolves the draft `expected_event_type` the same way the runtime does, so specs against a `draftable` aggregate that configures `changes_read_model:` no longer fail with `expected "Foo::AggregateDraftEvent" / got "Foo::CustomChangesReadModelEvent"`. The 1.1.0 fix to `CommandUtils#aggregate_name_with_draft_suffix` was not mirrored in the test DSL; this aligns the two and adds focused unit coverage via the new `CommandTestDsl.expected_event_prefix` helper.

## [1.2.0] - 2026-04-30

### yes-core

#### Added
- Auto-injected `:not_removed` guard on `removable` aggregates. Calling `removable` now blocks every non-`:remove` command on the aggregate while the removal attribute (default `removed_at`) is set, so consumers no longer need to hand-write `guard(:not_removed) { removed_at.blank? }` on every mutation. The check is implemented as a runtime pre-check in `Yes::Core::CommandHandling::GuardEvaluator#call`, so it is order-independent (works whether `removable` is declared before or after the other commands) and fires before any registered guard — including the auto-injected `:no_change`. Post-remove mutations consistently raise `GuardEvaluator::InvalidTransition` with the i18n message under `aggregates.<context>.<aggregate>.commands.<command>.guards.not_removed.error` (with the existing generic fallback). The `:remove` command itself is exempt and remains gated only by its existing `:no_change`.
- Aggregate-level opt-out: `removable not_removed_guards: false` disables the auto-block for the whole aggregate.
- Per-command opt-out: both `command` and `parent` accept a new `skip_default_guards: %i[not_removed]` keyword argument that exempts the affected command from the auto-block. The kwarg is stored on `Yes::Core::Aggregate::Dsl::CommandData#skip_default_guards` and respected by the pre-check.
- `Yes::Core::Aggregate.removable_config` reader exposing the `{ attr_name:, not_removed_guards: }` hash recorded by `removable`.

#### Fixed
- `AggregateShortcuts.display` (the `shortcuts` Rails console helper) now writes directly to STDOUT via `puts`. Previously it used `Rails.logger.debug`, which made the helper unusable in production where Rails apps configure structured / JSON loggers (e.g. semantic_logger) — each line came back wrapped in a JSON envelope.

## [1.1.0] - 2026-04-28

### yes-core

#### Added
- `Yes::Core::TestSupport::Aggregate` — aggregate test DSL with command matchers and shared examples for asserting state transitions and emitted events from aggregate commands.
- `Yes::Core::Middlewares.without` — helper that temporarily removes one or more middlewares for the duration of a block, useful in tests and one-off command runs.

#### Fixed
- Draft commands against a `draftable` aggregate that configures `changes_read_model:` now append events to the configured stream (camelized `changes_read_model_name`) instead of falling back to a hard-coded `<Aggregate>Draft` name. Previously this raised `PgEventstore::WrongExpectedRevisionError` for any aggregate whose existing draft history lived on the configured stream. Aggregates that don't pass `changes_read_model:` keep the legacy `<Aggregate>Draft` / `<Aggregate>EditTemplate` behavior.
- Zeitwerk no longer eager-loads `Yes::Core::TestSupport` in non-test contexts, preventing test-helper code paths from being mounted in production.
- `AggregateShortcuts.load!` no longer silently skips aggregates whose subject name has a single capital letter and is 4 chars or shorter (e.g. `Task`, `User`, `Star`). Previously the auto-generated abbreviation collided with the subject's own namespace module and the shortcut was dropped.

#### Changed
- For single-capital subject names, the auto-generated shortcut now uses the **full subject name** instead of the first 4 characters. Examples: `Board → Board` (was `Boar`), `Location → Location` (was `Loca`). Multi-capital names are unchanged (`ContactInfo → CI`).
- Shortcut context modules (e.g. `TF`) are now fresh `Module.new` instances rather than aliases of the real context module, so shortcut constants cannot collide with the aggregates' own namespace modules.

### yes-auth

#### Added
- Migration generators for the auth principal models: `yes:auth:install`, `yes:auth:principals:user`, `yes:auth:principals:role`, `yes:auth:principals:user_role`, `yes:auth:principals:read_resource_access`, `yes:auth:principals:write_resource_access`. Each generates the corresponding migration so consuming apps can scaffold the auth tables without copying SQL by hand.

## [1.0.0] - 2026-03-21

### Added
- Initial release of the Yes framework for building event-sourced Ruby on Rails applications
- Core DSL for defining aggregates, commands, events, projections, and process managers
- Command API engine with built-in authorization and validation
- Read API engine with filterable, sortable, and paginatable query endpoints
- Auth gem with Cerbos-based authorization and pluggable auth adapters
- Encryption middleware for sensitive event data
- ActionCable and MessageBus notifiers for real-time updates
- Subscription management for event handlers
- Comprehensive test support utilities
- Full documentation and contributing guidelines
