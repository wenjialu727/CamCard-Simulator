import SwiftUI

@main
struct CamCardApp: App {

    /// 启动时装配一次；失败则显示启动错误，不静默退到临时目录。
    private let environmentResult: Result<AppEnvironment, Error>

    init() {
        for problem in ExpiredScanCleanup.atProcessStart {
            NSLog("Could not retire expired scan: %@", problem)
        }
        let result = Result { try AppEnvironment.live() }
#if DEBUG
        // B25：仅 Debug + 显式测试开关时，在启动瞬间写一次只读证据快照。
        if case .success(let environment) = result {
            UITestB25Evidence.snapshotIfRequested(rootURL: environment.rootURL)
            UITestB25Evidence.event("launch")
        }
#endif
        environmentResult = result
    }

    var body: some Scene {
        WindowGroup {
            switch environmentResult {
            case .success(let environment):
                RootView(environment: environment)
            case .failure(let error):
                StartupErrorView(message: (error as NSError).localizedDescription)
            }
        }
    }
}
