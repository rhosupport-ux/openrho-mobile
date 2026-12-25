import BackgroundTasks
import Foundation
import PhoneMail
import UIKit
import UserNotifications

/// Mail on this iPhone, Check by Itself. iOS decides when: a short look a few times a day, and a
/// long one while the iPhone charges.
enum PhoneMailSchedule {
  private static let look = "\(Bundle.main.bundleIdentifier ?? "").mail-look"
  private static let sort = "\(Bundle.main.bundleIdentifier ?? "").mail-sort"
  /// Set while a look in the background runs the model. Still set at the next look, it means iOS ended the app for it.
  private static let sorting = "phone-mail-sorting"
  /// A short look has 30 seconds. The rest of them is for the notice.
  private static let shortLook = Duration.seconds(20)

  /// iOS wants this before the launch ends.
  static func register() {
    for id in [look, sort] {
      BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
        nonisolated(unsafe) let task = task
        MainActor.assumeIsolated { run(task) }
      }
    }
    _ = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
      Task { await keep() }
    }
  }

  /// Asks iOS for the next looks, or takes them back, as the switch says.
  static func keep() async {
    guard await ThisPhone.mail.state().byItself else {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: look)
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: sort)
      return
    }
    let asked = Set(await BGTaskScheduler.shared.pendingTaskRequests().map(\.identifier))
    if !asked.contains(look) {
      let request = BGAppRefreshTaskRequest(identifier: look)
      request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
      try? BGTaskScheduler.shared.submit(request)
    }
    if !asked.contains(sort) {
      let request = BGProcessingTaskRequest(identifier: sort)
      request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
      request.requiresNetworkConnectivity = true
      request.requiresExternalPower = true
      try? BGTaskScheduler.shared.submit(request)
    }
  }

  private static func run(_ task: BGTask) {
    let isShort = task.identifier == look
    let work = Task { await check(isShort: isShort) }
    task.expirationHandler = { work.cancel() }
    Task {
      await work.value
      await keep()
      task.setTaskCompleted(success: true)
    }
  }

  private static func check(isShort: Bool) async {
    guard await ThisPhone.mail.state().byItself else { return }
    let defaults = UserDefaults.standard
    // It ended the app once: from then on it only counts, and the page sorts when the person opens it.
    let maySort = !defaults.bool(forKey: sorting)
    let work = Task { try await ThisPhone.checkMail(seen: false, sorts: maySort) }
    if maySort { defaults.set(true, forKey: sorting) }
    let bell = Task {
      try await Task.sleep(for: shortLook)
      if isShort { work.cancel() }
    }
    let news = await withTaskCancellationHandler {
      do { return try await work.value } catch { return (try? await ThisPhone.mail.tell()) ?? PhoneMailNews() }
    } onCancel: { work.cancel() }
    bell.cancel()
    if maySort { defaults.set(false, forKey: sorting) }
    await PhoneMailNotice.show(news)
  }

  /// The model ran on screen, so it may be tried in the background again.
  static func sortedOnScreen() { UserDefaults.standard.set(false, forKey: sorting) }
}

/// The iPhone's own notice of a mail. It shows the sender and the subject as they stand in the mail,
/// never the model's line: a model can add what isn't there.
nonisolated enum PhoneMailNotice {
  struct Words: Equatable {
    var title: String
    var body: String
  }

  private static let prefix = "phone-mail."

  static func isOurs(_ request: UNNotificationRequest) -> Bool {
    !(request.trigger is UNPushNotificationTrigger) && request.identifier.hasPrefix(prefix)
  }

  static func words(_ news: PhoneMailNews, hidden: Bool) -> Words? {
    let matter = news.matter
    let count = matter.count == 1 ? "1 mail needs you" : "\(matter.count) mails need you"
    if news.isEmpty { return nil }
    if matter.isEmpty {
      return Words(title: news.unsorted == 1 ? "1 new mail" : "\(news.unsorted) new mails", body: "Not sorted yet. Open the page to see what matters.")
    }
    if hidden { return Words(title: count, body: "") }
    if matter.count == 1 { return Words(title: matter[0].sender, body: matter[0].subject) }
    return Words(title: count, body: matter.prefix(5).map { "\($0.sender): \($0.subject)" }.joined(separator: "\n"))
  }

  static func show(_ news: PhoneMailNews) async {
    guard let words = words(news, hidden: NotificationContent.hidesWords) else { return }
    let content = UNMutableNotificationContent()
    content.title = words.title
    content.body = words.body
    content.sound = .default
    content.threadIdentifier = "phone-mail"
    try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: prefix + UUID().uuidString, content: content, trigger: nil))
  }
}
