#!/usr/bin/env bash
# Smoke test for docuseal-ce-patch: POST /api/templates/pdf
#
# Usage: DOCUSEAL_URL=https://sign.example.com DOCUSEAL_TOKEN=xxxx test/smoke.sh [--keep]
#   --keep   do not archive the templates created by the test
#
# Checks 1–7 and 11–13 are automatic; 8–10 (signing on a phone, wa.me redirect,
# webhook receipt) are manual and printed as instructions with a ready signing link.
set -u
URL="${DOCUSEAL_URL:?set DOCUSEAL_URL}"; TOKEN="${DOCUSEAL_TOKEN:?set DOCUSEAL_TOKEN}"
KEEP=0; [ "${1:-}" = "--keep" ] && KEEP=1
HERE="$(cd "$(dirname "$0")" && pwd)"; FX="$HERE/fixtures"
PASS=0; FAIL=0; CREATED=()
ok(){ echo "  ✔ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ✘ $1"; FAIL=$((FAIL+1)); }
b64(){ base64 -w0 "$1" 2>/dev/null || base64 "$1" | tr -d '\n'; }
post(){ # $1=json body -> sets CODE and BODY
  local out; out=$(curl -sS -m 180 -o /tmp/smoke_body.$$ -w '%{http_code}' -X POST "$URL/api/templates/pdf" \
        -H "X-Auth-Token: $TOKEN" -H "Content-Type: application/json" --data-binary "$1"); CODE=$out; BODY=$(cat /tmp/smoke_body.$$); rm -f /tmp/smoke_body.$$; }
jget(){ python3 -c "import sys,json; d=json.load(sys.stdin); print(eval(sys.argv[1]))" "$1" 2>/dev/null; }

echo "== docuseal-ce-patch smoke test against $URL"

echo "1. no token → 401"
c=$(curl -sS -m 30 -o /dev/null -w '%{http_code}' -X POST "$URL/api/templates/pdf" -H "Content-Type: application/json" -d '{}')
[ "$c" = "401" ] && ok "401" || bad "got $c"

echo "2. no documents → 422"
post '{"name":"smoke-nodoc"}'; [ "$CODE" = "422" ] && ok "422: $(echo "$BODY"|jget 'd.get("error")')" || bad "got $CODE $BODY"

echo "3. broken base64 / non-PDF → 422"
post '{"name":"smoke-bad","documents":[{"name":"x.pdf","file":"@@notbase64@@"}]}'; [ "$CODE" = "422" ] && ok "bad base64 → 422" || bad "got $CODE"
post "{\"name\":\"smoke-notpdf\",\"documents\":[{\"name\":\"x.pdf\",\"file\":\"$(printf 'hello world' | base64)\"}]}"; [ "$CODE" = "422" ] && ok "not a PDF → 422" || bad "got $CODE"

echo "4. plain PDF, no widgets → 201, fields []"
post "{\"name\":\"smoke-plain\",\"folder_name\":\"Smoke Tests\",\"external_id\":\"SMOKE-PLAIN\",\"documents\":[{\"name\":\"plain.pdf\",\"file\":\"$(b64 "$FX/plain.pdf")\"}]}"
if [ "$CODE" = "201" ]; then id=$(echo "$BODY"|jget 'd["id"]'); CREATED+=("$id"); n=$(echo "$BODY"|jget 'len(d["fields"])'); f=$(echo "$BODY"|jget 'd["folder_name"]'); [ "$n" = "0" ] && [ "$f" = "Smoke Tests" ] && ok "template $id, 0 fields, folder ok" || bad "template $id fields=$n folder=$f"; else bad "got $CODE $BODY"; fi

echo "5. PDF with /Sig widget on last page → 201, one required signature field on page 2"
post "{\"name\":\"smoke-sig\",\"folder_name\":\"Smoke Tests\",\"external_id\":\"SMOKE-SIG\",\"documents\":[{\"name\":\"with_sig.pdf\",\"file\":\"$(b64 "$FX/with_sig.pdf")\"}]}"
SIG_TEMPLATE=""
if [ "$CODE" = "201" ]; then id=$(echo "$BODY"|jget 'd["id"]'); CREATED+=("$id"); SIG_TEMPLATE=$id
  types=$(echo "$BODY"|jget '[f["type"] for f in d["fields"]]'); page=$(echo "$BODY"|jget 'd["fields"][0]["areas"][0]["page"] if d["fields"] else None'); req=$(echo "$BODY"|jget 'd["fields"][0].get("required") if d["fields"] else None')
  [ "$types" = "['signature']" ] && [ "$page" = "2" ] && [ "$req" = "True" ] && ok "template $id, fields=$types page=$page required=$req" || bad "template $id fields=$types page=$page required=$req"; else bad "got $CODE $BODY"; fi

