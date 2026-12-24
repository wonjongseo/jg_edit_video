# iCloud sync recovery

Base: d459a4bee016dc54e5217a6f8d31f7c6eb16a029

- Resolve the signed app's iCloud Documents container on a utility transfer before querying metadata, as required by Apple on iOS: https://developer.apple.com/documentation/foundation/filemanager/url(forubiquitycontaineridentifier:)
- Use fresh promised resource values for metadata-query URLs; preserve real errors and never infer upload success from local file presence. See https://developer.apple.com/documentation/foundation/url/promiseditemresourcevalues(forkeys:)
- Allow other linked projects to progress after project-specific failures. A manual request exits after 120 seconds without completed project work, preserving pending revisions for a subsequent attempt. This is not an OS upload cancellation or a limit on upload duration. Automatic mode retries when permitted.
- Keep the existing iCloud container, bundle IDs, schema, revisions, conflict rules, and deletion protections unchanged. The Apple Developer portal and actual signed entitlements cannot be verified from this repository.

## Verification

Run from the repository root:

```sh
python3 ios/scripts/verify_sync_contract.py
xcodebuild -list -project ios/VideoEditApp.xcodeproj
```

Run the ProjectModelTests using the installed Xcode simulator and the existing test scheme. On two physical devices with the same Apple account, iCloud Drive enabled and a compatible signed build: create a short project, explicitly link it, manually sync, confirm remote visibility, download and edit on the second device, then verify the first updates. Repeat with one broken project, interrupted Wi-Fi, manual upload timeout, and automatic retry. Never delete the app or cloud files to diagnose. If container resolution fails, inspect the actual app's signed entitlements and provisioning profiles for the existing shared container; do not change bundle IDs blindly.

Device/iCloud verification is not performed by source-level checks.
