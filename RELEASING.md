# Releasing Media Cleanup

## 1. Bump the version

Edit `VERSION`, for example `1.2.1`. Then commit and tag it:

```bash
git commit -am "Release 1.2.1"
git tag v1.2.1
git push && git push --tags
```

## 2. Build the release zip

```bash
macapp/build.sh --release
```

This produces three things:
- `dist/MediaCleanup-<version>.zip`: a universal app (arm64 + x86_64)
- the zip's sha256
- `packaging/homebrew/media-cleanup.rb`: the cask, filled in from `media-cleanup.rb.in`

## 3. Publish the GitHub release

```bash
gh release create v1.2.1 dist/MediaCleanup-1.2.1.zip --title "Media Cleanup 1.2.1" --notes "…"
```

## 4. Update the tap

The tap lives at `github.com/mrkivan/homebrew-tap`, with the cask at `Casks/media-cleanup.rb`:

```bash
cp packaging/homebrew/media-cleanup.rb ../homebrew-tap/Casks/
cd ../homebrew-tap
git commit -am "media-cleanup 1.2.1"
git push
```

Then test it:

```bash
brew update && brew upgrade --cask media-cleanup
brew audit --cask --strict mrkivan/tap/media-cleanup
```

## Getting into the official homebrew/cask

Two requirements, both still open:

1. **Signed and notarized.** Join the Apple Developer Program, then:

   ```bash
   SIGN_IDENTITY="Developer ID Application: <Name> (<TEAMID>)" macapp/build.sh --release
   xcrun notarytool submit dist/MediaCleanup-<v>.zip --keychain-profile <profile> --wait
   ```

   Then staple the ticket to the app and re-zip it:
   - run `xcrun stapler staple "macapp/build/Media Cleanup.app"`
   - re-zip with `ditto`
   - update the sha256

   Since Homebrew 5, official casks must pass Gatekeeper.

2. **Notability.** The repo must pass Homebrew's automatic popularity check. Submitting your own app needs noticeably more GitHub stars, forks and watchers than when someone else submits it.

Once both are met, remove the "not notarized" caveat from the cask and open a PR to `Homebrew/homebrew-cask`.
