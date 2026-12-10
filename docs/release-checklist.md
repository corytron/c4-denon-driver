# Release checklist

How a RealAVR release is cut. The tooling is `tools/check.sh`,
`tools/build.sh` and `gh`; there is no release workflow.

## Tags

- A release is the tag `vX.Y` (for example `v1.0`), cut from `main`.
- A prerelease for testers is `vX.Y-beta.N` (for example `v1.0-beta.1`),
  marked as a prerelease on GitHub. **A tag never moves**: a fix is a new beta
  or a new release, never a re-tag.
- Every X.Y has a codename, kept by every beta and release of that X.Y, in
  `.github/codenames.json` (`"X.Y": "Name"`).

## Before the tag

1. `main` is green and every issue the release closes is merged.
2. `CHANGELOG.md`: the `## Unreleased` section lists what changes. Move it
   under a heading with the version, the codename and the date, and start a
   fresh empty `## Unreleased`. A release with nothing under `Unreleased` is
   not cut. Betas leave the changelog alone until the release.
3. `.github/codename-notes.json` has a blurb for this X.Y (`"X.Y": "..."`): one
   sentence saying what the name means in the show and, where it fits, how it
   ties to what the release changes. If the codename is missing from
   `.github/codenames.json`, add it first. This blurb is public; nothing
   about how names are chosen is.
4. `docs/status.md` and the Documentation tab describe what ships.
5. Run `tools/check.sh` and `tools/build.sh` on the commit to tag, and note the
   `Driver Version` the build carries (the git commit count).
6. If `<capabilities>` in `driver.xml` changed, say so in the notes: Composer
   asks "Restart Director?" and the controller must be rebooted from System
   Manager before the build loads.

## Cutting it

```
git tag vX.Y            # or vX.Y-beta.N
git push origin vX.Y
gh release create vX.Y --title "X.Y Name" \
  --notes "<the blurb from codename-notes.json>" --generate-notes \
  build/realavr_x2600h.c4z
```

Add `--prerelease` for a beta. The notes open with the blurb as their first
sentence; `--generate-notes` then adds the merged pull requests, grouped by
the categories of `.github/release.yml`. A beta's notes also say how to go
back to the stable release ("Going back").

## After it

1. Open the release page and check the `.c4z` is attached and downloads.
2. Install it on the controller in place through Composer Pro's Driver >
   "Add or Update Driver or Agent..." (never delete and re-add). Read back the
   device's `Driver Version` and `Connection`.
3. Update `docs/status.md` with what runs, and comment on every issue the
   release closed with the release and build number.
4. Check the repository's code-scanning and Dependabot pages for new alerts.
