//
//  HamsterConstants.swift
//
//
//  Created by morse on 2023/7/3.
//

import Foundation
import HamsterPanelsCore

/// Hamster 应用常量
public enum HamsterConstants {
  /// 原始上游 AppGroup ID（回退用）
  public static let legacyAppGroupName = "group.dev.fuxiao.app.Hamster"

  /// 动态解析的 AppGroup ID（兼容 App Store 与全能签 / ESign 重签名）
  public static var appGroupName: String {
    AppGroupResolver.shared.resolveContainer().groupIdentifier ?? legacyAppGroupName
  }

  /// iCloud ID
  public static let iCloudID = "iCloud.dev.fuxiao.app.hamsterapp"

  /// keyboard Bundle ID（动态兼容重签名 Bundle ID）
  public static var keyboardBundleID: String {
    if let mainID = AppGroupResolver.deriveMainBundleIdentifier(
      from: Bundle.main.bundleIdentifier,
      bundleURL: Bundle.main.bundleURL
    ) {
      return "\(mainID).HamsterKeyboard"
    }
    return "dev.fuxiao.app.Hamster.HamsterKeyboard"
  }

  /// 跳转至系统添加键盘URL
  public static let addKeyboardPath = "app-settings:root=General&path=Keyboard/KEYBOARDS"

  // MARK: RIME 数据目录常量

  /// RIME 预先构建的数据目录中
  public static let rimeSharedSupportPathName = "SharedSupport"

  /// RIME UserData目录
  public static let rimeUserPathName = "Rime"

  /// RIME 内置输入方案及配置zip包
  public static let inputSchemaZipFile = "SharedSupport.zip"

  /// 默认内置输入方案目录/包名（CC BY 4.0）
  public static let defaultRimeSchemaName = "wanxiang-mini"

  /// 默认内置输入方案 schema_id
  public static let defaultRimeSchemaId = "wanxiang"

  /// 仓内置用户方案 zip 包文件名
  public static let userDataZipFile = "\(defaultRimeSchemaName).zip"

  /// APP URL
  /// 注意: 此值需要与info.plist中的参数保持一致
  public static let appURL = "hamster://dev.fuxiao.app.hamster"
}
