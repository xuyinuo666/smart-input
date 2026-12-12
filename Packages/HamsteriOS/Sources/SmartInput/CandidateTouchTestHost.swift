#if DEBUG && targetEnvironment(simulator)
import HamsterSkinEngineCore
import HamsterSkinEngineUI
import UIKit

/// Deterministic simulator fixture. No Rime session or real input is required.
public final class CandidateTouchTestHost: UIViewController {
  public override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    let directory = Bundle.main.bundleURL.appendingPathComponent("SmartInput/BundledSkins/iOS原生九键")
    guard let package = try? CSkinLoader.loadDirectory(at: directory, isBundled: true, validateAllPairs: false) else {
      return
    }
    let input = UIInputView(frame: .zero, inputViewStyle: .keyboard)
    let keyboard = CSkinKeyboardRootView(frame: .zero)
    input.translatesAutoresizingMaskIntoConstraints = false
    keyboard.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(input)
    input.addSubview(keyboard)
    keyboard.inlineInputMode = true
    keyboard.load(skin: package, keyboardType: "pinyin", appearance: .light, device: .phone, orientation: .portrait)
    NSLayoutConstraint.activate([
      input.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      input.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      input.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -40),
      input.heightAnchor.constraint(equalToConstant: keyboard.preferredTotalHeight),
      keyboard.leadingAnchor.constraint(equalTo: input.leadingAnchor),
      keyboard.trailingAnchor.constraint(equalTo: input.trailingAnchor),
      keyboard.topAnchor.constraint(equalTo: input.topAnchor),
      keyboard.bottomAnchor.constraint(equalTo: input.bottomAnchor),
    ])
    let items = ["啊", "😮", "😟", "😧", "阿", "吖", "锕", "腌"].enumerated().map {
      CSkinCandidateItem(index: $0.offset, text: $0.element)
    }
    keyboard.updateRuntimeContext(CSkinRuntimeContext(isPreediting: true, hasText: true))
    keyboard.updateCandidates(items, t9PinyinSyllables: ["a", "b", "c", "2"], preeditText: "a", isComposing: true)
  }
}
#endif
