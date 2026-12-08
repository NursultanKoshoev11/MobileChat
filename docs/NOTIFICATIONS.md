# Notifications: what is tested and what has to be checked by hand

Every push in Koom travels the same way: the server builds a `PushMessage`, FCM
delivers it (directly on Android, through APNs on iOS), the app shows it, and a
tap on it has to open the right screen. Each of those steps is covered by a
different test, and the last one - a notification actually arriving on a phone -
cannot be covered by any of them.

## Covered by automated tests

| Step | Where | What it asserts |
| --- | --- | --- |
| The server sends the right payload | `internal/e2e/notifications_test.go` (server repo) | Every one of the eight push types reaches the right users and carries the keys the app routes by |
| The payload is correct for both phones | `internal/push/fcm_test.go` (server repo) | `data` keeps the routing keys; Android gets its channel and sound; iOS gets `apns-priority: 10` and `aps.sound` |
| A tapped notification opens the right screen | `test/push_routing_test.dart` | Each payload goes through the real normalizer and ends on a named destination |
| The in-app notification path | `.maestro/journey.yaml` | A seeded invitation shows on the notifications tab, is accepted, and the group appears in the user's list |
| The release builds can receive push at all | `.github/workflows/android.yml`, `.github/workflows/ios.yml` | The merged Android manifest keeps `POST_NOTIFICATIONS`, the FCM service and the channel/icon meta-data, the bundle keeps `ic_stat_koom`, and the signed iOS app carries `aps-environment` plus the `remote-notification` background mode |

The eight types, with the keys each one carries:

| Type | Who gets it | Keys | Tap opens |
| --- | --- | --- | --- |
| `public_request.created` | group members except the author | `group_id`, `request_id` | the group's feed |
| `invite.created` | the invited user | `invite_id`, `group_id` | the notifications tab |
| `group_creation_request.created` | platform admins | `request_id` | the review queue |
| `group_creation_request.reviewed` | the applicant | `request_id`, `status` | their own requests |
| `content_moderation.pending_review` | the group's moderators | `group_id`, `item_id`, `queue_count` | the group |
| `content_moderation.reviewed` | the author | `group_id`, `item_id`, `status` | the group |
| `message.updated` | the group, except the actor | `group_id`, `message_id` | the group |
| `message.deleted` | the group, except the actor | `group_id`, `message_id` | the group |

## Not covered, and why

**Delivery to a device.** No test here sends a real push. That needs Google's and
Apple's infrastructure, a build signed for a store, and a phone.

**The CI emulator cannot receive a push at all.** `android/app/build.gradle`
applies the `com.google.gms.google-services` plugin only for profile and release
builds, so the debug APK the Maestro job installs has no Firebase config. The app
logs `FCM skipped: Firebase is not initialized.`, never asks for a token, and the
server has nothing to push to. This is deliberate - the debug build must not talk
to the production Firebase project - and it is why the Maestro journey covers the
invitation path (which travels over the API) and not the push path.

**iOS has no UI automation.** Maestro on a simulator needs a macOS runner, and a
simulator cannot receive an APNs push anyway (only a local `simctl push` of a
hand-written payload, which proves nothing about delivery).

## The manual check

Run this after a release that touches notifications. It needs **two phones** (or
one phone and the web app) and two accounts, both members of the same group.

Install the real store build: TestFlight on the iPhone, closed testing on
Android. A side-loaded APK or a `flutter run` build will not do - those are the
builds without the Firebase config.

1. **Permission.** Sign in on both phones. The app asks for notifications on
   first launch; allow it. On Android 13+ a denied prompt silences everything
   with no further warning, so check Settings → Apps → Koom → Notifications if
   nothing arrives later.
2. **New publication.** Phone B creates a publication in the shared group.
   Phone A, app closed, must get a banner within a few seconds: the monochrome
   KOOM icon in the status bar, a sound, and "Новая публикация" with the
   publication's own title. Tapping it opens that group's feed.
3. **Sound on the iPhone.** The same push on iOS has to make a sound, not just
   appear. (Until the `apns` block was added it was always silent.)
4. **Lock screen.** Lock phone A and repeat step 2. The text must be replaced by
   the system's "contents hidden" placeholder - group content never shows on a
   locked screen.
5. **Cold start.** Force-quit the app on phone A, repeat step 2, and tap the
   notification. The app has to start and land on the group, not on the group
   list.
6. **Invitation.** Phone B invites phone A's number to a group A is not in. A
   gets a notification; tapping it opens the notifications tab with the
   invitation, not a group screen.
7. **Moderation outcome.** Post something from phone A that the moderation rules
   hold for review, then approve it from the group's moderation tab on phone B.
   Phone A must get "Публикация одобрена".
8. **Group request.** From a platform-admin account, check that a new group
   request produces a notification whose tap opens the review queue, and that
   the applicant gets one when it is reviewed.
9. **Sign out.** Sign out on phone A, then have phone B post again. Nothing must
   arrive: signing out deletes the device's token on the server and invalidates
   it locally.

## When nothing arrives

- Is there a row in `push_tokens` for that user? No row means the app never got
  a token: Firebase config missing from the build, or the permission was denied.
- The server logs every failure: `push users notification failed users=N
  tokens=N error=...`, and `push <type> skipped: ...` when it could not even
  build the audience. A `404`/`UNREGISTERED` from FCM is expected after a sign
  out - the server deletes those tokens itself.
- On iOS, check that the TestFlight build was produced by a run whose log says
  `Provisioning profile includes Push Notifications (aps-environment=production)`
  and `iOS Firebase config present`. Both are hard errors now, so a build that
  reached TestFlight has them.
