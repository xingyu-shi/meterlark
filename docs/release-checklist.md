# Release checks

Before publishing source or an app archive:

Develop source changes on a feature branch and merge through a PR under the
[contribution rules](../CONTRIBUTING.md). Release tags must point to commits
already merged into `main`.

1. Match the version and build in `Resources/Info.plist` to a dated version
   entry in `CHANGELOG.md`. Move completed changes out of `Unreleased`, keep
   historical entries, and update the download links in both README files.
2. Run `python3 scripts/check-public-content.py`. Review every finding. The
   check covers tracked source and non-ignored new files, rejects private
   addresses, personal paths, email addresses, unapproved URL hosts, common
   credential formats, and obsolete product identities.
3. Make an isolated clone containing only the branch and any new tags being
   published, without unrelated local refs. Run
   `gitleaks git <isolated-checkout> --log-opts=--all --redact=100` with
   [Gitleaks](https://github.com/gitleaks/gitleaks). A clean current tree does
   not establish that its history is clean. Investigate scanner findings
   without printing candidate secrets.
4. Use Xcode 27 or newer with macOS SDK 27 or newer, matching the `xcode-27`
   CI and release runner. This is a build requirement; the app still runs on
   macOS 14 or newer. Run `swift test -c release --build-system native`,
   `./scripts/package-app.sh`, then `./scripts/package-dmg.sh`. DMG creation
   requires Python 3.10+; its build dependencies are hash-pinned and isolated
   in `.build/dmg-venv`. The package script
   recreates its app bundle, validates the pinned reporting engine, checks
   signing and architecture, verifies the linked SDK version, and checks the ZIP archive.
   It uses the native build engine to avoid
   [SwiftPM's incorrect SDK stamp](https://github.com/swiftlang/swift-package-manager/issues/10696),
   which can change AppKit and SwiftUI behavior even when the source is unchanged.
   It also rejects SDKs older than 27: matching the selected SDK alone does
   not prevent an older toolchain from enabling compatibility appearance.
5. Inspect the archive for unintended plugins, local configuration, logs,
   credentials, personal metadata, and build paths. Examples use reserved
   domains and are distributed only as source templates. Open the DMG in Finder
   and check its two-icon layout and Applications drop target. Confirm the
   Retina background is sharp, instructions are fully visible, and the artwork
   file is hidden. Keep the artwork canvas and Finder icon coordinates aligned.
   The DMG script
   mounts the image and verifies the copied app's signature; avoid adding
   FinderInfo metadata to the signed app bundle.
6. Verify that the PR is merged into `main`, then verify the exact remote revision,
   its reachable branches and tags, and CI.
   Changing repository visibility is a separate publishing decision.
7. Create a new `v<version>` tag at that reviewed revision and push only that
   tag to `xingyu-shi/meterlark`. Do not push unrelated local tags or branches.
8. Configure the update-signing secret under the [app update procedure](app-updates.md).
   Pushing the tag runs the Release workflow on a single `xcode-27` runner
   inside the `release` environment. It validates the tag and `main`
   ancestry, runs the release tests, and only then imports signing secrets to
   sign with the Developer ID certificate, notarize and staple both the app and
   DMG, and create a draft GitHub Release with the exact versioned DMG and ZIP,
   each with a SHA-256 checksum file naming its artifact, and a signed
   `appcast.xml`.
   Keep the signing secrets in the `release`
   environment, limited to `v*` tags with a required reviewer. Replace the
   generated notes with user-facing notes from the
   versioned changelog, then publish the draft.
   Verify that the release is published, is marked latest when appropriate,
   and that its downloadable ZIP matches the local checksum. Verify the signed
   feed through the stable latest-release download URL. A pushed commit or tag
   alone does not publish a GitHub Release. When restoring historical
   notes, do not invent old release assets or publish unaudited old refs.

CI runs the `public-content` job (the source-content check, update feed
metadata tests, and a checksum-verified Gitleaks scan) on `ubuntu-latest` for
pull requests and `main` pushes with a read-only repository token. The
`xcode-27` test and packaging job runs on pull requests that modify
non-documentation files (and on demand via `workflow_dispatch`), avoiding a
second macOS runner queue on `main` merge commits. Add a public URL host to the
checker only after reviewing why the source needs it.

Deleting a file leaves it in prior commits and tags. Replacing Git history
does not erase old clones, downloads, cached views, or copies held elsewhere.
If a live credential was exposed, revoke it through its issuer; deleting Git
references is not a replacement for revocation.
