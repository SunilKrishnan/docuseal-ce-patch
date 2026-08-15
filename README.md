# docuseal-ce-patch

Adds **`POST /api/templates/pdf`** to [DocuSeal](https://github.com/docusealco/docuseal)
Community Edition: create a signing template from an uploaded PDF over the
token-authenticated API. Two overlay files on the stock Docker image; no core
file is modified.

This is a modification of DocuSeal, which is licensed under the
[GNU AGPL v3](LICENSE). In line with AGPL §13, the modified source is this
repository. DocuSeal's own attribution in the UI is left untouched.

## What it adds

| Method | Path | Auth | Notes |
|---|---|---|---|
| POST | `/api/templates/pdf` | `X-Auth-Token` | Creates a `Template` from one PDF (base64 or URL); AcroForm fields are extracted; optional explicit `fields[]` |

Everything else (submissions, signing links, webhooks, archive) is stock CE.

### Request

```json
POST /api/templates/pdf
X-Auth-Token: <api token>
Content-Type: application/json

{
  "name": "AGR-2026-00123 · Builder Sales Partnership · ML",
  "external_id": "AGR-2026-00123",
  "folder_name": "ERPNext Agreements",
  "roles": ["First Party"],
  "documents": [{ "name": "AGR-2026-00123.pdf", "file": "<base64>" }],
  "fields": []
}
```

* `documents` — exactly one; `file` (base64, optionally a `data:` URI) **or** `url`.
* `fields` — optional; same shape as CE `PUT /api/templates/:id`. If omitted, fields
  come from the PDF's AcroForm widgets: a `/Sig` widget → `signature`, and the
  widget's **Required flag (`/Ff` bit 2)** → `required: true`. Missing
  `attachment_uuid` / `submitter_uuid` in supplied fields default to the uploaded
  document and the first role.
* Limits: one document, 20 MB, must start with `%PDF`.

### Response

`201` with the same JSON as `GET /api/templates/:id` (`id`, `external_id`, `fields`,
`schema`, `submitters`, `documents[].preview_image_url`, …).
Errors: `401` no/invalid token · `403` not allowed · `422` missing/invalid document,
encrypted PDF, non-PDF · `413`-style size errors are returned as `422` with a message.

## Build

```sh
docker build -t mexilet/docuseal:2.3.1-p1 .
```

The base image is pinned **by digest** in the `Dockerfile`
(`docuseal/docuseal:2.3.1`, Aug 2026). The build is a copy layer — seconds.

## Deploy (production)

1. Snapshot `/data` (SQLite + attachments) and note the currently running image digest.
2. In `docker-compose.yml` set `image: mexilet/docuseal:2.3.1-p1`.
3. `docker compose up -d` (≈ 30 s restart; the patch adds no DB migrations).
4. Verify: `/up` → 200; login works; existing templates/submissions/webhooks intact;
   `test/smoke.sh` passes.

**Rollback:** set `image:` back to the recorded digest, `docker compose up -d`.
Templates created by the endpoint are ordinary templates and keep working on stock CE.

## Test

```sh
python3 test/make_fixtures.py                    # needs pypdf; writes test/fixtures/*.pdf
DOCUSEAL_URL=https://sign.example.com DOCUSEAL_TOKEN=... test/smoke.sh [--keep]
```

Automatic checks: auth, validation, plain PDF, PDF with a required `/Sig` widget
(→ one required signature field on the last page), explicit `fields[]`, 40-page PDF,
archive. The script then prints a ready signing link for the manual checks
(all pages visible, opens on page 1, signature on the last page, redirect, webhook).

## Upgrade procedure

1. Read the DocuSeal release notes for changes to `Templates::CreateAttachments`,
   `Templates::ProcessDocument`, `Templates::SerializeForApi`, `Api::ApiBaseController`
   or the API routes.
2. Bump the digest in `Dockerfile`; rebuild as `2.x.y-p1`.
3. Run a staging container on a *copy* of `/data` (remove `webhook_urls` rows and the
   `action_mailer_smtp` config in the copy, don't copy `dump.rdb`), run `smoke.sh`,
   do one manual sign-through.
4. Production: snapshot → bump compose → verify. Never auto-pull `latest`.

## Files

```
Dockerfile
overlay/app/controllers/api/templates_pdf_controller.rb   the endpoint
overlay/config/initializers/zz_mexilet_api_routes.rb       the route (routes.append)
test/make_fixtures.py, test/smoke.sh, test/fixtures/       tests
```
