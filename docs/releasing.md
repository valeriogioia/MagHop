# Releasing MagHop

This page describes how a new version of MagHop reaches TestFlight and the App Store: who decides, how versions are numbered, and the steps of a release. `tools/release.py` does the repository part (version, build number, changelog, commit and tag). It never pushes and never uploads a build.

For the build settings, the archive commands and the upload, see [Release builds and TestFlight](../TECHNICAL.md#release-builds-and-testflight) in TECHNICAL.md. For the App Store compliance answers, see [compliance.md](compliance.md).

## Who decides

The maintainer decides when to release, and runs every step on this page. Contributors and automated agents do not start a release, raise the version, or create a release tag. A contributor who needs a release can ask for one in an issue.

## When to release

There is no fixed schedule. Every two weeks, run `tools/release.py status` to see what is waiting, and release when all three are true:

1. **There is something worth releasing.** At least one change that users can see, or a fix for a problem that users actually meet.
2. **The build has been used.** The Release build has run on a real iPhone for a couple of days without a serious problem.
3. **No known blocking problem.** No crash, no data loss, no message that fails to arrive, no security problem.

Two exceptions:

- **Release at once** for a fix to a security or data-loss problem. Put only that fix in the release.
- **Wait longer** after a large or risky change, such as a rewrite of message transfers. Keep it in TestFlight for a few more days first.

Releasing more often than every one or two weeks sends users too many updates. Releasing less often than every two months makes each release large and harder to check.

## Versions and build numbers

Both numbers live in `App/Version.xcconfig`.

- **Version** (`MARKETING_VERSION`) is what users see. It has three numbers, for example 1.2.0:
  - the first changes for a major change in the app;
  - the second changes when a release adds features;
  - the third changes when a release only fixes problems.
- **Build number** (`CURRENT_PROJECT_VERSION`) identifies one upload to App Store Connect. `tools/release.py` raises it by one for every upload and never lowers it, so a build number is never used twice.
- Versions stay at 0.x during TestFlight testing. The first App Store release is 1.0.0.
- The release tag is `v` followed by the version, for example `v1.2.0`.

## iPhone, iPad and Mac

MagHop is one app on three kinds of device, built from the same code, so the whole repository has one version number.

- **iPhone and iPad are the same app.** One upload to App Store Connect contains both, so they always share the version and the build number.
- **The Mac app is a twin.** It reuses the same code but has its own build and its own upload in App Store Connect. It takes the same version number, so "MagHop 1.2.0" means the same code on every device.
- **One version file.** `App/Version.xcconfig` is read by both the iOS and the Mac app. `tools/release.py` sets the version once for all of them.
- **One tag per release.** `v1.2.0` is the exact source of every edition of 1.2.0.
- **One changelog.** When a change applies to one kind of device only, start its entry with the device, for example "Mac: …" or "iPad: …".
- **One build number counter.** The build number rises by one for every upload, whichever app is uploaded, so a number is never used twice.

When only one platform needs a fix, release a new version for all of them anyway, for example 1.2.1, and upload only the app that needs it. The others stay at 1.2.0 until they need an update. The version number only rises, so two different sources never share a number.

## The changelog

`CHANGELOG.md` starts with an `## Unreleased` section. Every change adds its entry there, as a `### ` heading with a short description.

When a release starts, `tools/release.py prepare` moves those entries under a new heading with the version and the date, and leaves `## Unreleased` empty for the next changes:

```text
## Unreleased

## 1.2.0 - 2027-01-15

### Chats search finds messages in every chat
```

The section of a version is also its release notes: `tools/release.py notes` prints it for the GitHub release, and it is the source for the "What's New" text in App Store Connect.

## Steps of a release

Run the commands from the repository root, on `main`, with a clean working tree.

1. **Stop adding features.** From now until the release, `main` takes only fixes.
2. **Check what is waiting.**

   ```bash
   tools/release.py status
   ```

3. **Prepare the release.** This sets the version, raises the build number, moves the changelog entries and commits. Add `--dry-run` first to see the changes without writing them.

   ```bash
   tools/release.py prepare 1.2.0
   ```

4. **Verify.** Run `swift build` and `swift test`, then install the Release build on an iPhone and try the changes of this release.
5. **Archive and upload** the build to App Store Connect, as described in [TECHNICAL.md](../TECHNICAL.md#release-builds-and-testflight), check the push entitlement of both apps as described there, and add it to a TestFlight group. Upload the iOS app (iPhone and iPad) and the Mac app separately, from the same commit.
6. **Test in TestFlight** for a few days.
7. **If a fix is needed,** commit it with its changelog entry under `## Unreleased`, then raise the build number. This also moves the new entry under the version being released. Then repeat steps 4 to 6.

   ```bash
   tools/release.py build
   ```

8. **Submit for review** in App Store Connect, with the "What's New" text taken from `tools/release.py notes`. Choose manual release, so the version goes out when you decide.
9. **Tag the commit that ships.** When Apple approves the build, tag the commit it was built from. If `main` has moved on since, name that commit with `--commit`.

   ```bash
   tools/release.py tag
   ```

10. **Publish the source.** Push the branch and the tag, then create the GitHub release. `tools/release.py tag` prints both commands:

    ```bash
    git push origin main v1.2.0
    ```

    ```bash
    tools/release.py notes 1.2.0 | gh release create v1.2.0 --title 'MagHop 1.2.0' --notes-file -
    ```

11. **Release the version** in App Store Connect. Prefer a phased release, so a serious problem reaches few users first.
12. **Watch the first days:** crash reports in Xcode's Organizer, reports sent from the app, and the support mailbox.

## The release with Instant notifications

These steps happen once, with the first version that has Instant notifications. Only iPhone and iPad have them.

Before the upload:

- **Push Notifications** is on for the App ID `com.valeriogioia.maghop`. That made the older provisioning profiles invalid; Xcode makes new ones with `-allowProvisioningUpdates`. The Mac app needs new ones too, but has no push entitlement.
- The service runs and has a production key for the App Store and TestFlight. Its own repository describes the health check.
- The exported iPhone app says `aps-environment` = `production`, and the Mac app has no such entry (see [TECHNICAL.md](../TECHNICAL.md#release-builds-and-testflight)). With `development`, or without the entry, no alert would ever arrive.

In TestFlight, which uses the same service and the same Apple environment as the App Store:

- An update shows **Get messages sooner** once, over the chats. A new installation shows it after the setup.
- A message that waits on the MagHop inbox rings while MagHop is closed, on Wi-Fi and on mobile data. A receipt, a reaction, a profile photo and a status do not ring, when the sender has the feature on too.
- With the switch off, or after **Delete identity**, nothing rings anymore.

With the submission:

- **Notes for App Review** say what the feature sends, and that the Mac app does not have it. Bring the notes of `store/listing.md` up to date first: they were written without push.

On the day of the release, in this order:

1. Publish the new privacy policy (`https://maghop.app/privacy/`).
2. Publish the new App Privacy answers in App Store Connect ([compliance.md](compliance.md#tracking-and-collected-data)).
3. Release the version.

To take the feature back, release a version whose `InstantNotificationEnvironment.isReleased` is false. It sends nothing at all, so it also removes no link: stop the service and delete its links too.

## Publishing the source

MagHop is licensed under the GNU General Public License with an additional permission for app stores (see [LICENSE-EXCEPTION](../LICENSE-EXCEPTION)). That permission has two conditions, and every release must meet both:

- **The exact source of each version in the App Store is public.** This is what the release tag is for. Push the tag before the version is released (step 10 comes before step 11), and never move or delete a release tag.
- **Users are told where to find the source.** The app names the source repository and the license at the top of **Settings → Licenses** (**Help → Licenses** on the Mac). The App Store description does not, so this screen alone meets the condition: check it in the build before every submission.

## Urgent fixes

When a released version needs a fix and `main` already holds work that is not ready:

1. Create a branch from the release tag:

   ```bash
   git switch -c release/1.2 v1.2.0
   ```

2. Commit the fix there, with its changelog entry under `## Unreleased`.
3. Run `tools/release.py prepare 1.2.1`, then follow the steps of a release from step 4 on that branch. The script accepts `main` and `release/*` branches.
4. Bring the fix and its changelog entry back to `main`, so the next release keeps it.

A fix release can have a lower build number than a newer version being tested from `main`. App Store Connect accepts that, because build numbers only have to rise within one version.

## The first public release

These steps happen once, before the first App Store release:

- Create the public source repository and tag the first public version there. Release tags belong in the public repository.
- Check that **Settings → Licenses** names the source repository and the license, and that the link opens the public repository.
- On the website, replace the "Coming soon" block and allow search engines to index the site.
- Complete the App Store Connect answers in [compliance.md](compliance.md).

## Release checklist

- [ ] `tools/release.py status` shows changes worth releasing
- [ ] `tools/release.py prepare <version>` has run on a clean `main`
- [ ] `swift build` and `swift test` pass
- [ ] The Release build was used on an iPhone without a blocking problem
- [ ] The build was uploaded and tested in TestFlight, on iPhone and iPad, and on Mac when the Mac app ships
- [ ] The exported iPhone app has `aps-environment` = `production`, and the Mac app has none
- [ ] The App Privacy answers, the privacy policy and `PrivacyInfo.xcprivacy` say the same
- [ ] "What's New" comes from `tools/release.py notes`
- [ ] Settings → Licenses (Help → Licenses on the Mac) names the source repository and the license, and its link opens
- [ ] The release tag is created and pushed before the version is released
- [ ] The GitHub release is created from the tag
