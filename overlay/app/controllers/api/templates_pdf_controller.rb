# frozen_string_literal: true

# POST /api/templates/pdf — create a Template from an uploaded PDF over the
# token-authenticated API, on DocuSeal Community Edition.
#
# This file is part of docuseal-ce-patch, a modification of DocuSeal
# (https://github.com/docusealco/docuseal), licensed under the GNU Affero
# General Public License v3.0. Source of the modified files:
# https://github.com/SunilKrishnan/docuseal-ce-patch
#
# Behaviour mirrors the web-UI upload path (TemplatesUploadsController#create):
#   * builds a Template owned by the API token's account/user
#   * stores the PDF via Templates::CreateAttachments (previews + AcroForm
#     field extraction, extract_fields: true)
#   * fields: explicit `fields[]` param if given, otherwise AcroForm-derived
#   * responds with the same JSON shape as GET /api/templates/:id
#
# Request (JSON):
#   name         String   required-ish (falls back to the document filename)
#   external_id  String   optional
#   folder_name  String   optional ("Parent / Child" supported by DocuSeal)
#   roles        [String] optional, renames/extends submitter roles
#   documents    [{ name:, file: <base64> | url: }]   exactly one document
#   fields       [ { name:, type:, required:, submitter_uuid:, areas: [ {x,y,w,h,page,attachment_uuid} ] } ]  optional
module Api
  class TemplatesPdfController < ApiBaseController
    load_and_authorize_resource :template, parent: false

    MAX_FILE_SIZE = 20.megabytes
    PDF_MAGIC = '%PDF'

    InvalidDocument = Class.new(StandardError)

    def create
      documents_params = Array.wrap(params[:documents].presence || params[:document].presence)

      if documents_params.blank?
        return render json: { error: 'documents is required' }, status: :unprocessable_content
      end

      if documents_params.size > 1
        return render json: { error: 'only one document per template is supported' }, status: :unprocessable_content
      end

      files = documents_params.map { |doc| build_uploaded_file(doc) }

      @template.account = current_account
      @template.author = current_user
      @template.name = params[:name].presence || File.basename(files.first.original_filename, '.*')
      @template.external_id = params[:external_id] if params.key?(:external_id)
      @template.folder = TemplateFolders.find_or_create_by_name(current_user, params[:folder_name])
      @template.source = 'api'

      Array.wrap(params[:roles]).each_with_index do |role, index|
        if (item = @template.submitters[index])
          item['name'] = role
        else
          @template.submitters << { 'name' => role, 'uuid' => SecureRandom.uuid }
        end
      end

      Templates.maybe_assign_access(@template)

      @template.save!

      documents = Templates::CreateAttachments.call(@template, { files: }, extract_fields: true)
      schema = documents.map { |doc| { attachment_uuid: doc.uuid, name: doc.filename.base } }

      if fields_params.present?
        @template.fields = normalize_fields_param(documents)
      elsif @template.fields.blank?
        @template.fields = Templates::ProcessDocument.normalize_attachment_fields(@template, documents)
      end

      @template.update!(schema:)

      WebhookUrls.enqueue_events(@template, 'template.created')
      SearchEntries.enqueue_reindex(@template)

      render json: Templates::SerializeForApi.call(@template), status: :created
    rescue Templates::CreateAttachments::PdfEncrypted
      cleanup_template!
      render json: { error: 'PDF is encrypted', status: 'pdf_encrypted' }, status: :unprocessable_content
    rescue Templates::CreateAttachments::InvalidFileType => e
      cleanup_template!
      render json: { error: "unsupported file type: #{e.message}" }, status: :unprocessable_content
    rescue InvalidDocument => e
      cleanup_template!
      render json: { error: e.message }, status: :unprocessable_content
    ensure
      files&.each { |f| f.tempfile&.close! }
    end

    private

    def build_uploaded_file(doc)
      name = doc[:name].presence || 'document.pdf'
      name = "#{name}.pdf" unless name.to_s.downcase.end_with?('.pdf')

      data =
        if doc[:file].present?
          decode_base64(doc[:file])
        elsif doc[:url].present?
          DownloadUtils.call(doc[:url]).body
        else
          raise InvalidDocument, 'documents[].file (base64) or documents[].url is required'
        end

      raise InvalidDocument, "document exceeds #{MAX_FILE_SIZE / 1.megabyte} MB" if data.bytesize > MAX_FILE_SIZE
      raise InvalidDocument, 'document is not a PDF' unless data.start_with?(PDF_MAGIC)

      tempfile = Tempfile.new(['docuseal-api-pdf', '.pdf'])
      tempfile.binmode
      tempfile.write(data)
      tempfile.rewind

      ActionDispatch::Http::UploadedFile.new(tempfile:, filename: name, type: 'application/pdf')
    end

    def decode_base64(value)
      value = value.to_s.sub(/\Adata:[^;]+;base64,/, '')

      Base64.strict_decode64(value.gsub(/\s+/, ''))
    rescue ArgumentError
      raise InvalidDocument, 'documents[].file is not valid base64'
    end

    def fields_params
      @fields_params ||=
        params.slice(:fields).permit(
          fields: [[:uuid, :submitter_uuid, :name, :type,
                    :required, :readonly, :default_value,
                    :title, :description, :prefillable,
                    { preferences: {},
                      default_value: [],
                      conditions: [%i[field_uuid value action operation]],
                      options: [%i[value uuid]],
                      validation: %i[message pattern min max step],
                      areas: [%i[x y w h cell_w attachment_uuid option_uuid page]] }]]
        )[:fields].to_a
    end

    def normalize_fields_param(documents)
      default_attachment_uuid = documents.first&.uuid
      default_submitter_uuid = @template.submitters.first&.dig('uuid')

      fields_params.map do |field|
        field = field.to_h.deep_stringify_keys
        field['uuid'] = SecureRandom.uuid if field['uuid'].blank?
        field['submitter_uuid'] = default_submitter_uuid if field['submitter_uuid'].blank?
        field['areas'] = Array.wrap(field['areas']).map do |area|
          area['attachment_uuid'] = default_attachment_uuid if area['attachment_uuid'].blank?
          area['page'] = area['page'].to_i
          area
        end
        field
      end
    end

    def cleanup_template!
      @template.destroy if @template&.persisted?
    rescue StandardError => e
      Rails.logger.warn("templates_pdf cleanup failed: #{e.class}: #{e.message}")
    end
  end
end
