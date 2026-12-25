// The code signing calls exist on the Mac only.
#if os(macOS)
import Foundation
import Security

/// Who signed a piece of code, as far as the updater cares.
///
/// Ad-hoc is what `codesign --sign -` produces: a signature with nobody behind it, different for every
/// build. Signed is an identity that survives a rebuild: a Developer ID, named by its team.
public enum CodeIdentity {
    public enum Kind: Sendable, Equatable {
        case unsigned
        case adHoc
        case signed(identity: String)
    }

    /// The running process.
    public static func current() -> Kind {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return .unsigned }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return .unsigned }
        return kind(of: staticCode)
    }

    /// A bundle on disk, asked about before it replaces the running copy.
    public static func kind(ofBundleAt url: URL) -> Kind {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess, let staticCode else { return .unsigned }
        // A bundle that was changed after signing is nobody's.
        guard SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), nil) == errSecSuccess else {
            return .unsigned
        }
        return kind(of: staticCode)
    }

    private static func kind(of code: SecStaticCode) -> Kind {
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let info = information as? [String: Any], info[kSecCodeInfoIdentifier as String] != nil else { return .unsigned }
        let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        if flags & SecCodeSignatureFlags.adhoc.rawValue != 0 { return .adHoc }
        if let team = info[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty { return .signed(identity: team) }
        return .adHoc
    }
}
#endif
