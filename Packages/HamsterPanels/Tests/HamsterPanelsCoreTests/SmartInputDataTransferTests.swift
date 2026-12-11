import Foundation
import Testing
@testable import HamsterPanelsCore

@Suite("SmartInputDataTransfer Tests")
struct SmartInputDataTransferTests {
  @Test("JSON export and parse roundtrip preserves habits, lexicon, and common phrases")
  func jsonRoundtrip() throws {
    let exportedAt = Date(timeIntervalSince1970: 1_760_000_000)
    let bundle = SmartInputTransferBundle(
      exportedAt: exportedAt,
      habits: [
        TransferHabitRule(context: "今天", candidate: "天气不错", freq: 7, lastUsed: 1_760_000_001),
        TransferHabitRule(context: "收货", candidate: "地址", freq: 4, lastUsed: 1_760_000_002),
      ],
      lexicon: [
        TransferLexiconEntry(term: "智能输入法", freq: 9, lastUsed: 1_760_000_003),
      ],
      commonPhrases: [
        TransferPhraseEntry(
          title: "公司地址",
          content: "上海市浦东新区\n张江路 88 号\t3 楼",
          category: "地址与联系",
          sortOrder: 0
        ),
      ]
    )

    let jsonData = try SmartInputDataTransfer.exportJSON(bundle)
    let jsonText = String(data: jsonData, encoding: .utf8) ?? ""
    #expect(jsonText.contains("\"format\" : \"smartinput-transfer-v1\""))

    let parsed = try SmartInputDataTransfer.parse(jsonData)
    #expect(parsed.format == "smartinput-transfer-v1")
    #expect(parsed.version == 1)
    #expect(parsed.habits == bundle.habits)
    #expect(parsed.lexicon == bundle.lexicon)
    #expect(parsed.commonPhrases == bundle.commonPhrases)
  }

  @Test("Plain-text export and parse roundtrip with multiline and tab escaping")
  func plainTextRoundtripAndEscaping() throws {
    let bundle = SmartInputTransferBundle(
      habits: [
        TransferHabitRule(context: "aaa", candidate: "bbb", freq: 6, lastUsed: 100),
        TransferHabitRule(context: "早上", candidate: "好\t朋友", freq: 5, lastUsed: 100),
      ],
      lexicon: [
        TransferLexiconEntry(term: "aaabbbb", freq: 8, lastUsed: 100),
      ],
      commonPhrases: [
        TransferPhraseEntry(
          title: "多行\\模板",
          content: "第一行\n第二行\t带制表符",
          category: "工作",
          sortOrder: 0
        ),
      ]
    )

    let text = SmartInputDataTransfer.exportPlainText(bundle)
    #expect(text.contains("[habits]"))
    #expect(text.contains("aaa -> bbb\t6"))
    #expect(text.contains("[lexicon]"))
    #expect(text.contains("aaabbbb\t8"))
    #expect(text.contains("[phrases]"))
    #expect(text.contains("第一行\\n第二行\\t带制表符"))

    let parsed = try SmartInputDataTransfer.parse(Data(text.utf8), defaultFreq: 4, nowTimestamp: 999)
    #expect(parsed.habits.count == 2)
    #expect(parsed.habits[0] == TransferHabitRule(context: "aaa", candidate: "bbb", freq: 6, lastUsed: 999))
    #expect(parsed.habits[1] == TransferHabitRule(context: "早上", candidate: "好\t朋友", freq: 5, lastUsed: 999))
    #expect(parsed.lexicon == [TransferLexiconEntry(term: "aaabbbb", freq: 8, lastUsed: 999)])
    #expect(parsed.commonPhrases.count == 1)
    #expect(parsed.commonPhrases[0].category == "工作")
    #expect(parsed.commonPhrases[0].title == "多行\\模板")
    #expect(parsed.commonPhrases[0].content == "第一行\n第二行\t带制表符")
  }

  @Test("Parses sectionless arrows, TSV habits, single lexicon terms, and ignores comments")
  func sectionlessParsingVariants() throws {
    let input = """
    # SmartInput user import sample

    今天 -> 天气
    明天 → 见
    后天 => 安排
    工作\t汇报\t9
    日常\t打卡
    整词短语测试
    """

    let parsed = try SmartInputDataTransfer.parse(Data(input.utf8), defaultFreq: 4, nowTimestamp: 1_234_567)
    #expect(parsed.habits == [
      TransferHabitRule(context: "今天", candidate: "天气", freq: 4, lastUsed: 1_234_567),
      TransferHabitRule(context: "明天", candidate: "见", freq: 4, lastUsed: 1_234_567),
      TransferHabitRule(context: "后天", candidate: "安排", freq: 4, lastUsed: 1_234_567),
      TransferHabitRule(context: "工作", candidate: "汇报", freq: 9, lastUsed: 1_234_567),
      TransferHabitRule(context: "日常", candidate: "打卡", freq: 4, lastUsed: 1_234_567),
    ])
    #expect(parsed.lexicon == [
      TransferLexiconEntry(term: "整词短语测试", freq: 4, lastUsed: 1_234_567),
    ])
    #expect(parsed.commonPhrases.isEmpty)
  }

  @Test("CommonPhraseStore.importPhrases handles merge deduplication and replace reset")
  func commonPhraseStoreImportMergeAndReplace() throws {
    let store = try CommonPhraseStore(inMemory: true, seedStarterExamples: false)
    try store.add(title: "收到", content: "收到，谢谢！", category: "回复")

    let entries = [
      TransferPhraseEntry(title: "收到", content: "收到，谢谢！", category: "回复"), // exact duplicate
      TransferPhraseEntry(title: "收到", content: "收到，马上处理！", category: "回复"), // different content
      TransferPhraseEntry(title: "地址", content: "北京海淀区XX路1号", category: "地址"),
      TransferPhraseEntry(title: "空内容应跳过", content: "   \n  ", category: "常用"),
    ]

    let mergedCount = try store.importPhrases(entries, mode: .merge)
    #expect(mergedCount == 2)
    let afterMerge = try store.fetchAll()
    #expect(afterMerge.count == 3)
    #expect(afterMerge.map(\.content) == ["收到，谢谢！", "收到，马上处理！", "北京海淀区XX路1号"])

    let replacement = [
      TransferPhraseEntry(title: "新模板", content: "替换后的内容", category: "工作"),
    ]
    let replacedCount = try store.importPhrases(replacement, mode: .replace)
    #expect(replacedCount == 1)
    let afterReplace = try store.fetchAll()
    #expect(afterReplace.count == 1)
    #expect(afterReplace.first?.title == "新模板")
    #expect(afterReplace.first?.content == "替换后的内容")
    #expect(afterReplace.first?.category == "工作")
    #expect(afterReplace.first?.sortOrder == 0)
  }
}
