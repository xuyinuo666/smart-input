import Foundation
import Testing
import HamsterPanelsCore
import HamsterPanelsUI

@Suite("PasteBannerPayload & UI Module Tests")
struct PasteBannerPayloadTests {
  @Test("Builds OTP banner payload with code insertion and label display")
  func otpPayloadFormatting() {
    let sms = "【支付宝】您的验证码是482910，5分钟内有效。"
    let otp = OTPCodeExtractor.extract(from: sms)
    let item = ClipboardItem(
      id: 1,
      text: sms,
      createdAt: Date(),
      isPinned: false,
      isOTP: otp != nil,
      otpCode: otp?.code
    )

    let payload = PasteBannerPayload.make(from: item, otpResult: otp)
    #expect(payload.isOTP == true)
    #expect(payload.otpLabel == "验证码")
    #expect(payload.insertText == "482910")
    #expect(payload.displayText == "验证码: 482910")
  }

  @Test("Builds normal clipboard banner payload collapsing newlines and truncating long previews")
  func normalPayloadPreviewTruncation() {
    let text = "第一行内容\n\n第二行非常非常长的一段剪贴板文本内容用于测试单行预览截断是否正常工作"
    let item = ClipboardItem(
      id: 2,
      text: text,
      createdAt: Date(),
      isPinned: false,
      isOTP: false,
      otpCode: nil
    )

    let payload = PasteBannerPayload.make(from: item, maxPreviewLength: 16)
    #expect(payload.isOTP == false)
    #expect(payload.otpLabel == nil)
    #expect(payload.insertText == text)
    #expect(!payload.displayText.contains("\n"))
    #expect(payload.displayText.hasSuffix("…"))
    #expect(payload.displayText.count == 16)
    #expect(HamsterPanelsUIInfo.moduleName == "HamsterPanelsUI")
  }
}
