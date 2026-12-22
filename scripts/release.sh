#!/bin/zsh
# Ship a new version: build, sign (Developer ID), notarize, staple, sign the update (Sparkle EdDSA),
# write the appcast, then tag and publish a GitHub release that Tomm's updater picks up.
#
#   ./scripts/release.sh 0.3                  # release 0.3, notes = commit subjects since the last tag
#   ./scripts/release.sh 0.3 "Notes…"         # custom release notes (one line per bullet)
#   NO_PUBLISH=1 ./scripts/release.sh 0.3     # everything up to the notarized zip + appcast in dist/, no git/GitHub
#
# One-time setup (see README): Developer ID Application certificate in the keychain,
# `xcrun notarytool store-credentials tomm-notary …`, and the Sparkle key (`generate_keys --account tomm`).
set -e
cd "$(dirname "$0")/.."

V=${1:?usage: scripts/release.sh <version> [notes]}
NOTES=${2:-}
REPO=hamzstramgram/tomm
NOTARY_PROFILE=tomm-notary
SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin

[[ "$V" =~ '^[0-9]+(\.[0-9]+)*$' ]] || { echo "Version must look like 1.2 or 1.2.3"; exit 1; }
if [[ -z "$NO_PUBLISH" ]]; then
    [[ -z "$(git status --porcelain)" ]] || { echo "Commit or stash your changes first."; exit 1; }
    git rev-parse -q --verify "refs/tags/v$V" >/dev/null && { echo "Tag v$V already exists."; exit 1; }
fi
security find-identity -v -p codesigning | grep -q "Developer ID Application" \
    || { echo "No Developer ID Application certificate in the keychain."; exit 1; }

# Release notes: given, or the commit subjects since the previous tag
if [[ -z "$NOTES" ]]; then
    LAST=$(git describe --tags --abbrev=0 2>/dev/null || true)
    NOTES=$(git log --no-merges --format='%s' ${LAST:+$LAST..HEAD} | grep -v '^Release ' || true)
fi

echo "$V" > VERSION
swift package resolve >/dev/null
./build-app.sh

DIST=dist/$V
ZIP=$DIST/Tomm-$V.zip
rm -rf $DIST && mkdir -p $DIST
ditto -c -k --keepParent Tomm.app $ZIP

echo "→ Notarizing (usually 1–5 min)…"
xcrun notarytool submit $ZIP --keychain-profile $NOTARY_PROFILE --wait | tee $DIST/notary.log
grep -q "status: Accepted" $DIST/notary.log || {
    ID=$(sed -n 's/^ *id: //p' $DIST/notary.log | head -1)
    xcrun notarytool log "$ID" --keychain-profile $NOTARY_PROFILE
    exit 1
}
xcrun stapler staple Tomm.app
rm $ZIP && ditto -c -k --keepParent Tomm.app $ZIP   # re-zip with the stapled ticket
spctl --assess --type execute -vv Tomm.app

# Sparkle signature + one-item appcast (Sparkle only needs the latest version)
SIG=$($SPARKLE_BIN/sign_update --account tomm $ZIP)
HTML_NOTES=$(print -r -- "$NOTES" | sed -e '/^[[:space:]]*$/d' -e 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g' -e 's/^[-*] //' -e 's/.*/<li>&<\/li>/')
cat > $DIST/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Tomm</title>
    <item>
      <title>Version $V</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$V</sparkle:version>
      <sparkle:shortVersionString>$V</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <description><![CDATA[<ul>$HTML_NOTES</ul>]]></description>
      <enclosure url="https://github.com/$REPO/releases/download/v$V/Tomm-$V.zip" type="application/octet-stream" $SIG/>
    </item>
  </channel>
</rss>
XML
echo "✓ Notarized build and appcast in $DIST"

if [[ -n "$NO_PUBLISH" ]]; then
    git checkout -- VERSION 2>/dev/null || true
    exit 0
fi

git add VERSION
git diff --cached --quiet || git commit -q -m "Release $V"
git tag "v$V"
git push -q origin HEAD "v$V"
gh release create "v$V" $ZIP $DIST/appcast.xml -R $REPO --title "Tomm $V" --notes "$NOTES"
echo "✓ Released Tomm $V: https://github.com/$REPO/releases/tag/v$V"
