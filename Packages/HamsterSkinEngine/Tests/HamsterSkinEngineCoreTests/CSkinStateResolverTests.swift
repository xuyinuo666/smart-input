import Testing
@testable import HamsterSkinEngineCore

@Suite("CSkin 4-Layer State Resolver Tests")
struct CSkinStateResolverTests {
  @Test("Enter button 4-layer resolution across Notes, WeChat empty/preedit/filled")
  func enterButtonFourLayerResolution() throws {
    let yaml = """
    preeditHeight: 24
    toolbarHeight: 84
    keyboardHeight: 220
    enterButton:
      backgroundStyle: funcKeyBg
      foregroundStyle: enterNormalLabel
      action: enter
      states:
        - when: { returnKeyType: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11] }
          backgroundStyle: accentKeyBg
          foregroundStyle: enterAccentLabel
        - when: { returnKeyEnabled: false }
          backgroundStyle: disabledKeyBg
          foregroundStyle: enterDisabledLabel
          disabled: true
      preediting:
        backgroundStyle: funcKeyBg
        foregroundStyle: enterConfirmLabel
        disabled: false
    """
    let layout = try CSkinYAMLParser.parseKeyboardLayout(yaml: yaml)
    let enterBtn = try #require(layout.buttons["enterButton"])

    // 1. Notes (empty, returnKeyType=0, enablesReturnKeyAutomatically=false)
    let notesCtx = CSkinRuntimeContext(
      isPreediting: false,
      hasText: false,
      enablesReturnKeyAutomatically: false,
      returnKeyTypeRawValue: 0
    )
    let notesState = CSkinStateResolver.resolve(button: enterBtn, context: notesCtx)
    #expect(notesState.backgroundStyle == "funcKeyBg")
    #expect(notesState.foregroundStyle == ["enterNormalLabel"])
    #expect(!notesState.disabled)
    #expect(CSkinStateResolver.resolveText("$returnKeyType", context: notesCtx) == "换行")

    // 2. WeChat empty (returnKeyType=7 send, enablesReturnKeyAutomatically=true, hasText=false)
    //    Rule 1 (accent) matches first, then Rule 2 (returnKeyEnabled: false) overwrites to disabled gray!
    let wechatEmptyCtx = CSkinRuntimeContext(
      isPreediting: false,
      hasText: false,
      enablesReturnKeyAutomatically: true,
      returnKeyTypeRawValue: 7
    )
    let wechatEmptyState = CSkinStateResolver.resolve(button: enterBtn, context: wechatEmptyCtx)
    #expect(wechatEmptyState.backgroundStyle == "disabledKeyBg")
    #expect(wechatEmptyState.foregroundStyle == ["enterDisabledLabel"])
    #expect(wechatEmptyState.disabled)
    #expect(CSkinStateResolver.resolveText("$returnKeyType", context: wechatEmptyCtx) == "发送")

    // 3. WeChat composing T9 (isPreediting=true) -> Layer 3 preediting overrides to 确认 + enabled!
    let wechatPreeditCtx = CSkinRuntimeContext(
      isPreediting: true,
      hasText: false,
      enablesReturnKeyAutomatically: true,
      returnKeyTypeRawValue: 7
    )
    #expect(wechatPreeditCtx.effectiveHasText)
    #expect(wechatPreeditCtx.returnKeyEnabled)
    let wechatPreeditState = CSkinStateResolver.resolve(button: enterBtn, context: wechatPreeditCtx)
    #expect(wechatPreeditState.backgroundStyle == "funcKeyBg")
    #expect(wechatPreeditState.foregroundStyle == ["enterConfirmLabel"])
    #expect(!wechatPreeditState.disabled)

    // 4. WeChat after committing text (hasText=true, isPreediting=false) -> Blue Send enabled!
    let wechatFilledCtx = CSkinRuntimeContext(
      isPreediting: false,
      hasText: true,
      enablesReturnKeyAutomatically: true,
      returnKeyTypeRawValue: 7
    )
    let wechatFilledState = CSkinStateResolver.resolve(button: enterBtn, context: wechatFilledCtx)
    #expect(wechatFilledState.backgroundStyle == "accentKeyBg")
    #expect(wechatFilledState.foregroundStyle == ["enterAccentLabel"])
    #expect(!wechatFilledState.disabled)
  }

