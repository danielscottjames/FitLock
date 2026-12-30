# FitLock

FitLock turns movement into screen time on iOS 26.5+. Choose apps to block, earn minutes from active calories and stand hours, then spend them on timed sessions. FitLock uses HealthKit and a shared App Group on your iPhone. There is no server or account system.

## Run on your iPhone

Build from source with Xcode and an Apple development team that supports the required capabilities.

1. Create `Configuration/Local.xcconfig` with your team ID and a unique bundle identifier. Replace both examples below. Git ignores this file.

   ```xcconfig
   DEVELOPMENT_TEAM = YOURTEAMID
   FITLOCK_BUNDLE_ID = com.yourname.FitLock
   ```

2. Open `FitLock.xcodeproj`, select the **FitLock** scheme, and choose your connected iPhone running iOS 26.5 or newer.
3. Check **Signing & Capabilities** for all five targets. They inherit your team and use automatic signing. The four extensions append their target names to your bundle ID. All targets use **Family Controls** and the same **App Group**, derived by adding `group.` to the app bundle ID. FitLock also uses **HealthKit** with Background Delivery.
4. If Xcode cannot register the App Group, register it in the Apple developer portal, associate it with all five App IDs, and refresh the provisioning profiles in Xcode. For the example above, the group is `group.com.yourname.FitLock`.
5. Build and run. Grant individual Screen Time access and read access to **Active Energy** and **Stand Hours**. Choose apps with the system picker. Keep FitLock outside the selection.

