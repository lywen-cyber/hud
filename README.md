# HUD Lite iOS

A SwiftUI companion to the 地球 Online survival guide. Open
`HUDLite.xcodeproj` in Xcode and run the HUDLite scheme on iOS 17 or later.

- **今日** shows the active mission, next action, acceptance criteria, time
  margin, and character check-in. The mission log tracks results, skills,
  and system improvements separately.
- **灵感** turns a note into a bounded experiment with a stop condition and
  an observable result.
- **消息** shows actionable mission alerts and crew items awaiting review.
- **锦囊** uses the active mission and today's check-in to pick a relevant tip.

Records are stored on the device. Crew progress and financial reserves
are entered manually. All monetary inputs for the reserve calculation
should use the same currency.
