# frozen_string_literal: true

# docuseal-ce-patch: register POST /api/templates/pdf (see
# app/controllers/api/templates_pdf_controller.rb). Appended to the stock
# route set so config/routes.rb is left untouched.
Rails.application.routes.append do
  namespace :api, defaults: { format: :json } do
    post 'templates/pdf', to: 'templates_pdf#create'
  end
end
