import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var chatTask = UIBackgroundTaskIdentifier.invalid

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    do {
      let manager = FileManager.default
      var directory = try manager
        .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        .appendingPathComponent("SoXin", isDirectory: true)
      try manager.createDirectory(at: directory, withIntermediateDirectories: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try directory.setResourceValues(values)
    } catch {
      NSLog("SoXin could not exclude its database directory from device backups.")
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SoXinChatBackground")
      else { return }
    let channel = FlutterMethodChannel(
      name: "app.soxin.soxin/chat_background", binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "start":
        if let self, self.chatTask == .invalid {
          self.chatTask = UIApplication.shared.beginBackgroundTask(withName: "SoXin chat") {
            self.endChatTask()
          }
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        result(nil)
      case "stop":
        self?.endChatTask()
        result(nil)
      case "replyReady":
        if let turn = call.arguments as? String {
          let content = UNMutableNotificationContent()
          content.title = "SoXin 已收到回复"
          content.body = "打开 SoXin 查看对话"
          content.sound = .default
          let request = UNNotificationRequest(identifier: "reply:\(turn)", content: content, trigger: nil)
          UNUserNotificationCenter.current().add(request)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if notification.request.identifier.hasPrefix("reply:") {
      completionHandler([.banner, .list, .sound])
    } else {
      super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
    }
  }

  private func endChatTask() {
    guard chatTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(chatTask)
    chatTask = .invalid
  }
}
