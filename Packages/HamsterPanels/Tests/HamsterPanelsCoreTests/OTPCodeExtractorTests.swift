import Testing
@testable import HamsterPanelsCore

@Suite("OTPCodeExtractor Tests")
struct OTPCodeExtractorTests {
  @Test("Extracts 15 Chinese SMS/verification code patterns accurately")
  func chinesePositiveCases() {
    let cases: [(message: String, expectedCode: String)] = [
      ("【支付宝】您的验证码是123456，5分钟内有效，请勿泄露给他人。", "123456"),
      ("【腾讯科技】验证码：849201，用于登录微信账号，10分钟内有效。", "849201"),
      ("【中国银行】您尾号8829的银行卡于2025年03月15日消费人民币128.50元，验证码394821，5分钟内有效，客服电话95566。", "394821"),
      ("【招商银行】短信校验码为 607124，请在10分钟内完成验证。", "607124"),
      ("【美团】动态码: 4829，请勿告知他人。", "4829"),
      ("【京东】确认码【918273】，用于修改账户安全信息。", "918273"),
      ("【菜鸟驿站】您的包裹已到达，请凭取件码 8527 取件。", "8527"),
      ("【丰巢】取件码为 66402819，请及时前往快递柜取件。", "66402819"),
      ("884210 是您的手机验证码，请勿转发给任何人。", "884210"),
      ("A7K92B 为您的登录动态码，5分钟内有效。", "A7K92B"),
      ("【Steam】验证码：K9M4X2，请妥善保管。", "K9M4X2"),
      ("【滴滴】您的登录验证码为(739102)，切勿泄露。", "739102"),
      ("【小红书】验证码「519043」，5分钟内有效。", "519043"),
      ("【银行】您的验证码是2025，请勿泄露。", "2025"),
      ("【网易】本次操作安全码：409281，如非本人操作请忽略。", "409281"),
    ]

    for (index, testCase) in cases.enumerated() {
      let result = OTPCodeExtractor.extract(from: testCase.message)
      #expect(
        result?.code == testCase.expectedCode,
        "Chinese positive case #\(index) failed for: \(testCase.message)"
      )
    }
  }

  @Test("Extracts 11 English OTP / verification code patterns accurately")
  func englishPositiveCases() {
    let cases: [(message: String, expectedCode: String)] = [
      ("Your Apple ID verification code is: 482910.", "482910"),
      ("G-482910 is your Google verification code.", "482910"),
      ("Use 739104 as your Microsoft account security code.", "739104"),
      ("Your Amazon OTP is 582910. Do not share it with anyone.", "582910"),
      ("Login passcode: 918273. Valid for 5 minutes.", "918273"),
      ("Your one-time PIN is 4829.", "4829"),
      ("GitHub: 293847 is your authentication code.", "293847"),
      ("[OpenAI] Your verification code is 619042", "619042"),
      ("Your confirmation code: X4B9K2", "X4B9K2"),
      ("Code: A7K92B (expires in 10 minutes)", "A7K92B"),
      ("Your PIN is 7418.", "7418"),
    ]

    for (index, testCase) in cases.enumerated() {
      let result = OTPCodeExtractor.extract(from: testCase.message)
      #expect(
        result?.code == testCase.expectedCode,
        "English positive case #\(index) failed for: \(testCase.message)"
      )
    }
  }

  @Test("Rejects 33 negative cases (dates, years, phones, money, orders, non-OTP codes)")
  func negativeCasesRejected() {
    let negatives: [String] = [
      "2025年12月25日圣诞节快乐",
      "Meeting scheduled for 2026-04-18 at noon",
      "Release date: 2024/09/10",
      "Copyright 2025 Apple Inc.",
      "联系电话：13812345678",
      "客服电话 95533，欢迎致电咨询",
      "Call 400-800-8888 for customer support",
      "Phone: +86 139-0013-9000",
      "本次消费人民币1888元，余额充足",
      "实付款 ¥1999.00，感谢惠顾",
      "Total price: $2499 USD",
      "您的订单号：2025121088991234 已发货",
      "顺丰运单号 SF1234567890 已揽收",
      "Order #884920 has shipped",
      "尾号8829信用卡本期账单已出",
      "Zip code: 94105",
      "Postal code 100080",
      "Area code 0108",
      "HTTP status code 4040",
      "Error code: 5002",
      "Use promo code SAVE2025 for 20% off",
      "Coupon code: DEAL99",
      "Discount code 2026",
      "Source code line 1024",
      "QR code 8842",
      "验证码已过期，请重新获取。",
      "【顺丰】取件码已失效，客服电话95538",
      "【银行】您尾号8829的银行卡验证码发送失败，请稍后重试",
      "Your verification code expires in 10 minutes. Call 80055512 for help.",
      "123456",
      "今天下午14:30在会议室4028开会",
      "【广告】全场满1000减200，立即抢购！",
      String(repeating: "这是一段很长的文章内容。", count: 120) + " 验证码123456",
    ]

    for (index, text) in negatives.enumerated() {
      let result = OTPCodeExtractor.extract(from: text)
      #expect(
        result == nil,
        "Negative case #\(index) should return nil, but extracted '\(result?.code ?? "")' from: \(text)"
      )
    }
  }

  @Test("Returns normalized descriptive labels")
  func extractedLabelsAreDescriptive() {
    #expect(OTPCodeExtractor.extract(from: "【菜鸟】取件码：4829")?.label == "取件码")
    #expect(OTPCodeExtractor.extract(from: "【银行】动态码 908123")?.label == "动态码")
    #expect(OTPCodeExtractor.extract(from: "Your Amazon OTP is 582910.")?.label == "OTP")
  }
}
