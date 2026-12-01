# frozen_string_literal: true

RSpec.shared_context :authorization_roles do
  let(:role_class) { Struct.new(:id, :name, keyword_init: true) }
  let(:super_admin_role) { role_class.new(id: SecureRandom.uuid, name: 'super_admin') }
  let(:company_admin_role) { role_class.new(id: SecureRandom.uuid, name: 'company_admin') }
  let(:company_recruiter_role) { role_class.new(id: SecureRandom.uuid, name: 'company_recruiter') }
  let(:company_editor_role) { role_class.new(id: SecureRandom.uuid, name: 'company_editor') }
end