Direct Xcode development installs can use Family Controls development entitlements. TestFlight/App Store distribution requires Apple's Family Controls distribution approval for the app and each Screen Time extension. See [Apple's signing instructions](https://developer.apple.com/documentation/xcode/configuring-family-controls).

## Behavior

- Initially, 10 active kilocalories earn 1 minute and each stand hour earns 3 minutes. The **−1** controls permanently lower future stand or daily awards to a minimum of 1 minute after confirmation.
- The Active energy **+1** button permanently increases the calorie requirement after confirmation. There is no decrease/reset control. Each increase starts at the next five-minute Health window; a persisted rate history ensures previously earned energy is not repriced, including on re-sync. This is an in-app constraint, not protection against deleting/restoring app data.
- Each local midnight adds 13 house minutes by default, regardless of remaining time. Each grant expires 48 hours after it arrives. The wallet holds 120 minutes including unused session time. Excess credits are discarded.
- Energy uses HealthKit cumulative statistics in stable five-minute windows, allowing HealthKit to merge overlapping sources. Each window expires 48 hours after its end, so expiry may be up to five minutes later than an individual sample. Stand hours are deduplicated by absolute recorded hour and expire 48 hours after that hour starts.
- The first Health sync imports still-valid credits from the preceding two days. Automatic sync runs on app activation and HealthKit observer delivery; pull to refresh or use the refresh button for a manual check. Watch-to-phone sync and background delivery are controlled by iOS. Shield actions use the last successfully synced balance.
- Choose any positive whole-minute duration covered by the balance. All selected apps, categories, and websites unlock together. Time runs while the phone is idle or other apps are open.
- Custom time uses a wheel picker. Tapping Done saves the duration for future visits in FitLock; selecting a 3/7/15 preset does not overwrite it.
- On launch, the selected duration restores the saved custom time. The custom-time label always displays the saved custom duration, even when a preset is selected.
- Health sync defers while protected data is unavailable. A lock racing an active query is handled without an alert or modifying the existing wallet; unlock triggers up to three short retries while foregrounded. Other Health failures still surface normally, and activation/manual refresh can retry later.
- The shield has one **Unlock** button (**Open FitLock** when out of time). It writes a short-lived handoff request and opens FitLock's dedicated chooser: **3 / 7 / 15 minutes**, plus a wheel initialized to the last saved custom duration. Presets spend immediately; custom time has its own confirmation button. Merely opening or cancelling the chooser spends nothing. All spending happens in the main app. The shield uses a 240px rendition of the app icon at 80pt / 3x resolution.
- The shield action passes its opaque application token alongside the handoff. On the chooser, set **Return to** to Reddit, Instagram, X, Facebook, or YouTube once per app. FitLock remembers that explicit token-to-destination mapping; it never guesses from token order or tries to extract a bundle identifier. Choose **Switch back manually** to remove the mapping. Website/category callbacks without an application token can use a destination for that visit, but never inherit or save another app's mapping.
- When FitLock recognizes an app, tap **Change** next to **Returns to** to edit it. The repository includes no personal Screen Time tokens. **Credit details & recent sessions → Copy return-app associations** copies your private mappings to the local clipboard for two minutes. Keep them private. If you choose to seed your own builds with `Shared/LocalReturnAssociations.json`, Git ignores the file but Xcode bundles it into your builds. Share the clean source instead of those builds.
- After a successful unlock and Live Activity setup, FitLock opens the selected app using UIKit's public URL-opening API, trying a custom scheme and then an app-only universal link. Failed links show a manual-switch message without opening Safari or charging another session. These app-owned links are best-effort on installed app versions and can open the home feed rather than restore the previous post. The old private breadcrumb implementation is no longer used.
- Credits are reserved when a session starts, earliest expiry first. Relocking returns unused seconds with their original expiry. Expired credits aren't revived. Already-reserved time can finish after its original credits expire or midnight passes.
- Health resyncs preserve spending. A query failure preserves the last successful data. HealthKit deliberately does not reveal read authorization status, so no readable samples can mean no data or denied permission; the app cannot reliably distinguish these.
- Blocking applies everywhere. Home detection is deferred. FitLock manages its own Screen Time shields; it cannot remove limits configured independently in Apple's Screen Time settings or another app.

## Live Activity

An active session creates a Live Activity when FitLock is in the foreground. The Lock Screen and Dynamic Island show a system-driven countdown based on the saved session deadline. This needs no server, push notifications, frequent-update entitlement, or running one-second app timer. Allow Live Activities for FitLock in iOS Settings if disabled.

The **Relock** button uses a `LiveActivityIntent`, runs the existing relock/refund operation, then dismisses the activity. It carries the session ID, so an old activity cannot stop a newer session, and repeat taps cannot double-refund. Tapping elsewhere on the activity opens FitLock.

Shield unlocks now go through FitLock, which creates the activity before attempting to return to the previous app. The app reconciles activities on activation and wallet refresh, including recovery after relaunch. Dismissing an activity does not end the unlock, and FitLock does not recreate a dismissed activity for the same session.

At the deadline, the activity becomes stale and displays **Time elapsed**. The Screen Time callback attempts to end it after relocking, allowing up to two seconds for asynchronous cleanup before returning to the extension host instead of launching a fire-and-forget task. Cleanup logs the number of visible activities, completed ends, and timeouts for device diagnostics. Foreground reconciliation also removes finished activities. Background extension lifetime and ActivityKit delivery are controlled by iOS, so immediate dismissal is not guaranteed; this is best-effort local cleanup, not a scheduled ActivityKit end. The activity is a countdown display, not the enforcement mechanism, and never treats reaching zero as proof that the apps have relocked.

When iOS marks the activity stale at its deadline, **Repeat Xm** replaces **Relock** on the Lock Screen and expanded Dynamic Island. Repeat opens FitLock and purchases the same duration, subject to available credit. An active reservation rejects duplicate taps; only the latest completed session can be repeated, so stale activities cannot start sessions after a newer one has ended. The system controls stale-view refresh timing; timer text reaching zero does not itself execute Swift code. Countdown labels use an intrinsic-width placeholder with a trailing-aligned timer overlay.

### Experimental automatic dismissal (on by default)

FitLock enables automatic dismissal unless you’ve saved a different preference. You can turn it off under **Credit details & recent sessions → Experimental automatic dismissal**.

During an active session, FitLock loops an in-memory silent PCM buffer with a mix-with-others audio session and the background-audio mode. This attempts to keep the main app running to reconcile/relock and end its own Live Activity at the deadline. It stops on expiry, early relock (within five seconds if initiated outside the main screen), disabling the toggle, or an audio interruption. An interrupted keeper can resume on the next foreground refresh. No microphone permission, server, or notification permission is used.

This intentionally unconventional use of background audio is a private-use experiment, **not an App Store-compliant design or a guarantee**. It can cost battery, affect audio routing, and be interrupted by calls, resource pressure, or force-quitting. The Screen Time monitor remains the independent enforcement path; Repeat is the visual fallback if dismissal doesn't happen. A server-delivered ActivityKit end push is the conventional alternative if this experiment is unreliable. A future `.after(date)` dismissal policy is not a scheduled end: ending immediately would remove the Dynamic Island immediately and sacrifice the active controls.

Device checks: start a two-minute session in FitLock and inspect both Lock Screen and Dynamic Island; use Relock after about 30 seconds and verify the refund; let a session expire with FitLock backgrounded, with the experiment both on and off; if the activity remains, verify Repeat replaces Relock and charges exactly one new session. Test with music playing and after a call. Dismiss the activity and verify it stays dismissed. Start from the shield and verify the chooser, new activity, and return attempt. The widget target must be signed and embedded.

For UI testing only, a Debug simulator launch with `--preview-live-activity` prepares a seven-minute session without Screen Time authorization. Add `--preview-short-session` for one minute. Use `-FitLock.experimentalBackgroundAudio NO` or `YES` to override automatic dismissal for that launch without changing the saved preference. `--preview-shield-unlock` presents the chooser without a shield. These fixtures are excluded from physical-device builds. There is also an Xcode Live Activity preview in `FitLockLiveActivity/FitLockLiveActivity.swift`.

Relevant Apple API references: [background playback](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/playback), [mixing with other audio](https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/mixwithothers), [Live Activity dismissal policies](https://developer.apple.com/documentation/activitykit/activityuidismissalpolicy), and [opening the parental-controls app](https://developer.apple.com/documentation/managedsettings/shieldactionresponse/openparentalcontrolsapp). Silent playback as a keepalive and private breadcrumb navigation are our experiments, not Apple-supported use cases.

## Short-session scheduling

Apple rejects Device Activity monitoring windows shorter than 15 minutes. FitLock uses a **16-minute window** for sessions under 16 minutes, with an end-warning offset equal to `16 minutes − session duration`. For seven minutes, the warning is nine minutes before the window ends. That warning reapplies the shield. Sixteen minutes adds rounding headroom beyond Apple's minimum.

Longer sessions use their requested duration as the monitoring window. The saved session deadline is authoritative. FitLock reconciles it on app activation, while visible, and in extension callbacks. A short window's actual end provides another relock opportunity if its warning is late or missed. Unique session IDs prevent old callbacks from finishing a new session. No Swift timer is relied on while the app is suspended.

**This is not an exact-alarm guarantee.** iOS controls Device Activity callback delivery; the backup is also an iOS callback, not an independent guaranteed deadline. Real-device testing is essential, especially with the app closed, screen off, and after reboot. Late delivery never charges beyond the purchased duration, but may leave selected apps unblocked longer. See [minimum interval](https://developer.apple.com/documentation/deviceactivity/deviceactivitycenter/monitoringerror/intervaltooshort) and [warning time](https://developer.apple.com/documentation/deviceactivity/deviceactivityschedule/warningtime).

## Validation

Build without provisioning:

```sh
xcodebuild -project FitLock.xcodeproj -scheme FitLock -configuration Debug -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /tmp/FitLock-build CODE_SIGNING_ALLOWED=NO build
```

Run deterministic wallet checks without an iPhone or simulator:

```sh
xcrun swiftc -module-cache-path /tmp/FitLock-swift-cache Shared/CreditLedger.swift Shared/StableOrder.swift Shared/ReturnDestination.swift Tests/CreditLedgerTests.swift -o /tmp/fitlock-ledger-tests
/tmp/fitlock-ledger-tests
```

Check return-app associations using synthetic tokens:

```sh
xcrun swiftc -module-cache-path /tmp/FitLock-swift-cache Shared/PersonalReturnAssociations.swift Shared/ReturnDestination.swift Tests/PersonalReturnAssociationsTests.swift -o /tmp/fitlock-association-tests
/tmp/fitlock-association-tests
```

The wallet tests cover reservation/refund conservation, fractional elapsed seconds, repeated stops, overdrafts, overlapping sessions, expiry, duplicate and revised Health data, late callbacks, persistence, daily rollover, and daylight-saving transitions.

Regression checks also cover stable token order, old-wallet decoding, interrupted registration refunds, and keeping Screen Time API calls outside wallet transactions. Unlock/relock and daily monitor registration run away from the main UI thread. A pending registration does not remove shields; if interrupted, the reservation is refunded on the next wallet refresh after 30 seconds. Shield configuration reads the atomically replaced wallet without acquiring a write lock or modifying files, and reports unreadable balances explicitly.

The icon source is `Design/FitLockIcon.svg`. Its rendered 1024px PNG is included in the asset catalog. To regenerate it on macOS:

```sh
mkdir -p /tmp/FitLock-icon
qlmanage -t -s 1024 -o /tmp/FitLock-icon Design/FitLockIcon.svg
xcrun swift Scripts/RenderIcon.swift /tmp/FitLock-icon/FitLockIcon.svg.png FitLock/Assets.xcassets/AppIcon.appiconset/FitLockIcon.png
sips -Z 240 FitLock/Assets.xcassets/AppIcon.appiconset/FitLockIcon.png --out FitLockShield/FitLockMark.png
```

Device acceptance checks:

1. Select two apps. Confirm both show the custom shield.
2. On the shield, tap Unlock. Confirm the chooser shows 3/7/15 and the last custom time. Cancel and verify no credits were spent. Choose a duration and confirm all apps unlock and automatic return either works or shows a manual-switch message. Repeat with FitLock cold-launched and already running. Verify unaffordable choices are disabled.
3. Start a custom two-minute session, end after approximately 30 seconds, and confirm only those 30 seconds are spent. Repeat to check refunds do not accumulate.
4. Let a session end with the screen off, then open a blocked app. Repeat after force-quitting FitLock and after reboot/unlock.
5. Refresh Health twice without new activity and confirm the balance is unchanged. Record more movement and confirm new credit after the Watch syncs.
6. Check midnight allowance carryover and rolling expiry. An active reservation should remain valid across midnight; an expired unused refund should not become spendable.

Screen Time authorization, actual shielding, and Watch Health data require a provisioned physical device to validate. Simulator UI and successful builds do not prove background enforcement.

## Files

`FitLock/` contains the SwiftUI interface and HealthKit integration. `Shared/` contains the ledger, an atomic file-backed store protected by an interprocess lock, and Screen Time coordination. The three extension directories implement the shield UI, shield actions, and background monitoring. Corrupt shared data surfaces an error instead of resetting the wallet and minting new credits.

## License

FitLock is released under [The Unlicense](LICENSE). You can use, modify, share, or sell the code for any purpose.
