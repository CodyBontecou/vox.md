#!/usr/bin/env bash
set -euo pipefail

script_dir=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
release_root=${PLAY_RELEASE_ROOT:-"$script_dir/.."}
cd "$release_root"
# shellcheck source=google-play-phone-policy.sh
source "${PLAY_PHONE_POLICY_PATH:-$script_dir/google-play-phone-policy.sh}"

key=${PLAY_CONSOLE_KEY_PATH:-}
token=${PLAY_ACCESS_TOKEN:-}
package=${PLAY_PACKAGE_NAME:-md.vox.android}
# The phone and Wear bundles share md.vox.android. Wear uploads go to Play's Wear form-factor track,
# whose API name carries the "wear:" prefix.
form_factor=${PLAY_FORM_FACTOR:-phone}
case "$form_factor" in
  phone) label=Phone; internal_track=internal; default_aab=app/build/outputs/bundle/release/app-release.aab ;;
  wear) label=Wear; internal_track=wear:internal; default_aab=wear/build/outputs/bundle/release/wear-release.aab ;;
  *) printf 'Play upload: unsupported PLAY_FORM_FACTOR: %s\n' "$form_factor" >&2; exit 1 ;;
esac
track=${PHONE_PLAY_TRACK:-$internal_track}
release_status=${PLAY_RELEASE_STATUS:-completed}
version_code=${PHONE_VERSION_CODE:-}
aab=${PHONE_AAB:-$default_aab}
locale=${PLAY_LISTING_LOCALE:-en-US}
release_notes=${PLAY_RELEASE_NOTES:-play-console/listing/$locale/release-notes/$locale/default.txt}
confirmation=${CONFIRM_PLAY_PHONE_UPLOAD:-}
expected_confirmation="$package:$track:$version_code"
receipt=${PLAY_UPLOAD_RECEIPT_PATH:-}

