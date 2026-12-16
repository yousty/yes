# frozen_string_literal: true

RSpec.describe Yes::Core::Types do
  describe 'UUID type' do
    subject(:valid?) { described_class::UUID.valid?(uuid) }

    context 'when given a UUIDv4' do
      let(:uuid) { 'f47ac10b-58cc-4372-a567-0e02b2c3d479' }

      it { is_expected.to be(true) }
    end

    # pg_eventstore 3.0.0 generates event ids with SecureRandom.uuid_v7, and those ids
    # reach us as causation_id. A v4-only constraint killed subscriptions in production.
    context 'when given a UUIDv7' do
      let(:uuid) { '01a027eb-f0b4-7464-b42a-e89a79b0721b' }

      it { is_expected.to be(true) }
    end

    context 'when given a string that is not a UUID' do
      let(:uuid) { 'not-a-uuid' }

      it { is_expected.to be(false) }
    end

    # Still a real constraint: the variant nibble must be 8, 9, a or b.
    context 'when given a UUID-shaped string with an invalid variant' do
      let(:uuid) { 'f47ac10b-58cc-4372-1567-0e02b2c3d479' }

      it { is_expected.to be(false) }
    end

    context 'when given a UUID with an invalid version' do
      let(:uuid) { 'f47ac10b-58cc-0372-a567-0e02b2c3d479' }

      it { is_expected.to be(false) }
    end
  end

  describe 'YEAR_DATE_HASH type' do
    shared_examples 'invalid hash' do
      it 'does not pass the validation' do
        expect(described_class::YEAR_DATE_HASH.valid?(hash)).to be_falsey
      end
    end

    shared_examples 'valid hash' do
      it 'pass the validation' do
        expect(described_class::YEAR_DATE_HASH.valid?(hash)).to be_truthy
      end
    end

    context 'when given has is blank' do
      let(:hash) { {} }

      it_behaves_like 'invalid hash'
    end

    context 'when given a valid hash' do
      let(:hash) do
        {
          '2024' => '2023-09-10',
          '2025' => '2024-12-11',
          2026 => '2025-11-10'
        }
      end

      it_behaves_like 'valid hash'
    end

    context 'when given an invalid hash' do
      context 'when the hash has at leas one wrong key' do
        context 'when key contains underscores' do
          let(:hash) do
            {
              '2_0_2_4' => '2023-09-10',
              '2025' => '2024-12-11'
            }
          end

          it_behaves_like 'invalid hash'
        end

        context 'when key contains letters' do
          let(:hash) do
            {
              '2024A' => '2023-09-10',
              '2025' => '2024-12-11'
            }
          end
        end
      end

      context 'when the hash has wrong date value' do
        context 'when date is not in the correct format' do
          let(:hash) do
            {
              '2024' => '2023/09/10',
              '2025' => '2024-12-11'
            }
          end

          it_behaves_like 'invalid hash'
        end
      end
    end
  end

  describe 'DATE_TIME type' do
    subject(:result) { described_class::DATE_TIME[value] }

    {
      '2026-12-16 13:00:00' => '2026-12-16 13:00:00Z',
      '2026-12-16 13:00' => '2026-12-16 13:00Z',
      '2026-12-16T13:00:00' => '2026-12-16T13:00:00Z',
      '2026-12-16 13:00:00.123' => '2026-12-16 13:00:00.123Z',
      '2026-12-16 13:00:00Z' => '2026-12-16 13:00:00Z',
      '2026-12-16T13:00:00Z' => '2026-12-16T13:00:00Z',
      '2026-12-16T13:00:00.123Z' => '2026-12-16T13:00:00.123Z',
      '2026-12-16 13:00:00+01:00' => '2026-12-16 13:00:00+01:00',
      '2026-12-16T13:00:00-05:00' => '2026-12-16T13:00:00-05:00',
      '2026-12-16T13:00:00.5+0100' => '2026-12-16T13:00:00.5+0100'
    }.each do |input, expected|
      context "when given #{input.inspect}" do
        let(:value) { input }

        it { is_expected.to eq(expected) }
      end
    end

    ['not a time', '2026-12-16', '2026-12-16 25:00:00', '2026-12-16 13:00:00 UTC', '', ' '].each do |input|
      context "when given the invalid text #{input.inspect}" do
        let(:value) { input }

        it 'raises' do
          expect { result }.to raise_error(Dry::Types::ConstraintError)
        end
      end
    end

    [nil, 1, Time.utc(2026, 12, 16, 13), Date.new(2026, 12, 16), ['2026-12-16 13:00:00']].each do |input|
      context "when given the non-string #{input.inspect}" do
        let(:value) { input }

        it 'raises' do
          expect { result }.to raise_error(Dry::Types::ConstraintError)
        end
      end
    end

    describe 'optional and nullable variants' do
      it 'accepts nil and still normalises a zoneless value' do
        aggregate_failures do
          expect(described_class::DATE_TIME.optional[nil]).to be_nil
          expect(described_class::DATE_TIME.optional['2026-12-16 13:00:00']).to eq('2026-12-16 13:00:00Z')
          expect(described_class::DATE_TIME.optional.valid?('nope')).to be(false)
        end
      end
    end

    it 'does not mutate the given string' do
      input = '2026-12-16 13:00:00'

      described_class::DATE_TIME[input]

      expect(input).to eq('2026-12-16 13:00:00')
    end
  end

  describe 'PERIOD type' do
    subject(:result) { described_class::PERIOD[period] }

    context 'when both ends are zoneless' do
      let(:period) { { start: '2026-12-16 08:00:00', end: '2026-12-16 09:00' } }

      it 'appends Z to both ends' do
        expect(result).to eq(start: '2026-12-16 08:00:00Z', end: '2026-12-16 09:00Z')
      end
    end

    context 'when the ends carry different zones' do
      let(:period) { { start: '2026-12-16T09:00:00+01:00', end: '2026-12-16T08:30:00Z' } }

      it 'keeps them and compares the instants (08:00Z is before 08:30Z)' do
        expect(result).to eq(period)
      end
    end

    context 'when the start is later than the end as an instant although its clock time is earlier' do
      let(:period) { { start: '2026-12-16T08:00:00-05:00', end: '2026-12-16T09:00:00Z' } }

      it 'raises' do
        expect { result }.to raise_error(Dry::Types::ConstraintError)
      end
    end

    context 'when a zoneless start is later than a zoned end as an instant' do
      let(:period) { { start: '2026-12-16 08:30:00', end: '2026-12-16T09:00:00+01:00' } }

      it 'raises' do
        expect { result }.to raise_error(Dry::Types::ConstraintError)
      end
    end

    context 'when start is after end' do
      let(:period) { { start: '2026-12-16 10:00:00', end: '2026-12-16 09:00:00' } }

      it 'raises' do
        expect { result }.to raise_error(Dry::Types::ConstraintError)
      end
    end

    context 'when an end is invalid' do
      let(:period) { { start: 'nope', end: '2026-12-16 09:00:00' } }

      it 'raises as before, from the start-before-end constraint' do
        expect { result }.to raise_error(Date::Error)
      end
    end
  end
end
