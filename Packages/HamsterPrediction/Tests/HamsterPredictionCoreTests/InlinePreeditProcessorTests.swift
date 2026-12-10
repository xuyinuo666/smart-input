import Testing
@testable import HamsterPredictionCore

@Suite("InlinePreeditProcessor Tests")
struct InlinePreeditProcessorTests {

  private struct MockCandidate: Equatable {
    let text: String
    let comment: String
  }

  @Test("Hamster default rawPreedit preserves all candidates and 1:1 index mapping")
  func hamsterDefaultRawPreeditPreservesAllCandidatesAndIndices() {
    let processor = InlinePreeditProcessor(configuration: .hamsterDefault)
    let candidates = ["我想", "我像", "卧香", "握象"]
    let state = processor.process(rawPreedit: "wo'xiang", candidates: candidates)

    #expect(state.inlinePreeditText == "wo'xiang")
    #expect(state.displayedCandidates == candidates)
    #expect(state.totalRimeCandidateCount == 4)
    #expect(!state.isFirstCandidateHidden)

    for i in 0..<4 {
      #expect(state.rimeCandidateIndex(forDisplayIndex: i) == i)
      #expect(state.displayIndex(forRimeCandidateIndex: i) == i)
      #expect(processor.rimeCandidateIndex(forDisplayIndex: i, totalRimeCandidateCount: 4) == i)
    }
    #expect(state.rimeCandidateIndex(forDisplayIndex: -1) == nil)
    #expect(state.rimeCandidateIndex(forDisplayIndex: 4) == nil)
    #expect(state.displayIndex(forRimeCandidateIndex: 4) == nil)
  }

  @Test("firstCandidate mode with hideFirstCandidateInBar drops index 0 and shifts tap indices cleanly")
  func firstCandidateModeWithHideFirstCandidateInBar() {
    let processor = InlinePreeditProcessor(configuration: .ios26InlineRecommended)
    let candidates = ["我想", "我像", "卧香", "握象"]
    let state = processor.process(rawPreedit: "96'94264", candidates: candidates)

    #expect(state.inlinePreeditText == "我想")
    #expect(state.displayedCandidates == ["我像", "卧香", "握象"])
    #expect(state.totalRimeCandidateCount == 4)
    #expect(state.isFirstCandidateHidden)

    // Tapping bar index 0 ("我像") MUST map to Rime index 1 (no off-by-one!)
    #expect(state.rimeCandidateIndex(forDisplayIndex: 0) == 1)
    #expect(state.rimeCandidateIndex(forDisplayIndex: 1) == 2)
    #expect(state.rimeCandidateIndex(forDisplayIndex: 2) == 3)
    #expect(state.rimeCandidateIndex(forDisplayIndex: 3) == nil)
    #expect(state.rimeCandidateIndex(forDisplayIndex: -1) == nil)

    // Reverse mapping
    #expect(state.displayIndex(forRimeCandidateIndex: 0) == nil)
    #expect(state.displayIndex(forRimeCandidateIndex: 1) == 0)
    #expect(state.displayIndex(forRimeCandidateIndex: 2) == 1)
    #expect(state.displayIndex(forRimeCandidateIndex: 3) == 2)
    #expect(state.displayIndex(forRimeCandidateIndex: 4) == nil)

    // Stateless helper parity
    #expect(
      processor.rimeCandidateIndex(
        forDisplayIndex: 0,
        totalRimeCandidateCount: 4,
        firstCandidateText: "我想"
      ) == 1
    )
    #expect(
      processor.rimeCandidateIndex(
        forDisplayIndex: 3,
        totalRimeCandidateCount: 4,
        firstCandidateText: "我想"
      ) == nil
    )
  }

  @Test("Zero candidates falls back to rawPreedit with empty bar")
  func zeroCandidatesEdgeCase() {
    let processor = InlinePreeditProcessor(configuration: .ios26InlineRecommended)
    let state = processor.process(rawPreedit: "xyz", candidates: [])

    #expect(state.inlinePreeditText == "xyz")
    #expect(state.displayedCandidates.isEmpty)
    #expect(state.totalRimeCandidateCount == 0)
    #expect(!state.isFirstCandidateHidden)
    #expect(state.rimeCandidateIndex(forDisplayIndex: 0) == nil)
    #expect(state.displayIndex(forRimeCandidateIndex: 0) == nil)
  }

  @Test("Single candidate edge cases across keepSingleCandidateVisible and display modes")
  func singleCandidateEdgeCases() {
    // Default keepSingleCandidateVisible = true: never leaves bar completely empty
    let defaultHide = InlinePreeditProcessor(
      preeditDisplayMode: .firstCandidate,
      hideFirstCandidateInBar: true,
      keepSingleCandidateVisible: true
    )
    let stateKept = defaultHide.process(rawPreedit: "wo", candidates: ["我"])
    #expect(stateKept.inlinePreeditText == "我")
    #expect(stateKept.displayedCandidates == ["我"])
    #expect(!stateKept.isFirstCandidateHidden)
    #expect(stateKept.rimeCandidateIndex(forDisplayIndex: 0) == 0)

    // Strict hide when keepSingleCandidateVisible = false AND .firstCandidate mode
    let strictHide = InlinePreeditProcessor(
      preeditDisplayMode: .firstCandidate,
      hideFirstCandidateInBar: true,
      keepSingleCandidateVisible: false
    )
    let stateHidden = strictHide.process(rawPreedit: "wo", candidates: ["我"])
    #expect(stateHidden.inlinePreeditText == "我")
    #expect(stateHidden.displayedCandidates.isEmpty)
    #expect(stateHidden.isFirstCandidateHidden)
    #expect(stateHidden.rimeCandidateIndex(forDisplayIndex: 0) == nil)
    #expect(stateHidden.displayIndex(forRimeCandidateIndex: 0) == nil)

    // In .rawPreedit mode, single candidate stays visible even if keepSingleCandidateVisible = false
    let rawWithHide = InlinePreeditProcessor(
      preeditDisplayMode: .rawPreedit,
      hideFirstCandidateInBar: true,
      keepSingleCandidateVisible: false
    )
    let stateRawSingle = rawWithHide.process(rawPreedit: "wo", candidates: ["我"])
    #expect(stateRawSingle.inlinePreeditText == "wo")
    #expect(stateRawSingle.displayedCandidates == ["我"])
    #expect(!stateRawSingle.isFirstCandidateHidden)
    #expect(stateRawSingle.rimeCandidateIndex(forDisplayIndex: 0) == 0)
  }

  @Test("Generic custom candidate struct and empty top candidate fallback")
  func genericCandidateStructAndEmptyTopTextFallback() {
    let processor = InlinePreeditProcessor(
      preeditDisplayMode: .firstCandidate,
      hideFirstCandidateInBar: false
    )
    let items = [
      MockCandidate(text: "今天天气", comment: "jin tian tian qi"),
      MockCandidate(text: "今天天起", comment: "jin tian tian qi"),
    ]
    let state = processor.process(rawPreedit: "jttq", candidates: items) { $0.text }
    #expect(state.inlinePreeditText == "今天天气")
    #expect(state.displayedCandidates == items)

    // Empty top candidate text falls back cleanly to rawPreedit
    let emptyTop = [MockCandidate(text: "", comment: ""), MockCandidate(text: "备选", comment: "")]
    let fallbackState = processor.process(rawPreedit: "raw_code", candidates: emptyTop) { $0.text }
    #expect(fallbackState.inlinePreeditText == "raw_code")
  }
}
