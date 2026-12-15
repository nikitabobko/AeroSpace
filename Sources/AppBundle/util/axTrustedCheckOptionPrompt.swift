@preconcurrency @unsafe import ApplicationServices

private let axTrustedCheckOptionPrompt: String = unsafe kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String

func axTrustedCheckOptions(prompt: Bool) -> CFDictionary {
    var options: [String: Any] = [axTrustedCheckOptionPrompt: prompt]
    if #available(macOS 27.3, *) {
        // Resolve the 27.3 constants at runtime for builds made with older SDKs.
        let bundle = CFBundleGetBundleWithIdentifier("com.apple.ApplicationServices" as CFString)
        func constant(_ name: String) -> String {
            let address = unsafe CFBundleGetDataPointerForName(bundle, name as CFString)!
            return unsafe address.load(as: CFString.self) as String
        }
        options[constant("kAXTrustedCheckOptionTargetBundleIdentifier")] = constant("kAXTrustedCheckTargetAllApplications")
    }
    return options as CFDictionary
}
