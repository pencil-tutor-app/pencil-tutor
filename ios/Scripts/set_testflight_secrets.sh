#!/bin/sh
# Puts the App Store Connect API key and team id into the GitHub repository secrets the testflight workflow reads.
# Values are never printed. Run once, after creating the key (docs/testflight.md, step 4):
#   ios/Scripts/set_testflight_secrets.sh ~/Downloads/AuthKey_ABC123XYZ9.p8 <issuer id> <team id>
set -eu
if [ "$#" -ne 3 ]; then
  echo "usage: $0 <AuthKey_KEYID.p8> <issuer id> <team id>" >&2
  exit 2
fi
KEY_FILE=$1
ISSUER_ID=$2
TEAM_ID=$3
REPO=pencil-tutor-app/pencil-tutor
KEY_ID=$(basename "$KEY_FILE" .p8 | sed 's/^AuthKey_//')
if ! head -n 1 "$KEY_FILE" | grep -q "BEGIN PRIVATE KEY"; then
  echo "refused: $KEY_FILE does not look like an App Store Connect .p8 key" >&2
  exit 1
fi
gh secret set ASC_KEY_P8 -R "$REPO" < "$KEY_FILE"
printf '%s' "$KEY_ID" | gh secret set ASC_KEY_ID -R "$REPO"
printf '%s' "$ISSUER_ID" | gh secret set ASC_ISSUER_ID -R "$REPO"
printf '%s' "$TEAM_ID" | gh secret set APPLE_TEAM_ID -R "$REPO"
echo "set on $REPO (values not shown): ASC_KEY_P8 ($(wc -c < "$KEY_FILE" | tr -d ' ') bytes), ASC_KEY_ID (${#KEY_ID} chars), ASC_ISSUER_ID, APPLE_TEAM_ID"
echo "next: gh workflow run testflight.yml -R $REPO --ref main"
