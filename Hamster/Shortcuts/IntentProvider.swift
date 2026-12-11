//
//  IntentProvider.swift
//  Hamster
//
//  Created by morse on 2023/9/25.
//

import AppIntents
import HamsteriOS

@available(iOS 16.0, *)
struct SmartInputClipboardPushIntent: AppIntent {
  static var title: LocalizedStringResource = "同步剪贴板到云端"

  static var description = IntentDescription("仓输入法 - 将当前系统剪贴板加密上传至云剪贴板服务器")

  static var openAppWhenRun: Bool {
    return false
  }

  static var authenticationPolicy: IntentAuthenticationPolicy {
    .alwaysAllowed
  }

  func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
    let message = await SmartInputSettingsBridge.pushSystemClipboardToCloudNow()
    return .result(value: message, dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 16.0, *)
struct IntentProvider: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    return [
      AppShortcut(
        intent: RimeSyncIntent(),
        phrases: ["\(.applicationName) RIME Sync", "\(.applicationName) RIME 同步"]
      ),
      AppShortcut(
        intent: RimeDeployIntent(),
        phrases: ["\(.applicationName) RIME Deploy", "\(.applicationName) RIME 重新部署"]
      ),
      AppShortcut(
        intent: SmartInputClipboardPushIntent(),
        phrases: ["\(.applicationName) 同步剪贴板", "\(.applicationName) 上传剪贴板"]
      ),
    ]
  }
}
