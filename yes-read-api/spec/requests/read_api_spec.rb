# frozen_string_literal: true

RSpec.describe 'Yes::Read::Api::QueriesController', type: :request do
  include_context :request_header_variables

  describe 'GET /queries/:read_model' do
    subject do
      get("/queries/#{read_model}", params:, headers: request_headers)
    end

    let(:read_model) { 'apprenticeships' }
    let(:params) { {} }
    let(:auth_user_uuid) { SecureRandom.uuid }

    context 'when unauthenticated/unauthorized' do
      context 'when access token is missing' do
        let(:access_token) { nil }

        it_behaves_like 'authentication token missing'
      end

      context 'when access token is expired' do
        let(:access_token) { jwt_sign_in(expires_at: 1.hour.ago, identity_id: auth_user_uuid) }

        it 'returns 401 with the adapter error message' do
          subject

          aggregate_failures do
            expect(response).to have_http_status(:unauthorized)
            expect(response.parsed_body).to include('title' => 'Auth Token Invalid', 'detail' => 'Token expired')
          end
        end
      end

      context 'when the auth adapter rejects the token' do
        subject(:reports) { collector.reports }

        let(:collector) { ErrorReportCollector.new }
        let(:access_token) { 'not-a-jwt' }

        before do
          Rails.error.subscribe(collector)
          get("/queries/#{read_model}", params:, headers: request_headers)
        end

        after { Rails.error.unsubscribe(collector) }

        it 'reports the error once as handled, with the authentication source' do
          aggregate_failures do
            expect(response).to have_http_status(:unauthorized)
            expect(reports.size).to eq(1)
            expect(reports.first).to have_attributes(
              error: an_instance_of(DummyAuthAdapter::AuthError),
              handled: true,
              severity: :warning,
              source: Yes::Core::AUTHENTICATION_ERROR_SOURCE
            )
          end
        end
      end

      context 'when access token is garbage' do
        let(:access_token) { 'not-a-jwt' }
        let(:tracer) { nil }

        around do |example|
          original_tracer = Yes::Core.configuration.otl_tracer
          Yes::Core.configuration.otl_tracer = tracer
          example.run
        ensure
          Yes::Core.configuration.otl_tracer = original_tracer
        end

        shared_examples 'a 401 auth error' do
          it 'returns 401 with the auth error title' do
            subject

            aggregate_failures do
              expect(response).to have_http_status(:unauthorized)
              expect(response.parsed_body).to include('title' => 'Auth Token Invalid')
            end
          end
        end

        context 'without a tracer' do
          it_behaves_like 'a 401 auth error'
        end

        context 'with a tracer' do
          include_context :opentelemetry_memory_exporter

          let(:tracer) { OpenTelemetry.tracer_provider.tracer('SpecTracer') }

          it_behaves_like 'a 401 auth error'
        end
      end
    end

    context 'when no request authorizer exists' do
      let(:read_model) { 'companies' }
      let(:identity_id) { auth_user_uuid }
      let(:host) { 'www.xyz.ch' }
      let(:access_token) { jwt_sign_in(host:, identity_id:) }

      it_behaves_like 'unauthorized response' do
        let(:details) { 'Not allowed' }
      end
    end

    context 'when authenticated and authorized' do
      let(:identity_id) { auth_user_uuid }
      let(:host) { 'www.xyz.ch' }
      let(:access_token) { jwt_sign_in(host:, identity_id:) }

      context 'when requested read model does not exist' do
        let(:read_model) { 'not_existing' }

        it 'raises NotImplementedError' do
          subject
          expect(response.status).to eq(500)
        end
      end

      context 'when requested read model exists' do
        let(:read_model) { 'apprenticeships' }

        context 'when access of records unauthorized' do
          let!(:apprenticeship) { FactoryBot.create(:apprenticeship) }

          before do
            allow(ReadModels::Authorizer).to receive(:company_admin?).and_return(false)
          end

          it_behaves_like 'unauthorized response' do
            let(:details) { 'You need to be a company admin' }
          end
        end

        context 'when the request authorizer raises an AuthenticationError' do
          before do
            allow(ReadModels::Apprenticeship::RequestAuthorizer).to receive(:call).and_raise(Yes::Core::AuthenticationError, 'Session no longer valid')
          end

          it 'returns 401 with the error message' do
            subject

            aggregate_failures do
              expect(response).to have_http_status(:unauthorized)
              expect(response.parsed_body).to include('title' => 'Auth Token Invalid', 'detail' => 'Session no longer valid')
            end
          end

          context 'when an error reporter is subscribed' do
            let(:collector) { ErrorReportCollector.new }

            before { Rails.error.subscribe(collector) }

            after { Rails.error.unsubscribe(collector) }

            it 'reports the error once with the authentication source' do
              subject

              expect(collector.reports.map(&:source)).to eq([Yes::Core::AUTHENTICATION_ERROR_SOURCE])
            end
          end
        end

        context 'when Cerbos is unavailable' do
          before do
            allow(ReadModels::Apprenticeship::RequestAuthorizer).to receive(:call).and_raise(Cerbos::Error::Unavailable.new(code: 14, details: 'failed to connect to all addresses'))
          end

          it 'returns 503 with Retry-After and an error body' do
            subject

            aggregate_failures do
              expect(response).to have_http_status(:service_unavailable)
              expect(response.headers['Retry-After']).to eq('1')
              expect(response.parsed_body).to include('title' => 'Service Unavailable')
            end
          end

          it 'reports the error' do
            expect(Rails.error).to receive(:report).with(an_instance_of(Cerbos::Error::Unavailable), hash_including(handled: true))

            subject
          end

          context 'when the Cerbos deadline is exceeded' do
            before do
              allow(ReadModels::Apprenticeship::RequestAuthorizer).to receive(:call).and_raise(Cerbos::Error::DeadlineExceeded.new(code: 4, details: 'Deadline Exceeded'))
            end

            it 'returns 503' do
              subject

              expect(response).to have_http_status(:service_unavailable)
            end
          end
        end

        context 'when record access authorized' do
          it 'returns empty data response' do
            subject

            expect(json_data).to be_empty
          end

          it 'passes auth_data to the serializer' do
            serializer_double = double('Serializer')
            allow(serializer_double).to receive(:new).and_return(double(to_json: '{"data":[],"meta":{"page":"1","total":"0","per_page":"20"}}'))

            stub_const('ReadModels::Apprenticeship::Serializers::Apprenticeship', serializer_double)

            subject

            expect(serializer_double).to have_received(:new).with(
              anything,
              hash_including(auth_data: hash_including(identity_id:))
            )
          end

          context 'when no records exist' do
            it_behaves_like 'correctly paginated response' do
              let(:page) { '1' }
              let(:total) { '0' }
              let(:per_page) { '20' }
            end
          end

          context 'when records exist' do
            let!(:apprenticeship) { FactoryBot.create(:apprenticeship, company:) }
            let!(:apprenticeship1) { FactoryBot.create(:apprenticeship, company:) }
            let!(:apprenticeship2) { FactoryBot.create(:apprenticeship, company:) }
            let!(:company) { FactoryBot.create(:company) }

            let!(:apprenticeship3) do
              FactoryBot.create(:apprenticeship, company: company1, dropout_enabled: true)
            end
            let(:company1) { FactoryBot.create(:company) }

            context 'when filter_id is provided' do
              before do
                subject
              end

              let(:params) { { filter_id: persisted_filter.id } }
              let(:persisted_filter) do
                FactoryBot.create(
                  :persisted_filter,
                  body: {
                    filter_definition: {
                      type: 'filter_set',
                      filters: [
                        { type: 'filter', value: apprenticeship.id, operator: 'is', attribute: 'ids' },
                        { type: 'filter', value: company1.id, operator: 'is', attribute: 'company_ids' }
                      ],
                      logical_operator: 'or'
                    }
                  }
                )
              end

              it 'returns correct records' do
                expect(json_data.pluck('id')).to match_array(
                  [apprenticeship.id, apprenticeship3.id]
                )
              end
            end

            context 'when no filter params are given' do
              before do
                subject
              end

              it 'returns correct records' do
                expect(json_data.pluck('id')).to match_array(
                  [apprenticeship.id, apprenticeship1.id, apprenticeship2.id, apprenticeship3.id]
                )
              end

              it 'does not include associated company records' do
                expect(json.keys).to_not include('included')
              end

              it_behaves_like 'correctly paginated response' do
                let(:page) { '1' }
                let(:total) { '4' }
                let(:per_page) { '20' }
              end
            end

            context 'when OpenTelemetry tracer is configured' do
              include_context :opentelemetry_memory_exporter

              before do
                Yes::Core.configuration.otl_tracer = OpenTelemetry.tracer_provider.tracer('SpecTracer')

                subject
              end

              it_behaves_like 'open telemetry trackable' do
                let(:expected_spans_name) { ['Request Yes::Read::Api::QueriesController'] }
                let(:expected_spans_kind) { [:client] }
                let(:expected_spans_amount) { 1 }
                let(:default_attribute_keys) { {} }
                let(:extra_attribute_keys) do
                  {
                    'Request Yes::Read::Api::QueriesController' => {
                      'auth_token' => "Bearer #{access_token}",
                      'params' => { model: 'apprenticeships' }.to_json,
                      'auth_data' => JWT.decode(access_token.gsub('Bearer ', access_token), nil, false).to_json
                    }
                  }
                end
              end
            end

            context 'when filters params are given' do
              before do
                subject
              end

              context 'when filter by ids' do
                let(:params) { { filters: { ids: [apprenticeship.id, apprenticeship1.id].join(',') } } }

                it 'returns correct records' do
                  expect(json_data.pluck('id')).to match_array(
                    [apprenticeship.id, apprenticeship1.id]
                  )
                end

                it 'does not include associated company records' do
                  expect(json.keys).to_not include('included')
                end

                it_behaves_like 'correctly paginated response' do
                  let(:page) { '1' }
                  let(:total) { '2' }
                  let(:per_page) { '20' }
                end
              end

              context 'when filter by dropout enabled' do
                let(:params) { { filters: { dropout_enabled: true } } }

                it 'returns correct records' do
                  expect(json_data.pluck('id')).to match_array(
                    [apprenticeship3.id]
                  )
                end

                it 'does not include associated company records' do
                  expect(json.keys).to_not include('included')
                end

                it_behaves_like 'correctly paginated response' do
                  let(:page) { '1' }
                  let(:total) { '1' }
                  let(:per_page) { '20' }
                end
              end
            end

            context 'when own filter is provided' do
              let(:params) { { filters: { own: true } } }

              context 'when IdentityUser is not defined' do
                before do
                  subject
                end

                it 'returns all records' do
                  expect(json_data.pluck('id')).to match_array(
                    [apprenticeship.id, apprenticeship1.id, apprenticeship2.id, apprenticeship3.id]
                  )
                end
              end

              context 'when IdentityUser is defined' do
                let!(:identity_user_class) do
                  stub_const('IdentityUser', Class.new do
                    def self.find_by(*)
                      nil
                    end

                    def self.find_by(*)
                      nil
                    end
                  end)
                end

                context 'when identity_user is not found' do
                  before do
                    allow(IdentityUser).to receive(:find_by).with(id: auth_user_uuid).and_return(nil)
                    subject
                  end

                  it 'returns all records' do
                    expect(json_data.pluck('id')).to match_array(
                      [apprenticeship.id, apprenticeship1.id, apprenticeship2.id, apprenticeship3.id]
                    )
                  end
                end

                context 'when identity_user is found' do
                  let(:identity_user) { double('IdentityUser') }

                  before do
                    allow(IdentityUser).to receive(:find_by).with(id: auth_user_uuid).and_return(identity_user)
                  end

                  context 'when identity_user does not respond to own_apprenticeship_ids' do
                    before do
                      # Double naturally doesn't respond to the method unless we stub it
                      subject
                    end

                    it 'returns all records' do
                      expect(json_data.pluck('id')).to match_array(
                        [apprenticeship.id, apprenticeship1.id, apprenticeship2.id, apprenticeship3.id]
                      )
                    end
                  end

                  context 'when identity_user responds to own_apprenticeship_ids' do
                    let(:owned_ids) { [apprenticeship.id, apprenticeship1.id] }

                    before do
                      allow(identity_user).to receive(:own_apprenticeship_ids).and_return(owned_ids)
                      subject
                    end

                    it 'calls identity_user.own_apprenticeship_ids' do
                      expect(identity_user).to have_received(:own_apprenticeship_ids)
                    end

                    it 'returns only owned records' do
                      expect(json_data.pluck('id')).to match_array(owned_ids)
                    end

                    it_behaves_like 'correctly paginated response' do
                      let(:page) { '1' }
                      let(:total) { '2' }
                      let(:per_page) { '20' }
                    end

                    context 'when owned_ids is empty' do
                      let(:owned_ids) { [] }

                      it 'returns no records' do
                        expect(json_data).to be_empty
                      end

                      it_behaves_like 'correctly paginated response' do
                        let(:page) { '1' }
                        let(:total) { '0' }
                        let(:per_page) { '20' }
                      end
                    end
                  end
                end
              end
            end

            context 'when filters params are given' do
              before do
                subject
              end

              context 'when order filter is provided' do
                let(:params) { { order: { created_at: 'desc' } } }

                it 'returns records, sorted by the given filter' do
                  expect(json_data.pluck('id')).to(
                    eq([apprenticeship3.id, apprenticeship2.id, apprenticeship1.id, apprenticeship.id])
                  )
                end
              end

              context 'when order filter and filtering filter are provided' do
                before do
                  subject
                end

                let(:params) do
                  { filters: { ids: [apprenticeship.id, apprenticeship1.id].join(',') }, order: { created_at: 'desc' } }
                end

                it 'sorts and filters results according to them' do
                  expect(json_data.pluck('id')).to eq([apprenticeship1.id, apprenticeship.id])
                end
              end
            end

            context 'when include params are given' do
              before do
                subject
              end

              let(:params) { { include: 'company' } }

              it 'returns correct records' do
                expect(json_data.pluck('id')).to match_array(
                  [apprenticeship.id, apprenticeship1.id, apprenticeship2.id, apprenticeship3.id]
                )
              end

              it 'includes associated company records' do
                expect(json['included'].pluck('id', 'type')).to match_array(
                  [
                    [company.id, 'companies'],
                    [company1.id, 'companies']
                  ]
                )
              end

              it_behaves_like 'correctly paginated response' do
                let(:page) { '1' }
                let(:total) { '4' }
                let(:per_page) { '20' }
              end
            end
          end
        end
      end
    end
  end

  describe 'POST /queries/:read_model' do
    subject do
      post("/queries/#{read_model}", params: params.to_json, headers: request_headers)
    end

    let(:read_model) { 'apprenticeships' }
    let(:params) { { filter_definition: match_all_definition, page: { number: 1, size: 20 } } }
    let(:match_all_definition) { { type: 'filter_set', logical_operator: 'and', filters: [] } }
    let(:auth_user_uuid) { SecureRandom.uuid }

    context 'when unauthenticated/unauthorized' do
      context 'when access token is missing' do
        let(:access_token) { nil }

        it_behaves_like 'authentication token missing'
      end
    end

    context 'when no request authorizer exists' do
      let(:read_model) { 'companies' }
      let(:identity_id) { auth_user_uuid }
      let(:host) { 'www.xyz.ch' }
      let(:access_token) { jwt_sign_in(host:, identity_id:) }

      it_behaves_like 'unauthorized response' do
        let(:details) { 'Not allowed' }
      end
    end

    context 'when authenticated and authorized' do
      let(:identity_id) { auth_user_uuid }
      let(:host) { 'www.xyz.ch' }
      let(:access_token) { jwt_sign_in(host:, identity_id:) }

      context 'when requested read model does not exist' do
        let(:read_model) { 'not_existing' }

        it 'raises NotImplementedError' do
          subject
          expect(response.status).to eq(500)
        end
      end

      context 'when requested read model exists' do
        let(:read_model) { 'apprenticeships' }

        context 'when access of records unauthorized' do
          let!(:apprenticeship) { FactoryBot.create(:apprenticeship) }

          before do
            allow(ReadModels::Authorizer).to receive(:company_admin?).and_return(false)
          end

          it_behaves_like 'unauthorized response' do
            let(:details) { 'You need to be a company admin' }
          end
        end

        context 'when record access authorized' do
          it 'returns empty data response' do
            subject

            expect(json_data).to be_empty
          end

          it 'passes auth_data to the serializer' do
            serializer_double = double('Serializer')
            allow(serializer_double).to receive(:new).and_return(double(to_json: '{"data":[],"meta":{"page":"1","total":"0","per_page":"20"}}'))

            stub_const('ReadModels::Apprenticeship::Serializers::Apprenticeship', serializer_double)

            subject

            expect(serializer_double).to have_received(:new).with(
              anything,
              hash_including(auth_data: hash_including(identity_id:))
            )
          end

          context 'when no records exist' do
            it_behaves_like 'correctly paginated response' do
              let(:page) { '1' }
              let(:total) { '0' }
              let(:per_page) { '20' }
            end
          end

          context 'when records exist' do
            let!(:apprenticeship) { FactoryBot.create(:apprenticeship, company:) }
            let!(:apprenticeship1) { FactoryBot.create(:apprenticeship, company:) }
            let!(:apprenticeship2) { FactoryBot.create(:apprenticeship, company:) }
            let!(:company) { FactoryBot.create(:company) }

            let!(:apprenticeship3) do
              FactoryBot.create(:apprenticeship, company: company1, dropout_enabled: true)
            end
            let(:company1) { FactoryBot.create(:company) }

            context 'when the filter_definition matches everything' do
              before do
                subject
              end

              it 'returns correct records' do
                expect(json_data.pluck('id')).to match_array(
                  [apprenticeship.id, apprenticeship1.id, apprenticeship2.id, apprenticeship3.id]
                )
              end

              it 'does not include associated company records' do
                expect(json.keys).to_not include('included')
              end

              it_behaves_like 'correctly paginated response' do
                let(:page) { '1' }
                let(:total) { '4' }
                let(:per_page) { '20' }
              end
            end

            context 'when filters params are given' do
              before do
                subject
              end

              let(:params) do
                {
                  filter_definition: {
                    type: 'filter_set',
                    logical_operator: 'or',
                    filters: [
                      {
                        type: 'filter',
                        attribute: 'ids',
                        operator: 'is',
                        value: [apprenticeship.id, apprenticeship1.id].join(',')
                      },
                      {
                        type: 'filter',
                        attribute: 'dropout_enabled',
                        operator: 'is',
                        value: true
                      }
                    ]
                  }
                }
              end

              it 'returns correct records' do
                expect(json_data.pluck('id')).to match_array(
                  [apprenticeship.id, apprenticeship1.id, apprenticeship3.id]
                )
              end

              context 'when filter definition is invalid' do
                let(:params) do
                  {
                    filter_definition: {
                      type: 'filter_set',
                      logical_operator: 'xor',
                      filters: [
                        {
                          type: 'filter',
                          attribute: 'ids',
                          operator: 'is',
                          value: [apprenticeship.id, apprenticeship1.id].join(',')
                        },
                        {
                          type: 'filter',
                          attribute: 'dropout_enabled',
                          operator: 'is',
                          value: true
                        }
                      ]
                    }
                  }
                end

                it 'returns 422' do
                  subject
                  expect(response.status).to eq(422)
                end
              end
            end

            context 'when OpenTelemetry tracer is configured' do
              include_context :opentelemetry_memory_exporter

              let(:params) do
                {
                  filter_definition: {
                    type: 'filter_set',
                    logical_operator: 'or',
                    filters: [
                      {
                        type: 'filter',
                        attribute: 'ids',
                        operator: 'is',
                        value: [apprenticeship.id, apprenticeship1.id].join(',')
                      },
                      {
                        type: 'filter',
                        attribute: 'dropout_enabled',
                        operator: 'is',
                        value: true
                      }
                    ]
                  }
                }
              end

              before do
                Yes::Core.configuration.otl_tracer = OpenTelemetry.tracer_provider.tracer('SpecTracer')

                subject
              end

              it_behaves_like 'open telemetry trackable' do
                let(:expected_spans_name) { ['Request Yes::Read::Api::QueriesController'] }
                let(:expected_spans_kind) { [:client] }
                let(:expected_spans_amount) { 1 }
                let(:default_attribute_keys) { {} }
                let(:extra_attribute_keys) do
                  {
                    'Request Yes::Read::Api::QueriesController' => {
                      'auth_token' => "Bearer #{access_token}",
                      'params' => params.to_json,
                      'auth_data' => JWT.decode(access_token.gsub('Bearer ', access_token), nil, false).to_json
                    }
                  }
                end
              end
            end

            context 'when include params are given' do
              before do
                subject
              end
              let(:params) { { filter_definition: match_all_definition, page: { number: 1, size: 20 }, include: 'company' } }

              it 'returns correct records' do
                expect(json_data.pluck('id')).to match_array(
                  [apprenticeship.id, apprenticeship1.id, apprenticeship2.id, apprenticeship3.id]
                )
              end

              it 'includes associated company records' do
                expect(json['included'].pluck('id', 'type')).to match_array(
                  [
                    [company.id, 'companies'],
                    [company1.id, 'companies']
                  ]
                )
              end

              it_behaves_like 'correctly paginated response' do
                let(:page) { '1' }
                let(:total) { '4' }
                let(:per_page) { '20' }
              end
            end
          end
        end
      end
    end
  end

  describe 'rejecting the filter parameter a query does not apply' do
    let(:identity_id) { SecureRandom.uuid }
    let(:access_token) { jwt_sign_in(host: 'www.xyz.ch', identity_id:) }
    let(:company_id) { SecureRandom.uuid }
    let(:filters) { { company_ids: company_id } }
    let(:filter_definition) do
      { type: 'filter_set', logical_operator: 'and', scope: { company_ids: company_id }, filters: [] }
    end

    shared_examples 'a bad request' do |detail|
      it 'responds with 400 and the reason, without calling the authorizer' do
        request

        aggregate_failures do
          expect(response).to have_http_status(:bad_request)
          expect(response.parsed_body).to eq('title' => 'Bad Request', 'detail' => detail)
          expect(ReadModels::Apprenticeship::RequestAuthorizer).not_to have_received(:call)
        end
      end
    end

    before do
      allow(ReadModels::Apprenticeship::RequestAuthorizer).to receive(:call).and_return(true)
    end

    context 'with a basic GET' do
      subject(:request) { get('/queries/apprenticeships', params:, headers: request_headers) }

      context 'when it carries a filter_definition' do
        let(:params) { { filter_definition: } }

        it_behaves_like 'a bad request', 'filter_definition is not applied by a basic query, use filters'
      end

      context 'when it carries filters and a filter_definition' do
        let(:params) { { filters:, filter_definition: } }

        it_behaves_like 'a bad request', 'filter_definition is not applied by a basic query, use filters'
      end

      context 'when it carries only filters' do
        let(:params) { { filters: } }

        it 'is answered as before' do
          request

          expect(response).to have_http_status(:ok)
        end
      end

      context 'when the access token is missing' do
        let(:access_token) { nil }
        let(:params) { { filter_definition: } }

        it 'responds with 401, authentication comes first' do
          request

          expect(response).to have_http_status(:unauthorized)
        end
      end
    end

    context 'with a HEAD request' do
      subject(:request) do
        head("/queries/apprenticeships?#{{ filter_definition: }.to_query}", headers: request_headers)
      end

      it 'responds with 400 without calling the authorizer' do
        request

        aggregate_failures do
          expect(response).to have_http_status(:bad_request)
          expect(ReadModels::Apprenticeship::RequestAuthorizer).not_to have_received(:call)
        end
      end
    end

    context 'with an advanced POST' do
      subject(:request) { post('/queries/apprenticeships', params: params.to_json, headers: request_headers) }

      context 'when it carries filters' do
        let(:params) { { filters: } }

        it_behaves_like 'a bad request', 'filter_definition is required for an advanced query'
      end

      context 'when it carries an empty body' do
        let(:params) { {} }

        it_behaves_like 'a bad request', 'filter_definition is required for an advanced query'
      end

      context 'when it carries filters and a filter_definition' do
        let(:params) { { filters:, filter_definition: } }

        it_behaves_like 'a bad request', 'filters is not applied by an advanced query, use filter_definition'
      end

      context 'when it carries only a filter_definition' do
        let(:params) { { filter_definition: } }

        it 'is answered as before' do
          request

          expect(response).to have_http_status(:ok)
        end
      end
    end

    context 'with a consumer controller that has its own action' do
      subject(:request) { get('/shop_search/apprenticeships', params: { filter_definition: }, headers: request_headers) }

      it 'rejects the request before the action runs' do
        request

        aggregate_failures do
          expect(response).to have_http_status(:bad_request)
          expect(ReadModels::Apprenticeship::RequestAuthorizer).not_to have_received(:call)
        end
      end
    end
  end

  describe 'an include the serializer does not define' do
    let(:access_token) { jwt_sign_in(host: 'www.xyz.ch', identity_id: SecureRandom.uuid) }
    let(:match_all_definition) { { type: 'filter_set', logical_operator: 'and', filters: [] } }
    let(:expected_detail) do
      'bogus is not specified as a relationship on ReadModels::Apprenticeship::Serializers::Apprenticeship'
    end

    before do
      allow(ReadModels::Apprenticeship::RequestAuthorizer).to receive(:call).and_return(true)
      allow(Rails.error).to receive(:report)
    end

    shared_examples 'a 400 for the unsupported include' do
      it 'responds with 400 and the serializer message, without reporting an error' do
        request

        aggregate_failures do
          expect(response).to have_http_status(:bad_request)
          expect(response.parsed_body).to eq('title' => 'Bad Request', 'detail' => expected_detail)
          expect(Rails.error).not_to have_received(:report)
        end
      end
    end

    context 'with a basic GET' do
      subject(:request) { get('/queries/apprenticeships', params: { include: 'bogus' }, headers: request_headers) }

      it_behaves_like 'a 400 for the unsupported include'
    end

    context 'with an advanced POST' do
      subject(:request) do
        post(
          '/queries/apprenticeships',
          params: { filter_definition: match_all_definition, include: 'bogus' }.to_json,
          headers: request_headers
        )
      end

      it_behaves_like 'a 400 for the unsupported include'
    end
  end

  describe 'what the request authorizer is handed' do
    let(:identity_id) { SecureRandom.uuid }
    let(:access_token) { jwt_sign_in(host: 'www.xyz.ch', identity_id:) }
    let(:company_id) { SecureRandom.uuid }
    let(:scope_definition) do
      { type: 'filter_set', logical_operator: 'and', scope: { company_ids: company_id }, filters: [] }
    end
    let(:authorizer_params) { [] }

    before do
      # Snapshot the params at call time: the controller keeps adding defaults to the same hash afterwards.
      allow(ReadModels::Apprenticeship::RequestAuthorizer).to receive(:call) do |params, _auth_data|
        authorizer_params << params.deep_dup
        true
      end
    end

    context 'when a basic GET carries filters' do
      subject(:request) do
        get('/queries/apprenticeships', params: { filters: { company_ids: company_id } }, headers: request_headers)
      end

      it 'hands the filters to the authorizer' do
        request

        expect(authorizer_params.first).to include(filters: { company_ids: company_id })
      end
    end

    context 'when an advanced POST carries a filter_definition' do
      subject(:request) do
        post('/queries/apprenticeships', params: { filter_definition: scope_definition }.to_json, headers: request_headers)
      end

      it 'hands the filter_definition to the authorizer' do
        request

        expect(authorizer_params.first[:filter_definition]).to include(scope: { company_ids: company_id })
      end
    end

    context 'when a persisted filter body carries only filters' do
      subject(:request) do
        get('/queries/apprenticeships', params: { filter_id: persisted_filter.id }, headers: request_headers)
      end

      let(:persisted_filter) do
        FactoryBot.create(:persisted_filter, body: { filters: { company_ids: company_id } })
      end

      it 'responds with 400 without calling the authorizer, since the persisted filter is applied as advanced' do
        request

        aggregate_failures do
          expect(response).to have_http_status(:bad_request)
          expect(response.parsed_body).to eq('title' => 'Bad Request', 'detail' => 'the stored filter has no filter_definition')
          expect(authorizer_params).to be_empty
        end
      end
    end

    [nil, [], 'text'].each do |body|
      context "when a persisted filter body is #{body.inspect}" do
        subject(:request) do
          get('/queries/apprenticeships', params: { filter_id: persisted_filter.id }, headers: request_headers)
        end

        let(:persisted_filter) { FactoryBot.create(:persisted_filter, body:) }

        it 'responds with 400 without calling the authorizer' do
          request

          aggregate_failures do
            expect(response).to have_http_status(:bad_request)
            expect(response.parsed_body).to include('detail' => 'the stored filter has no filter_definition')
            expect(authorizer_params).to be_empty
          end
        end
      end
    end

    context 'when a persisted filter body carries filters and a filter_definition' do
      subject(:request) do
        get('/queries/apprenticeships', params: { filter_id: persisted_filter.id }, headers: request_headers)
      end

      let(:persisted_filter) do
        FactoryBot.create(:persisted_filter,
                          body: { filters: { company_ids: company_id }, filter_definition: scope_definition })
      end

      it 'hands only the filter_definition to the authorizer, since the advanced query ignores the filters' do
        request

        aggregate_failures do
          expect(authorizer_params.first[:filter_definition]).to include(scope: { company_ids: company_id })
          expect(authorizer_params.first).not_to have_key(:filters)
        end
      end
    end

    context 'when a persisted filter body carries a filter_definition' do
      subject(:request) do
        get('/queries/apprenticeships', params: { filter_id: persisted_filter.id }, headers: request_headers)
      end

      let(:persisted_filter) { FactoryBot.create(:persisted_filter, body: { filter_definition: scope_definition }) }

      it 'hands the stored filter_definition to the authorizer' do
        request

        expect(authorizer_params.first[:filter_definition]).to include(scope: { company_ids: company_id })
      end
    end

    context 'when an authorizer bounds the request by changing the params' do
      subject(:request) do
        get('/queries/apprenticeships', params: { filters: { company_ids: 'any' } }, headers: request_headers)
      end

      let(:apprenticeship) { FactoryBot.create(:apprenticeship) }

      before do
        FactoryBot.create(:apprenticeship)
        allow(ReadModels::Apprenticeship::RequestAuthorizer).to receive(:call) do |params, _auth_data|
          params[:filters] = { ids: apprenticeship.id }
          true
        end
      end

      it 'filters by the bounded params' do
        request

        expect(json_data.pluck('id')).to eq([apprenticeship.id])
      end
    end
  end
end