fail() { printf '%s Play upload: %s\n' "$label" "$*" >&2; exit 1; }
play_http_error() {
  local stage=$1 status=$2 response_file=$3 detail
  detail=$(jq -r '
    if (.error | type) == "object" then
      [(.error.status // empty), (.error.errors[0].reason // empty), (.error.message // empty)]
      | map(select(type == "string" and length > 0)) | join(": ")
    elif (.error | type) == "string" then
      [(.error // empty), (.error_description // empty)]
      | map(select(type == "string" and length > 0)) | join(": ")
    else empty end
  ' "$response_file" 2>/dev/null || true)
  detail=$(printf '%s' "$detail" | tr '\r\n\t' '   ' | cut -c1-500)
  [[ -n "$detail" ]] || detail='no structured error detail'
  printf '%s Play upload: %s failed (HTTP %s): %s\n' "$label" "$stage" "${status:-000}" "$detail" >&2
}

[[ -n "$token" || ( -n "$key" && -r "$key" ) ]] \
  || fail 'PLAY_ACCESS_TOKEN or a readable PLAY_CONSOLE_KEY_PATH is required'
play_assert_version_code "$form_factor" "$version_code" || exit 1
[[ "$track" == "$internal_track" ]] || fail "the release workflow may upload only to the $internal_track track"
[[ "$confirmation" == "$expected_confirmation" ]] || fail "set CONFIRM_PLAY_PHONE_UPLOAD=$expected_confirmation"
[[ -f "$aab" ]] || fail "$label AAB is missing: $aab"
[[ -s "$release_notes" ]] || fail "release notes are missing: $release_notes"
for command in curl jq sha256sum; do command -v "$command" >/dev/null || fail "$command is required"; done
[[ -n "$token" ]] || command -v openssl >/dev/null || fail 'openssl is required for service-account JSON authentication'

base64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
private_key=''
work=$(mktemp -d)
edit_id=''
committed=false
api="https://androidpublisher.googleapis.com/androidpublisher/v3/applications/$package"
upload_api="https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/$package"
cleanup() {
  [[ -z "$private_key" ]] || rm -f "$private_key"
  rm -rf "$work"
  if [[ -n "$edit_id" && "$committed" != true && -n ${token:-} ]]; then
    curl -fsS --retry 2 -X DELETE -H "Authorization: Bearer $token" \
      "$api/edits/$edit_id" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

if [[ -z "$token" ]]; then
  private_key=$(mktemp)
  jq -er .private_key "$key" >"$private_key"
  chmod 600 "$private_key"
  now=$(date +%s)
  header=$(printf '%s' '{"alg":"RS256","typ":"JWT"}' | base64url)
  claims=$(jq -nc \
    --arg iss "$(jq -er .client_email "$key")" \
    --arg aud "$(jq -er .token_uri "$key")" \
    --argjson iat "$now" \
    '{iss:$iss,scope:"https://www.googleapis.com/auth/androidpublisher",aud:$aud,iat:$iat,exp:($iat+1200)}' | base64url)
  signature=$(printf '%s' "$header.$claims" | openssl dgst -sha256 -sign "$private_key" | base64url)
  set +e
  token_http=$(curl --fail-with-body --retry 3 --retry-all-errors --max-time 30 -sS \
    --output "$work/oauth-token.json" --write-out '%{http_code}' \
    --data-urlencode "assertion=$header.$claims.$signature" \
    --data-urlencode 'grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer' \
    "$(jq -er .token_uri "$key")")
  token_exit=$?
  set -e
  if [[ $token_exit -ne 0 || ! "$token_http" =~ ^2[0-9][0-9]$ ]]; then
    play_http_error 'OAuth token exchange' "$token_http" "$work/oauth-token.json"
    fail 'Google OAuth authentication failed before any Play request'
  fi
  token=$(jq -er .access_token "$work/oauth-token.json") \
    || fail 'Google OAuth response omitted access_token'
fi
auth=(-H "Authorization: Bearer $token")

track_contains_code() {
  local path=$1 code=$2
  jq -e --argjson code "$code" '
    any(.releases[]?; any(.activeArtifacts[]?; (.versionCode | tonumber) == $code))
  ' "$path" >/dev/null
}

# A rerun after a lost workflow response must not consume or re-upload a versionCode. Reconcile the
# exact immutable code first. The initial workflow's retained pre-mutation intent binds its AAB hash.
encoded_track=${track//:/%3A}
set +e
preflight_http=$(curl --fail-with-body --retry 2 --retry-all-errors --max-time 30 -sS \
  "${auth[@]}" "$api/tracks/$encoded_track/releases" -o "$work/track-before.json" \
  --write-out '%{http_code}')
preflight_exit=$?
set -e
if [[ $preflight_exit -ne 0 || ! "$preflight_http" =~ ^2[0-9][0-9]$ ]]; then
  play_http_error 'preflight track query' "$preflight_http" "$work/track-before.json"
  fail 'refusing to create a Play edit without an exact-track reconciliation result'
fi
if track_contains_code "$work/track-before.json" "$version_code"; then
  if [[ -n "$receipt" ]]; then
    mkdir -p "$(dirname "$receipt")"
    jq -n --argjson code "$version_code" --arg track "$track" \
      --arg aabSha256 "$(sha256sum "$aab" | awk '{print $1}')" \
      --arg reconciledAt "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      '{schemaVersion:1,versionCode:$code,track:$track,aabSha256:$aabSha256,
        editCommitted:true,commitResponseReceived:false,reconciledExisting:true,
        verifiedAtUtc:$reconciledAt}' >"$receipt"
  fi
  printf '%s %s is already active on %s; reconciled without another upload.\n' "$label" "$version_code" "$track"
  exit 0
fi

set +e
edit_http=$(curl --fail-with-body --retry 3 --retry-all-errors --max-time 30 -sS \
  -X POST "${auth[@]}" -H 'Content-Type: application/json' -d '{}' "$api/edits" \
  -o "$work/edit-create.json" --write-out '%{http_code}')
edit_exit=$?
set -e
if [[ $edit_exit -ne 0 || ! "$edit_http" =~ ^2[0-9][0-9]$ ]]; then
  play_http_error 'Play edit creation' "$edit_http" "$work/edit-create.json"
  fail 'Play edit was not created; no bundle upload or commit was attempted'
fi
edit_id=$(jq -er .id "$work/edit-create.json") || fail 'Play edit response omitted id'

# Bundle upload is a mutating POST. Send it once, retain the bounded response for diagnostics, and
# delete the uncommitted edit on every rejection or transport failure instead of blindly retrying.
set +e
bundle_http=$(curl --fail-with-body --max-time 300 -sS \
  -X POST "${auth[@]}" -H 'Content-Type: application/octet-stream' --data-binary "@$aab" \
  "$upload_api/edits/$edit_id/bundles?uploadType=media" \
  -o "$work/bundle-upload.json" --write-out '%{http_code}')
bundle_exit=$?
set -e
if [[ $bundle_exit -ne 0 || ! "$bundle_http" =~ ^2[0-9][0-9]$ ]]; then
  play_http_error "$label bundle upload" "$bundle_http" "$work/bundle-upload.json"
  if [[ $bundle_exit -eq 22 ]]; then
    fail "Play definitively rejected the $label bundle; the uncommitted edit will be deleted"
  fi
  fail "$label bundle upload response was lost; the uncommitted edit will be deleted before recovery"
fi
actual=$(jq -er '.versionCode | tostring' "$work/bundle-upload.json") \
  || fail "$label bundle upload response omitted versionCode"
[[ "$actual" == "$version_code" ]] || fail "$aab uploaded unexpected versionCode $actual"

release_payload=$(play_phone_release_payload "$version_code" "$release_status" "$locale" "$release_notes" "$form_factor")
curl --fail-with-body --retry 3 --retry-all-errors --max-time 30 -sS \
  -X PUT "${auth[@]}" -H 'Content-Type: application/json' --data "$release_payload" \
  "$api/edits/$edit_id/tracks/$encoded_track" >"$work/track-update.json"
play_phone_validate_track_response "$work/track-update.json" "$version_code" "$release_status" \
  || fail "$track update response did not contain only versionCode $version_code"

# While the app has changes Google rejected, or changes waiting in Publishing overview, Play refuses to
# validate an edit that would be sent for review on its own, and says to set changesNotSentForReview=true.
# :validate doesn't accept that parameter (only :commit does), so on that refusal the edit is committed
# with it, and Play checks the edit as part of that commit. The change then waits in Play Console >
# Publishing overview until someone sends it for review there; the run says so.
not_sent_for_review=false
validation_response=$(curl -sS --max-time 30 -w '\n%{http_code}' "${auth[@]}" \
  -X POST -H 'Content-Type: application/json' -d '' "$api/edits/$edit_id:validate")
validation_http=$(printf '%s' "$validation_response" | tail -n 1)
validation_body=$(printf '%s' "$validation_response" | sed '$d')
validation_errors=$(printf '%s' "$validation_body" \
  | jq -r '(.error.message // .errorMessage // empty)' 2>/dev/null || true)
if [[ "$validation_errors" == *"query parameter changesNotSentForReview"* ]]; then
  echo "::warning::$label: Play can't send this change for review automatically; committing it as not sent for review. Send it from Play Console > Publishing overview."
  not_sent_for_review=true
  validation_http=200
  validation_errors=''
fi
if [[ "$validation_http" != 200 || -n "$validation_errors" ]]; then
  fail "Play rejected the $label edit at validation: $validation_errors${validation_body:+ ($validation_body)}"
fi

# The edit commit is non-idempotent: issue it exactly once. A lost transport response is reconciled
# against the exact committed track instead of retrying the POST.
commit_response_received=true
set +e
curl --fail-with-body --max-time 30 -sS \
  -X POST "${auth[@]}" -H 'Content-Type: application/json' \
  "$api/edits/$edit_id:commit?changesNotSentForReview=$not_sent_for_review&changesInReviewBehavior=ERROR_IF_IN_REVIEW" \
  --data '' -o "$work/commit-response.json"
commit_exit_code=$?
set -e
commit_message=''
if [[ $commit_exit_code -eq 22 ]]; then
  commit_message=$(jq -r '.error.message // .errorMessage // ""' "$work/commit-response.json" 2>/dev/null || true)
fi
# The same refusal can come at commit even after validation passed. That 400 committed nothing, so
# committing again once that way is safe.
if [[ $commit_exit_code -eq 22 && "$commit_message" == *"query parameter changesNotSentForReview"* ]] && ! $not_sent_for_review; then
  echo "::warning::$label: Play can't send this change for review automatically; committing it as not sent for review. Send it from Play Console > Publishing overview."
  not_sent_for_review=true
  set +e
  curl --fail-with-body --max-time 30 -sS \
    -X POST "${auth[@]}" -H 'Content-Type: application/json' \
    "$api/edits/$edit_id:commit?changesNotSentForReview=true&changesInReviewBehavior=ERROR_IF_IN_REVIEW" \
    --data '' -o "$work/commit-response.json"
  commit_exit_code=$?
  set -e
fi
if [[ $commit_exit_code -eq 22 ]]; then
  jq -r '.error.message // .errorMessage // "(no body)"' "$work/commit-response.json" >&2 2>/dev/null || true
  fail "$label Play commit received a definite HTTP rejection; reconciliation is forbidden"
elif [[ $commit_exit_code -ne 0 ]]; then
  commit_response_received=false
fi

commit_visible=false
# A change committed as not sent for review isn't active on the track until it is sent from Play
# Console, so the track can't show it yet; Play's 2xx commit response naming this edit is the proof.
if $not_sent_for_review && $commit_response_received \
    && jq -e --arg id "$edit_id" '.id == $id' "$work/commit-response.json" >/dev/null 2>&1; then
  commit_visible=true
  echo "::warning::$label $version_code is committed but not active on $track until it is sent for review."
fi
for _ in $(seq 1 20); do
  $commit_visible && break
  if curl --fail-with-body --retry 2 --retry-all-errors --max-time 30 -sS "${auth[@]}" \
      "$api/tracks/$encoded_track/releases" -o "$work/track-after.json" \
    && track_contains_code "$work/track-after.json" "$version_code"; then
    commit_visible=true
    break
  fi
  sleep 5
done
$commit_visible || fail "$label Play commit response/postcondition is absent; edit was not proven committed"
committed=true
if $not_sent_for_review && [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  printf '> [!WARNING]\n> %s %s (%s) was committed to Play but **not sent for review**: send it from Play Console > Publishing overview.\n\n' \
    "$label" "$version_code" "$track" >>"$GITHUB_STEP_SUMMARY"
fi

if [[ -n "$receipt" ]]; then
  mkdir -p "$(dirname "$receipt")"
  jq -n --arg edit "$edit_id" --argjson code "$version_code" --arg track "$track" \
    --arg aabSha256 "$(sha256sum "$aab" | awk '{print $1}')" \
    --argjson response "$commit_response_received" \
    --arg completedAt "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{
      schemaVersion:1,versionCode:$code,track:$track,aabSha256:$aabSha256,
      playEditId:$edit,editCommitted:true,commitResponseReceived:$response,
      reconciledExisting:false,verifiedAtUtc:$completedAt
    }' >"$receipt"
fi
printf 'Uploaded %s %s to %s in one Play edit (commit response received: %s).\n' \
  "$label" "$version_code" "$track" "$commit_response_received"