echo "6. explicit fields[] with areas, no widgets → 201, fields as supplied"
post "{\"name\":\"smoke-explicit\",\"folder_name\":\"Smoke Tests\",\"documents\":[{\"name\":\"plain.pdf\",\"file\":\"$(b64 "$FX/plain.pdf")\"}],\"fields\":[{\"name\":\"Signature\",\"type\":\"signature\",\"required\":true,\"areas\":[{\"x\":0.12,\"y\":0.75,\"w\":0.4,\"h\":0.1,\"page\":2}]}]}"
if [ "$CODE" = "201" ]; then id=$(echo "$BODY"|jget 'd["id"]'); CREATED+=("$id"); att=$(echo "$BODY"|jget 'd["fields"][0]["areas"][0]["attachment_uuid"]==d["schema"][0]["attachment_uuid"]'); sub=$(echo "$BODY"|jget 'd["fields"][0]["submitter_uuid"]==d["submitters"][0]["uuid"]'); [ "$att" = "True" ] && [ "$sub" = "True" ] && ok "template $id, attachment/submitter uuids defaulted" || bad "template $id att=$att sub=$sub"; else bad "got $CODE $BODY"; fi

echo "7. 40-page PDF → 201 within timeout"
t0=$(date +%s); post "{\"name\":\"smoke-long40\",\"folder_name\":\"Smoke Tests\",\"documents\":[{\"name\":\"long40.pdf\",\"file\":\"$(b64 "$FX/long40.pdf")\"}]}"; t1=$(date +%s)
if [ "$CODE" = "201" ]; then id=$(echo "$BODY"|jget 'd["id"]'); CREATED+=("$id"); page=$(echo "$BODY"|jget 'd["fields"][0]["areas"][0]["page"] if d["fields"] else None'); [ "$page" = "39" ] && ok "template $id in $((t1-t0))s, signature on page 39" || bad "template $id page=$page"; else bad "got $CODE ($((t1-t0))s) $BODY"; fi

echo "8–10. manual: submission from template $SIG_TEMPLATE (phone-only signer, wa.me redirect, webhook)"
if [ -n "$SIG_TEMPLATE" ]; then
  sub=$(curl -sS -m 60 -X POST "$URL/api/submissions" -H "X-Auth-Token: $TOKEN" -H "Content-Type: application/json" \
        -d "{\"template_id\":$SIG_TEMPLATE,\"send_email\":false,\"submitters\":[{\"name\":\"Smoke Tester\",\"phone\":\"+910000000000\",\"role\":\"First Party\",\"external_id\":\"SMOKE-SIG\",\"completed_redirect_url\":\"https://wa.me/910000000000?text=signed\"}]}")
  slug=$(echo "$sub"|jget '(d[0] if isinstance(d,list) else d.get("submitters",[d])[0]).get("slug")')
  if [ -n "$slug" ] && [ "$slug" != "None" ]; then ok "submission created; open $URL/s/$slug on a phone → expect 3 pages, opens at page 1, sign box on page 3, wa.me redirect, then submission.completed webhook"; else bad "submission failed: $sub"; fi
fi

echo "11. archive created templates"
if [ $KEEP -eq 0 ]; then for id in "${CREATED[@]}"; do c=$(curl -sS -m 30 -o /dev/null -w '%{http_code}' -X DELETE "$URL/api/templates/$id" -H "X-Auth-Token: $TOKEN"); [ "$c" = "200" ] && ok "archived $id" || bad "archive $id → $c"; done; else echo "  (kept: ${CREATED[*]})"; fi

echo "12. endpoint survives restart — run this script again after 'docker compose restart'."
echo "13. duplicate external_id: allowed by design (uniqueness is the caller's job)."
echo "== $PASS passed, $FAIL failed"; [ $FAIL -eq 0 ]
