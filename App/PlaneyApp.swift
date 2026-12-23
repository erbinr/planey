import BackgroundTasks
import SwiftData
import SwiftUI
import UserNotifications

@main
struct PlaneyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup { RootView() }
            .modelContainer(AppDelegate.container)
            .onChange(of: phase) { _, new in if new == .background { AppDelegate.scheduleRefresh() } }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static let container: ModelContainer = {
        #if DEBUG
        if Demo.isOn { return Demo.container() }
        #endif
        return FlightStore.makeContainer()
    }()
    private static var taskID: String { "\(Bundle.main.bundleIdentifier ?? "planey").refresh" }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        LiveActivities.startObserving()
        application.registerForRemoteNotifications()
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskID, using: .main) { task in
            Self.scheduleRefresh()
            let work = Task { @MainActor in
                await Self.backgroundRefresh()
                task.setTaskCompleted(success: !Task.isCancelled)
            }
            task.expirationHandler = { work.cancel() }
        }
        return true
    }

    /// iOS decide cuándo ejecutarla de verdad; los avisos puntuales dependen del Worker.
    static func scheduleRefresh() {
        let r = BGAppRefreshTaskRequest(identifier: taskID)
        r.earliestBeginDate = .now.addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }

    @MainActor private static func backgroundRefresh() async {
        let context = container.mainContext
        guard let profile = ActiveProfile.current(in: context) else { return }
        await GmailSync.shared.sync(profile, context: context)
        await Refresher.shared.refresh(profile, context: context)
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Task { await PushBackend.shared.register(apnsToken: token.hex) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

@MainActor
enum ActiveProfile {
    static let key = "activeProfile"
    static func current(in context: ModelContext) -> UserProfile? {
        let all = (try? context.fetch(FetchDescriptor<UserProfile>(sortBy: [.init(\.createdAt)]))) ?? []
        return all.first { $0.id.uuidString == UserDefaults.standard.string(forKey: key) } ?? all.first
    }
}
