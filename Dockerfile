# docuseal-ce-patch — DocuSeal Community Edition + POST /api/templates/pdf
# Base is pinned by digest (docuseal/docuseal:2.3.1 as of Aug 2026). Bump deliberately; see README.
FROM docuseal/docuseal@sha256:04a473de1f92d4623e87eec5cf95d2aab2d35742ce398f4f514a663cae995ee6

COPY --chown=docuseal:docuseal overlay/app/controllers/api/templates_pdf_controller.rb /app/app/controllers/api/templates_pdf_controller.rb
COPY --chown=docuseal:docuseal overlay/config/initializers/zz_mexilet_api_routes.rb   /app/config/initializers/zz_mexilet_api_routes.rb