  @Test("Explicit YAML ~ clears inherited fields and preediting is mutually exclusive with case layers")
  func explicitNullClearsInheritedFieldsAndMutuallyExclusivePreeditingVsCase() throws {
    let yaml = """
    preeditHeight: 24
    toolbarHeight: 44
    keyboardHeight: 220
    smartBackspace:
      backgroundStyle: funcKeyBg
      foregroundStyle: backspaceIcon
      action: backspace
      repeatAction: backspace
      swipeUpAction: { shortcut: '#deleteText' }
      swipeDownAction: { shortcut: '#undo' }
      uppercased:
        foregroundStyle: deleteForwardIcon
        action: deleteForward
        swipeDownAction: ~
      capsLocked:
        foregroundStyle: capsDeleteIcon
      preediting:
        foregroundStyle: clearIcon
        action: { shortcut: '#重输' }
        repeatAction: ~
    """
    let layout = try CSkinYAMLParser.parseKeyboardLayout(yaml: yaml)
    let btn = try #require(layout.buttons["smartBackspace"])

    // Uppercased: clears swipeDownAction via `~`, inherits repeatAction
    let upper = CSkinStateResolver.resolve(button: btn, context: CSkinRuntimeContext(keyboardCase: .uppercased))
    #expect(upper.action == .deleteForward)
    #expect(upper.repeatAction == .backspace)
    #expect(upper.swipeUpAction == .shortcut(.deleteText))
    #expect(upper.swipeDownAction == nil)
    #expect(upper.foregroundStyle == ["deleteForwardIcon"])

    // CapsLocked: stacks on top of uppercased (inherits action & cleared swipeDownAction)
    let caps = CSkinStateResolver.resolve(button: btn, context: CSkinRuntimeContext(keyboardCase: .capsLocked))
    #expect(caps.action == .deleteForward)
    #expect(caps.swipeDownAction == nil)
    #expect(caps.foregroundStyle == ["capsDeleteIcon"])

    // Preediting while CapsLocked: preediting is mutually exclusive with uppercased/capsLocked!
    let preedit = CSkinStateResolver.resolve(
      button: btn,
      context: CSkinRuntimeContext(isPreediting: true, keyboardCase: .capsLocked)
    )
    #expect(preedit.action == .shortcut(.clearPreedit))
    #expect(preedit.repeatAction == nil)
    #expect(preedit.swipeDownAction == .shortcut(.undo))
    #expect(preedit.foregroundStyle == ["clearIcon"])
  }

  @Test("Skin state toggle/set actions and exact-only $ variable substitution")
  func skinStateActionsAndExactVariableSubstitution() {
    var skinStates: [String: String] = [:]
    let toggle = CSkinAction.toggleSkinState(CSkinToggleStatePayload(key: "panel", values: [nil, "edit", "num"]))
    #expect(CSkinStateResolver.applySkinStateAction(toggle, to: &skinStates))
    #expect(skinStates["panel"] == "edit")
    #expect(CSkinStateResolver.applySkinStateAction(toggle, to: &skinStates))
    #expect(skinStates["panel"] == "num")
    #expect(CSkinStateResolver.applySkinStateAction(toggle, to: &skinStates))
    #expect(skinStates["panel"] == nil)

    let setEdit = CSkinAction.setSkinState(CSkinSetStatePayload(key: "panel", value: "edit"))
    #expect(CSkinStateResolver.applySkinStateAction(setEdit, to: &skinStates))
    #expect(skinStates["panel"] == "edit")

    let clearEdit = CSkinAction.setSkinState(CSkinSetStatePayload(key: "panel", value: "false"))
    #expect(CSkinStateResolver.applySkinStateAction(clearEdit, to: &skinStates))
    #expect(skinStates["panel"] == nil)

    // Exact-only $ variable substitution: literal "$" and hair spaces MUST NOT be altered!
    let ctx = CSkinRuntimeContext(
      returnKeyTypeRawValue: 6,
      rimeSchemaName: "中文九键",
      rimePreedit: "ni hao",
      rimeFirstCandidate: "你好",
      rimeFirstCandidateComment: "ni hao"
    )
    #expect(CSkinStateResolver.resolveText("$", context: ctx) == "$")
    #expect(CSkinStateResolver.resolveText("$100", context: ctx) == "$100")
    #expect(CSkinStateResolver.resolveText("A\u{200A}B\u{200A}C", context: ctx) == "A\u{200A}B\u{200A}C")
    #expect(CSkinStateResolver.resolveText("$rimeSchemaName", context: ctx) == "中文九键")
    #expect(CSkinStateResolver.resolveText("$returnKeyType", context: ctx) == "搜索")
    #expect(CSkinStateResolver.resolveText("$rimePreedit", context: ctx) == "ni hao")
    #expect(CSkinStateResolver.resolveText("$rimeCandidate", context: ctx) == "你好")
    #expect(CSkinStateResolver.resolveText("$rimeCandidateComment", context: ctx) == "ni hao")
  }

  @Test("Non-merge keys do not penetrate YAML << merge alias")
  func nonMergeKeysDoNotInheritThroughMergeAlias() throws {
    let yaml = """
    preeditHeight: 24
    toolbarHeight: 44
    keyboardHeight: 220
    _base:
      collBase: &collBase
        type: symbols
        maxColumns: 9
        insets: { top: 4, left: 4, bottom: 4, right: 4 }
    derivedBtn:
      <<: *collBase
      action: space
    """
    let layout = try CSkinYAMLParser.parseKeyboardLayout(yaml: yaml)
    // `type` does NOT penetrate `<<`, so derivedBtn remains a button (not a collection) while inheriting `insets`!
    let btn = try #require(layout.buttons["derivedBtn"])
    #expect(btn.insets == CSkinInsets(top: 4, left: 4, bottom: 4, right: 4))
    #expect(btn.action == .space)
    #expect(layout.collections["derivedBtn"] == nil)
  }
}
