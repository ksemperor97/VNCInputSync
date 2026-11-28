// 한/영 state of this Mac as "ko"/"en", shared by inputsource (remote side) and vnc-inputsync (watching side).
// "ko"/"en" instead of exact IDs because each Mac may use a different English layout (ABC, US ...).
import Carbon
import Foundation

func prop(_ s: TISInputSource, _ key: CFString) -> AnyObject? {
    guard let p = TISGetInputSourceProperty(s, key) else { return nil }
    return Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue()
}

func sourceID(_ s: TISInputSource) -> String { prop(s, kTISPropertyInputSourceID) as? String ?? "?" }

func isKorean(_ s: TISInputSource) -> Bool {
    let langs = prop(s, kTISPropertyInputSourceLanguages) as? [String] ?? []
    return langs.first == "ko" || sourceID(s).contains("Korean")
}

func state(_ s: TISInputSource) -> String { isKorean(s) ? "ko" : "en" }

func currentSource() -> TISInputSource { TISCopyCurrentKeyboardInputSource().takeRetainedValue() }

func currentState() -> String { state(currentSource()) }

/// Enabled keyboard sources the user can switch to (input methods without modes, like the Korean parent, excluded).
func selectableSources() -> [TISInputSource] {
    let filter = [kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource!,
                  kTISPropertyInputSourceIsSelectCapable: true] as CFDictionary
    let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] ?? []
    return list.filter { (prop($0, kTISPropertyInputSourceType) as? String) != (kTISTypeKeyboardInputMethodWithoutModes as String) }
}

/// Switch to the first enabled Korean input mode ("ko") or ASCII keyboard layout ("en"). Returns false if none.
@discardableResult
func selectState(_ want: String) -> Bool {
    if currentState() == want { return true }
    let target = selectableSources().first {
        state($0) == want && (want == "ko" || (prop($0, kTISPropertyInputSourceIsASCIICapable) as? Bool ?? false))
    }
    guard let target else { return false }
    return TISSelectInputSource(target) == noErr
}

func epochMillis() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
