#!/usr/bin/env bash
# Upload the release in dist/updates to the Cloudflare R2 bucket behind app.heyvedu.com.
set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck source=scripts/release-common.sh
source scripts/release-common.sh

usage() {
  cat <<'USAGE'
Usage: ./scripts/publish.sh [--dry-run | --check] [--config PATH]

Uploads the signed release in dist/updates: the DMG first, then appcast.xml once the DMG
downloads correctly. Installed apps update as soon as appcast.xml is live.
--dry-run: run every check against the release and the bucket, but upload nothing.
--check: only check the R2 settings and that the bucket can be reached.
--config: source a trusted shell configuration file instead of Config/release.env.
USAGE
}

mode=publish
config=Config/release.env
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) mode=dry-run; shift ;;
    --check) mode=check; shift ;;
    --config)
      [[ $# -ge 2 ]] || fail "--config needs a path"
      config="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; fail "Unknown argument: $1" ;;
  esac
done

[[ -f "$config" ]] || fail "Copy Config/release.env.example to $config and fill in the R2 settings."
# shellcheck disable=SC1090
source "$config"
[[ "${R2_ENDPOINT:-}" == http*://* && "$R2_ENDPOINT" != *YOUR_* ]] \
  || fail "Set R2_ENDPOINT in $config to the bucket's S3 API address (docs/RELEASING.md, \"Publish the update\")."
[[ -n "${R2_BUCKET:-}" ]] || fail "Set R2_BUCKET in $config."
[[ -n "${R2_PROFILE:-}" ]] || fail "Set R2_PROFILE in $config to the AWS CLI profile with your R2 keys."
command -v aws >/dev/null || fail "Install the AWS CLI: brew install awscli"

# Cloudflare shows the address with the bucket name on the end; the CLI wants it without.
endpoint="${R2_ENDPOINT%/}"
endpoint="${endpoint%/"$R2_BUCKET"}"
# R2 does not support every checksum that newer AWS CLI versions add by default.
export AWS_REQUEST_CHECKSUM_CALCULATION=when_required
export AWS_RESPONSE_CHECKSUM_VALIDATION=when_required
r2() { aws --profile "$R2_PROFILE" --endpoint-url "$endpoint" --region auto --no-cli-pager s3api "$@"; }

r2 list-objects-v2 --bucket "$R2_BUCKET" --prefix updates/ --max-items 1 >/dev/null \
  || fail "Could not list $R2_BUCKET with the AWS CLI profile \"$R2_PROFILE\"."
if [[ "$mode" == check ]]; then
  echo "R2 bucket $R2_BUCKET is reachable."
  exit 0
fi

appcast=dist/updates/appcast.xml
[[ -f "$appcast" ]] || fail "No release in dist/updates. Run ./scripts/release.sh first."
feed_url="$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' Config/Info.plist)"
base_url="${feed_url%/*}"
version="$(feed_version < "$appcast")"
[[ "$version" =~ ^[0-9]{2}\.[0-9]{2}\.[0-9]{4}$ ]] || fail "Unexpected version in $appcast: ${version:-none}"
name="HeyVedu-$version-arm64.dmg"
dmg="dist/updates/$name"
[[ -f "$dmg" ]] || fail "$appcast names version $version, but $dmg is missing."
enclosure="$(/usr/bin/grep '<enclosure ' "$appcast")" || fail "$appcast has no download."
[[ "$enclosure" == *"url=\"$base_url/$name\""* ]] || fail "$appcast does not point to $base_url/$name."
signature="$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' <<< "$enclosure")"
[[ -n "$signature" ]] || fail "$appcast has no signature for the DMG."

# Installed apps reject a feed or DMG whose signature is wrong, so check both before uploading.
sign_update="$PWD/build/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update"
[[ -x "$sign_update" ]] || fail "Sparkle's tools are missing. Run ./scripts/release.sh first."
"$sign_update" --verify "$appcast" >/dev/null || fail "The signature of $appcast is not valid."
"$sign_update" --verify "$dmg" "$signature" >/dev/null || fail "The signature of $dmg is not valid."
xcrun stapler validate "$dmg" >/dev/null || fail "$dmg is not notarized."

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Never publish an older release over a newer one: read the live feed from the bucket itself.
object_exists() {
  local found
  found="$(r2 list-objects-v2 --bucket "$R2_BUCKET" --prefix "$1" \
    --query "Contents[?Key=='$1'] | [0].Key" --output text)" || fail "Could not look up $1 in $R2_BUCKET."
  [[ "$found" == "$1" ]]
}
live=
if object_exists updates/appcast.xml; then
  r2 get-object --bucket "$R2_BUCKET" --key updates/appcast.xml "$work/live.xml" >/dev/null \
    || fail "Could not read the live appcast."
  live="$(feed_version < "$work/live.xml")"
  [[ -n "$live" ]] || fail "The live appcast has no version; check it in the bucket."
  if cmp -s "$appcast" "$work/live.xml"; then
    echo "HeyVedu $version is already published."
    exit 0
  fi
  version_gt "$version" "$live" \
    || fail "The live release ($live) is not older than this one ($version). Build a new release first."
fi
echo "Publishing HeyVedu $version (live release: ${live:-none})"

upload_dmg=true
if object_exists "updates/$name"; then
  r2 get-object --bucket "$R2_BUCKET" --key "updates/$name" "$work/existing.dmg" >/dev/null \
    || fail "Could not read updates/$name."
  # A published DMG may already have been downloaded, so never replace it with different contents.
  cmp -s "$dmg" "$work/existing.dmg" \
    || fail "The bucket already has a different updates/$name. Build a new release instead."
  upload_dmg=false
  echo "$name is already in the bucket."
fi

if [[ "$mode" == dry-run ]]; then
  ! $upload_dmg || echo "Would upload updates/$name"
  echo "Would upload updates/appcast.xml"
  echo "Dry run: nothing was uploaded."
  exit 0
fi

# Waits until the public address serves exactly the given local file.
wait_until_public() {
  local file="$1" url="$2" attempt
  for attempt in 1 2 3 4 5 6; do
    if curl -fsSL --max-time 600 -o "$work/public" "$url" && cmp -s "$file" "$work/public"; then
      return 0
    fi
    [[ "$attempt" == 6 ]] || sleep 10
  done
  return 1
}

if $upload_dmg; then
  echo "Uploading $name..."
  r2 put-object --bucket "$R2_BUCKET" --key "updates/$name" --body "$dmg" \
    --content-type application/x-apple-diskimage --if-none-match '*' >/dev/null \
    || fail "Uploading $name failed. The live release is unchanged; run this script again."
fi
wait_until_public "$dmg" "$base_url/$name" \
  || fail "$base_url/$name does not serve the uploaded DMG. appcast.xml was not uploaded, so the live release is unchanged."

echo "Uploading appcast.xml..."
r2 put-object --bucket "$R2_BUCKET" --key updates/appcast.xml --body "$appcast" \
  --content-type 'text/xml; charset=utf-8' --cache-control no-cache >/dev/null \
  || fail "Uploading appcast.xml failed. Run this script again."
wait_until_public "$appcast" "$feed_url" \
  || fail "appcast.xml was uploaded, but $feed_url does not serve it yet. Check it by hand."
echo "Published HeyVedu $version. Installed apps and the website now use it."
