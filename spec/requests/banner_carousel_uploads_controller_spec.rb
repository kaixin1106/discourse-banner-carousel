# frozen_string_literal: true

RSpec.describe "Banner carousel uploads" do
  before { enable_current_plugin }

  fab!(:admin)
  fab!(:user) { Fabricate(:user, refresh_auto_groups: true) }

  def uploaded_logo
    Rack::Test::UploadedFile.new(file_from_fixtures("logo.png"))
  end

  describe "POST /uploads.json" do
    it "rejects the banner upload type for non-admin users" do
      sign_in(user)

      expect {
        post "/uploads.json",
             params: {
               file: uploaded_logo,
               upload_type: "banner_carousel",
             }
      }.not_to change { Upload.count }

      expect(response).to have_http_status(:forbidden)
    end

    it "uses the same upload-type precedence as the core upload action" do
      sign_in(user)

      expect {
        post "/uploads.json",
             params: {
               file: uploaded_logo,
               upload_type: "banner_carousel",
               type: "composer",
             }
      }.not_to change { Upload.count }
      expect(response).to have_http_status(:forbidden)

      post "/uploads.json",
           params: {
             file: uploaded_logo,
             upload_type: "composer",
             type: "banner_carousel",
           }

      expect(response).to have_http_status(:ok)
    end

    it "does not affect other upload types" do
      sign_in(user)

      post "/uploads.json", params: { file: uploaded_logo, upload_type: "composer" }

      expect(response).to have_http_status(:ok)
    end

    it "allows admins and keeps banner images public on secure-upload sites" do
      setup_s3
      stub_s3_store
      SiteSetting.secure_uploads = true
      sign_in(admin)

      post "/uploads.json",
           params: {
             file: uploaded_logo,
             upload_type: "banner_carousel",
           }

      expect(response).to have_http_status(:ok)
      expect(Upload.find(response.parsed_body["id"])).not_to be_secure
    end
  end

  describe "direct uploads" do
    before do
      setup_s3
      SiteSetting.enable_direct_s3_uploads = true
    end

    it "rejects presigned banner uploads for non-admin users" do
      sign_in(user)

      expect {
        post "/uploads/generate-presigned-put.json",
             params: {
               file_name: "banner.png",
               file_size: 1024,
               type: "banner_carousel",
             }
      }.not_to change { ExternalUploadStub.count }

      expect(response).to have_http_status(:forbidden)
    end

    it "checks the type used by presigned uploads when legacy params conflict" do
      sign_in(user)

      expect {
        post "/uploads/generate-presigned-put.json",
             params: {
               file_name: "banner.png",
               file_size: 1024,
               type: "banner_carousel",
               upload_type: "composer",
             }
      }.not_to change { ExternalUploadStub.count }

      expect(response).to have_http_status(:forbidden)
    end

    it "checks the upload type used when multipart params conflict" do
      sign_in(user)

      expect {
        post "/uploads/create-multipart.json",
             params: {
               file_name: "banner.png",
               file_size: 1024,
               upload_type: "banner_carousel",
               type: "composer",
             }
      }.not_to change { ExternalUploadStub.count }

      expect(response).to have_http_status(:forbidden)
    end

    it "allows admins to create a presigned banner upload" do
      sign_in(admin)

      expect {
        post "/uploads/generate-presigned-put.json",
             params: {
               file_name: "banner.png",
               file_size: 1024,
               type: "banner_carousel",
             }
      }.to change { ExternalUploadStub.where(upload_type: "banner_carousel").count }.by(1)

      expect(response).to have_http_status(:ok)
    end

    it "rechecks admin access before completing an existing upload" do
      stub =
        Fabricate(
          :image_external_upload_stub,
          created_by: admin,
          upload_type: "banner_carousel",
        )
      admin.update!(admin: false)
      sign_in(admin)

      post "/uploads/complete-external-upload.json",
           params: {
             unique_identifier: stub.unique_identifier,
           }

      expect(response).to have_http_status(:forbidden)
      expect(stub.reload).to be_persisted
    end

    it "uses the stored type for direct-upload continuation actions" do
      stub =
        Fabricate(
          :image_external_upload_stub,
          created_by: admin,
          upload_type: "banner_carousel",
          multipart: true,
        )
      admin.update!(admin: false)
      sign_in(admin)

      requests = [
        [
          "/uploads/batch-presign-multipart-parts.json",
          { unique_identifier: stub.unique_identifier, part_numbers: [1] },
        ],
        [
          "/uploads/complete-multipart.json",
          {
            unique_identifier: stub.unique_identifier,
            parts: [{ part_number: 1, etag: "test" }],
          },
        ],
        [
          "/uploads/complete-external-upload.json",
          { unique_identifier: stub.unique_identifier },
        ],
      ]

      requests.each do |path, params|
        post path, params: params.merge(upload_type: "composer", type: "composer")

        expect(response).to have_http_status(:forbidden)
        expect(stub.reload).to be_persisted
      end
    end
  end
end
