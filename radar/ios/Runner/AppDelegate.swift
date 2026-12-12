import Flutter
import UIKit
import UserNotifications
import flutter_local_notifications
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// Checagem de notícias novas em segundo plano (BGAppRefreshTask). Mesmo
  /// identificador de lib/services/news_alerts.dart e do Info.plist.
  static let newsCheckTask = "app.radar.radar.newsCheck"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Notificações aparecem também com o app aberto e o toque volta pro Flutter.
    UNUserNotificationCenter.current().delegate = self
    // O iOS decide quando roda; 15 min é só o intervalo mínimo pedido.
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: AppDelegate.newsCheckTask,
      frequency: NSNumber(value: 15 * 60))
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // A checagem em segundo plano roda num engine próprio, que também precisa
    // dos plugins (notificações, preferências, widgets).
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "InstagramStories") {
      InstagramStories.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "WidgetDevice") {
      // identifierForVendor: o mesmo no app e na extensão do widget. O widget da
      // sequência usa esse valor para buscar os números da conta (sem App Group).
      FlutterMethodChannel(name: "app.radar.radar/widget_device", binaryMessenger: registrar.messenger())
        .setMethodCallHandler { call, result in
          guard call.method == "deviceId" else {
            result(FlutterMethodNotImplemented)
            return
          }
          result(UIDevice.current.identifierForVendor?.uuidString)
        }
    }
  }
}

/// Painel da matéria nos Stories do Instagram (lib/services/story_share.dart):
/// imagem de fundo (ou sticker transparente sobre duas cores) no pasteboard e
/// abertura de instagram-stories://share.
enum InstagramStories {
  static let channel = "app.radar.radar/instagram_stories"

  static func register(messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: channel, binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "shareToStory" else {
          result(FlutterMethodNotImplemented)
          return
        }
        let args = call.arguments as? [String: Any] ?? [:]
        guard
          let png =
            ((args["stickerImage"] ?? args["backgroundImage"]) as? FlutterStandardTypedData)?.data,
          let appId = args["appId"] as? String, !appId.isEmpty,
          let url = URL(string: "instagram-stories://share?source_application=\(appId)"),
          UIApplication.shared.canOpenURL(url)
        else {
          result(false)
          return
        }
        var item: [String: Any] = [:]
        if args["stickerImage"] is FlutterStandardTypedData {
          // Como no Strava: sticker transparente sobre duas cores; o leitor põe a foto dele.
          item["com.instagram.sharedSticker.stickerImage"] = png
          if let top = args["topColor"] as? String, !top.isEmpty {
            item["com.instagram.sharedSticker.backgroundTopColor"] = top
          }
          if let bottom = args["bottomColor"] as? String, !bottom.isEmpty {
            item["com.instagram.sharedSticker.backgroundBottomColor"] = bottom
          }
        } else {
          item["com.instagram.sharedSticker.backgroundImage"] = png
        }
        if let link = args["contentUrl"] as? String, !link.isEmpty {
          item["com.instagram.sharedSticker.contentURL"] = link
        }
        UIPasteboard.general.setItems(
          [item], options: [.expirationDate: Date().addingTimeInterval(5 * 60)])
        UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
      }
  }
}
