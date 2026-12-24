# iOS 26 continued processing — signed-device QA

Requires Xcode 26 or later, a physical iPhone/iPad with iOS/iPadOS 26+, and a provisioning profile that permits Background GPU Access. Enable the Background GPU Access capability for the iOS app target if signing rejects the new entitlement. Catalyst uses its existing separate entitlements.

For each user-started operation below, use a clip long enough that the task is still running after returning to the Home Screen. Verify the system task appears, its real progress advances, and returning to FRAME preserves the result or review. Repeat using cancellation in the system UI and cancellation in FRAME. A failed or cancelled operation must not publish a partial edit. System expiration/force-quit is not guaranteed to resume; do not assume a durable background queue.

- Video export: standard H.264 and HEVC, advanced encoding path, export result can be saved after returning to FRAME.
- Automatic captions: original and mixed audio, retry failed recognition windows, language assets installed beforehand.
- Mosaic: automatic face detection, manual region analysis, gap retries.
- Subject tracking: sticker, text, PIP; review before applying.
- Audio processing: neural speech, residual, speech/residual pair and offline noise/pitch rendering.
- Reverse: normal clip and compound clip; verify original media stays intact.
- Also exercise speed curves/freeze, reframe and stabilization where applicable.

Check unsupported GPU hardware, submission rejection, low storage and system cancellation. Repeat on iOS 17–25 for original foreground fallback, and on Catalyst for ordinary desktop processing. Verify release and development signing profiles separately. Real background GPU/scheduler behavior cannot be established by simulator-only tests.
