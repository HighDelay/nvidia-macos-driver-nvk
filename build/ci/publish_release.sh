#!/bin/bash
set -euo pipefail
die() { echo "STOP: $*" >&2; exit 1; }

: "${GITHUB_REPOSITORY:?}" "${TAG:?}" "${CHANNEL:?}"
[[ $TAG =~ ^v[0-9]+(\.[0-9]+){1,2}-nvk$ ]] || die "unexpected release tag"
case $CHANNEL in
  preview) PRERELEASE=true LATEST=false ;;
  latest) PRERELEASE=false LATEST=true ;;
  *) die "channel must be preview or latest" ;;
esac
API=repos/$GITHUB_REPOSITORY
WORK=$(mktemp -d)
mkdir "$WORK/assets"
NEW=

cleanup() {
  [ -z "$NEW" ] || gh api -X DELETE "$API/releases/$NEW" || echo "unfinished draft $NEW was not removed" >&2
}
trap cleanup EXIT

gh api --paginate "$API/releases?per_page=100" --jq ".[] | select(.tag_name == \"$TAG\") | \"\(.id) \(.draft)\"" > "$WORK/releases"
[ "$(wc -l < "$WORK/releases")" -eq 1 ] || die "expected exactly one release for $TAG"
read -r OLD IS_DRAFT < "$WORK/releases"
[ "$IS_DRAFT" = true ] || die "$TAG is already published"
gh api "$API/releases/$OLD" > "$WORK/draft.json"
COMMIT=$(jq -r .target_commitish "$WORK/draft.json")
[[ $COMMIT =~ ^[0-9a-f]{40}$ ]] || die "the draft must target a full commit"
case $(gh api "$API/compare/main...$COMMIT" --jq .status) in
  behind|identical) ;;
  *) die "commit $COMMIT is not in main" ;;
esac
TAGGED=$(gh api "$API/commits/$TAG" --jq .sha) || die "push the tag first: git tag -a $TAG -m $TAG $COMMIT && git push origin $TAG"
[ "$TAGGED" = "$COMMIT" ] || die "$TAG does not point to the draft's commit $COMMIT"

jq -r '.assets[] | "\(.id) \(.name)"' "$WORK/draft.json" > "$WORK/list"
while read -r id name; do
  [[ $name =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "unexpected asset name"
  gh api -H 'Accept: application/octet-stream' "$API/releases/assets/$id" > "$WORK/assets/$name"
done < "$WORK/list"
[ -s "$WORK/assets/SHA256SUMS" ] || die "the draft has no SHA256SUMS"
(cd "$WORK/assets" && sha256sum --strict -c SHA256SUMS)
diff <(awk '{print $2}' "$WORK/assets/SHA256SUMS" | sort) <(cd "$WORK/assets" && find . -type f ! -name SHA256SUMS -printf '%f\n' | sort) \
  || die "SHA256SUMS does not cover exactly the uploaded archives"

jq --argjson prerelease "$PRERELEASE" \
  '{tag_name, name, body, draft: true, prerelease: $prerelease}' "$WORK/draft.json" > "$WORK/new.json"
CREATED=$(gh api -X POST "$API/releases" --input "$WORK/new.json" --jq .id) || die "the release could not be created"
NEW=$CREATED
while read -r _ name; do
  digest=$(gh api -X POST -H 'Content-Type: application/octet-stream' --input "$WORK/assets/$name" \
    "https://uploads.github.com/$API/releases/$NEW/assets?name=$name" --jq .digest)
  [ "$digest" = "sha256:$(sha256sum "$WORK/assets/$name" | cut -d' ' -f1)" ] || die "$name changed during the upload"
  echo "uploaded $name"
done < "$WORK/list"

gh api -X PATCH "$API/releases/$NEW" -F draft=false -F prerelease="$PRERELEASE" -f make_latest="$LATEST" \
  --jq '"published by \(.author.login): \(.html_url)"' | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
NEW=
gh api -X DELETE "$API/releases/$OLD"
