# MeetingMind — Launch Checklist

Pre-launch checklist for App Store submission.

---

## ✅ Code Quality

- [ ] All compiler warnings resolved
- [ ] No force unwraps (`!`) except in tests
- [ ] All actors properly isolated
- [ ] No data races (verified with Swift Concurrency checking)
- [ ] Memory leaks checked with Instruments
- [ ] No hardcoded API keys or secrets
- [ ] All user-facing strings are localization-ready
- [ ] Error messages are user-friendly (no technical jargon)

## ✅ Privacy

- [ ] Audio files never leave the device — verified
- [ ] ClaudeAPIClient only accepts String — verified structurally
- [ ] API key stored in Keychain — verified
- [ ] No analytics/telemetry SDKs
- [ ] Privacy nutrition label completed in App Store Connect
- [ ] Privacy policy URL is live and linked

## ✅ Audio Pipeline

- [ ] System audio capture works with ScreenCaptureKit
- [ ] Microphone capture works with AVAudioEngine
- [ ] Mixer handles both sources simultaneously
- [ ] Mixer handles single-source gracefully (degraded mode)
- [ ] Audio file writing produces valid M4A files
- [ ] 16kHz mono resampling verified
- [ ] No frame drops during 2-hour recording stress test
- [ ] Audio device changes handled (unplug/replug headphones)
- [ ] Ring buffer capacity sufficient (30 seconds)

## ✅ Transcription

- [ ] Apple Speech on-device mode works
- [ ] Apple Speech 1-minute restart works seamlessly
- [ ] Apple Speech handles no-speech periods gracefully
- [ ] Whisper transcription produces accurate results
- [ ] Whisper chunk overlap deduplication works
- [ ] Whisper model download and integrity check works
- [ ] Transcription coordinator switches engines correctly
- [ ] Segments saved to DB immediately (crash-safe)

## ✅ Claude Integration

- [ ] API key validation works
- [ ] Single-pass analysis for short meetings (<30k words)
- [ ] Chunked analysis for long meetings (>30k words)
- [ ] Synthesis pass combines chunks correctly
- [ ] JSON response parsing handles all edge cases
- [ ] Fallback manual parsing works when JSON is invalid
- [ ] Action items correctly extracted and saved
- [ ] Q&A conversation history maintained
- [ ] Model routing (Haiku for simple, Sonnet for complex) works
- [ ] Rate limiting / retry logic handles 429 and 5xx
- [ ] Request timeout (120s) works correctly

## ✅ Database

- [ ] Migration v1 creates all tables correctly
- [ ] WAL mode enabled
- [ ] FTS5 search works
- [ ] All repository CRUD operations tested
- [ ] Recovery manager detects abandoned recordings
- [ ] Database handles concurrent reads/writes via DatabasePool

## ✅ StoreKit

- [ ] Products load from App Store Connect
- [ ] Monthly subscription purchase flow works
- [ ] Yearly subscription purchase flow works
- [ ] Lifetime purchase flow works
- [ ] Restore purchases works
- [ ] Trial tracking uses DB count (not UserDefaults)
- [ ] Paywall shows at correct time (after 5 meetings)
- [ ] Transaction listener updates status in real-time
- [ ] Receipt validation works in sandbox
- [ ] Receipt validation works in production

## ✅ Calendar & Contacts

- [ ] Calendar permission request works
- [ ] Calendar event matching finds correct events
- [ ] Meeting title auto-set from calendar works
- [ ] Reminders creation works
- [ ] Deadline parsing handles all formats
- [ ] Contact matching works

## ✅ UI/UX

- [ ] Onboarding flow completes successfully
- [ ] Onboarding shows only on first launch
- [ ] Recording mini bar appears/disappears correctly
- [ ] Live transcript updates during recording
- [ ] Meeting library sidebar shows grouped meetings
- [ ] Meeting detail view loads correctly
- [ ] Summary tab displays analysis results
- [ ] Transcript tab supports search
- [ ] Actions tab toggles completion
- [ ] Q&A panel sends/receives messages
- [ ] Settings view — all tabs functional
- [ ] Export to Markdown works
- [ ] Export to Plain Text works
- [ ] Double-click to rename meeting works
- [ ] Context menu delete works
- [ ] Keyboard shortcuts work (⌘R, ⌘.)
- [ ] Window remembers size/position

## ✅ Error Handling

- [ ] No microphone permission → clear user message
- [ ] No speech recognition permission → clear user message
- [ ] No screen recording permission → directed to System Settings
- [ ] No API key → directed to settings
- [ ] API key invalid → clear error message
- [ ] Network offline → appropriate error
- [ ] Claude API rate limited → retry with backoff
- [ ] Database corruption → graceful recovery
- [ ] Disk full → user warned

## ✅ Performance

- [ ] App launches in <2 seconds
- [ ] Meeting list loads in <500ms with 1000+ meetings
- [ ] Memory usage stays under 200MB during recording
- [ ] CPU usage stays under 30% during recording
- [ ] No UI freezes during analysis
- [ ] Memory pressure handler reduces footprint correctly
- [ ] Instruments profiling — no leaks

## ✅ App Store Requirements

- [ ] App icon (1024x1024) created
- [ ] Screenshots for all required sizes
- [ ] App description written
- [ ] Keywords optimized
- [ ] Privacy policy URL set
- [ ] Support URL set
- [ ] Bundle ID matches App Store Connect
- [ ] Version number set (1.0.0)
- [ ] Build number set (1)
- [ ] Code signing with distribution certificate
- [ ] Entitlements match App Store Connect capabilities
- [ ] Sandbox enabled
- [ ] Notarization succeeds
- [ ] TestFlight beta testing completed
- [ ] App Review notes prepared (include test API key if needed)

## ✅ Post-Launch

- [ ] Monitor crash reports in Xcode Organizer
- [ ] Monitor App Store reviews
- [ ] Respond to support emails within 24 hours
- [ ] Plan v1.1 based on feedback
- [ ] Monitor Claude API usage and costs

---

**Remember:** Ship when all critical items (Audio, Transcription, Privacy, StoreKit) are checked. UI polish can iterate post-launch.
