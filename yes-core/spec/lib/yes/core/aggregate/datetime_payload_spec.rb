# frozen_string_literal: true

# A `:datetime` payload without a zone is UTC, whatever `Time.zone` the application runs in.
RSpec.describe 'Aggregate commands with a :datetime payload', integration: true do
  let(:aggregate) { Test::User::Aggregate.new }
  let(:stream) { PgEventstore::Stream.new(context: 'Test', stream_name: 'User', stream_id: aggregate.id) }
  let(:latest_event) { PgEventstore.client.read(stream, options: { max_count: 1, direction: :desc }).first }
  let(:time_zone) { 'Pacific/Auckland' }
  let(:instant) { Time.utc(2026, 12, 16, 13, 0, 0) }

  around { |example| Time.use_zone(time_zone) { example.run } }

  describe 'command payload' do
    subject(:payload_value) do
      Test::User::Commands::TestDynamicDefault::Command.new(user_id: aggregate.id, dynamic_default_test: value).dynamic_default_test
    end

    context 'when the value has no zone' do
      let(:value) { '2026-12-16 13:00:00' }

      it { is_expected.to eq('2026-12-16 13:00:00Z') }
    end

    context 'when the value has a zone' do
      let(:value) { '2026-12-16T14:00:00+01:00' }

      it { is_expected.to eq(value) }
    end
  end

  describe 'executing the command' do
    subject(:response) { aggregate.test_dynamic_default(dynamic_default_test: value) }

    context 'when the value has no zone' do
      let(:value) { '2026-12-16 13:00:00' }

      before { response }

      it 'emits the value with Z and stores the UTC instant in the read model' do
        aggregate_failures do
          expect(response.success?).to be(true)
          expect(latest_event.data['dynamic_default_test']).to eq('2026-12-16 13:00:00Z')
          expect(aggregate.read_model.reload.dynamic_default_test).to eq(instant)
        end
      end
    end

    context 'when the value has an offset' do
      let(:value) { '2026-12-16T14:00:00+01:00' }

      before { response }

      it 'keeps the offset in the event and stores the same instant in the read model' do
        aggregate_failures do
          expect(latest_event.data['dynamic_default_test']).to eq(value)
          expect(aggregate.read_model.reload.dynamic_default_test).to eq(instant)
        end
      end
    end

    context 'when the value is invalid' do
      let(:value) { 'tomorrow' }

      it 'is rejected' do
        expect { response }.to raise_error(Yes::Core::Command::Invalid)
      end
    end
  end

  describe 'a :datetime in a command group' do
    subject(:response) do
      aggregate.test_datetime_group(dynamic_default_test: '2026-12-16 13:00:00', name: 'Grouped')
    end

    before { response }

    it 'reaches the event and the read model with the zone' do
      aggregate_failures do
        expect(response.success?).to be(true)
        expect(PgEventstore.client.read(stream).map { |e| e.data['dynamic_default_test'] }.compact).
          to eq(['2026-12-16 13:00:00Z'])
        expect(aggregate.read_model.reload.dynamic_default_test).to eq(instant)
        expect(aggregate.read_model.name).to eq('Grouped')
      end
    end
  end

  describe 'typed values reaching the read model' do
    subject(:response) do
      aggregate.test_typed_payload(age: '5', period_test: { start: '2026-12-16 08:00:00', end: '2026-12-16T10:00:00+01:00' })
    end

    before { response }

    it 'gives the state updater the coerced value, not the input' do
      expect(aggregate.read_model.reload.name).to eq('Integer')
    end

    it 'carries a :period through the event and the read model, the zoneless end read as UTC' do
      period = { 'start' => '2026-12-16 08:00:00Z', 'end' => '2026-12-16T10:00:00+01:00' }

      aggregate_failures do
        expect(latest_event.data['period_test']).to eq(period)
        expect(JSON.parse(aggregate.read_model.another)).to eq(period)
      end
    end
  end

  describe 'a :period that ends before it starts as instants' do
    subject(:response) do
      aggregate.test_typed_payload(age: 1, period_test: { start: '2026-12-16 08:00:00', end: '2026-12-16T08:30:00+01:00' })
    end

    it 'is rejected' do
      expect { response }.to raise_error(Yes::Core::Command::Invalid)
    end
  end

  describe 'the default no_change guard' do
    # The attribute holds a Time and the payload a String; ActiveSupport reads the String as UTC when comparing. A
    # zoneless String therefore only matched in an application whose time zone is UTC. With the zone on the payload
    # it matches in every zone.
    before { aggregate.test_dynamic_default(dynamic_default_test: '2026-12-16 13:00:00') }

    it 'detects the same instant, however it is written' do
      aggregate_failures do
        expect(aggregate.test_dynamic_default(dynamic_default_test: '2026-12-16 13:00:00').success?).to be(false)
        expect(aggregate.test_dynamic_default(dynamic_default_test: '2026-12-16T13:00:00Z').success?).to be(false)
        expect(aggregate.test_dynamic_default(dynamic_default_test: '2026-12-16 14:00:00+01:00').success?).to be(false)
      end
    end

    it 'lets a different instant through' do
      expect(aggregate.test_dynamic_default(dynamic_default_test: '2026-12-16 14:00:00').success?).to be(true)
    end
  end

  describe 'a dynamic default built with strftime' do
    subject(:response) { aggregate.test_dynamic_default }

    let(:now) { Time.utc(2026, 12, 16, 13, 0, 0) }

    before do
      allow(Time.zone).to receive(:now).and_return(now.in_time_zone)
      response
    end

    # 2026-12-16 13:00Z is 2026-12-17 02:00 in Auckland; the default formats that clock time one day later.
    it 'reads the formatted clock time as UTC' do
      aggregate_failures do
        expect(latest_event.data['dynamic_default_test']).to eq('2026-12-18 02:00:00Z')
        expect(aggregate.read_model.reload.dynamic_default_test).to eq(Time.utc(2026, 12, 18, 2, 0, 0))
      end
    end
  end

  describe 'event schema' do
    subject(:event) { event_class.new(data: { 'user_id' => aggregate.id, 'dynamic_default_test' => value }) }

    let(:event_class) { Test::User::Events::DynamicDefaultTestChanged }

    ['2026-12-16 13:00:00', '2026-12-16 13:00:00Z', '2026-12-16T14:00:00+01:00'].each do |accepted|
      context "when the data holds #{accepted.inspect}" do
        let(:value) { accepted }

        it { expect { event }.not_to raise_error }
      end
    end

    context 'when the data holds invalid text' do
      let(:value) { 'tomorrow' }

      it { expect { event }.to raise_error(Yes::Core::Event::InvalidDataError) }
    end
  end

  describe 'rebuilding the read model from an event stored before zones were added' do
    subject(:rebuild) { Yes::Core::Aggregate::ReadModelRebuilder.new(aggregate).call }

    before do
      aggregate.test_dynamic_default(dynamic_default_test: '2026-12-16 13:00:00')
      # The way events were stored before: zoneless text.
      stored = PgEventstore.client.read(stream, options: { max_count: 1 }).first
      PgEventstore.client.append_to_stream(
        stream,
        PgEventstore::Event.new(type: stored.type, data: stored.data.merge('dynamic_default_test' => '2026-12-17 09:30:00')),
        options: { expected_revision: :any }
      )
    end

    # Stored events are not changed: the rebuild reads them as it did before, in the application time zone.
    it 'still rebuilds, reading the old value in the application time zone' do
      rebuild

      expect(aggregate.read_model.reload.dynamic_default_test).to eq(Time.zone.parse('2026-12-17 09:30:00'))
    end
  end
end
