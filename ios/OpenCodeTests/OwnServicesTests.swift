import Foundation
import Testing
@testable import OpenCode

/// OpenRho's own privacy policy and support, and no upstream relay or feedback inbox
/// (Project.swift NOTIFY_RELAY_URL and BELLHOP_REPORT_KEY; privacy policy #p-openrho).
struct OwnServicesTests {
  @Test func linksAreOpenRhos() {
    #expect(AppLinks.privacyPolicy.absoluteString == "https://rhobear.ai/privacy.html#p-openrho")
    #expect(AppLinks.support.absoluteString == "mailto:support@rhobear.ai")
    #expect(AppLinks.support.absoluteString == "mailto:\(AppLinks.supportAddress)")
  }

  @Test func noUpstreamRelayOrFeedbackInbox() {
    #expect(SessionNotifications.relayURL == nil)
    #expect(!SessionNotifications.isAvailable)
    #expect(FeedbackConfiguration.reportKey == nil)
    #expect(!FeedbackConfiguration.isAvailable)
  }
}
