import Foundation
import SwiftUI
import UniformTypeIdentifiers

// Dynamic Island tweaker: edits ArtworkDeviceSubType in the
// MobileGestalt cache on-device via the worse_query sandbox
// escape (Taj C / forcequitOS, GPL-3.0; technique adapted from
// the public description and WorstGestalt's Swift port).
// SPDX-License-Identifier: GPL-3.0-or-later for this file.
//
// Safety rules: probe is read-only; every write is preceded by
// a raw-bytes backup in Documents/Backups; writes are in place
// (open/ftruncate/write/fsync) and verified by re-reading.

enum WorseQuery {
    private typealias CreateFn = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias U64Fn = @convention(c) (UnsafeMutableRawPointer?, UInt64) -> Void
    private typealias ObjFn = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void
    private typealias GetSingleFn = @convention(c) (UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?
    private typealias FreeFn = @convention(c) (UnsafeMutableRawPointer?) -> Void
    private typealias CopyTokenFn = @convention(c) (UnsafeMutableRawPointer?) -> UnsafeMutablePointer<CChar>?
    private typealias ConsumeFn = @convention(c) (UnsafePointer<CChar>?) -> Int64
    private typealias ReleaseFn = @convention(c) (Int64) -> Void
    private typealias XPCStringFn = @convention(c) (UnsafePointer<CChar>?) -> UnsafeMutableRawPointer?

    private static var rtldDefault: UnsafeMutableRawPointer? {
        UnsafeMutableRawPointer(bitPattern: -2)
    }

    private static func cleanSymlink(_ group: String) {
        guard let root = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return }
        let caches = root.appendingPathComponent("Library/Caches")
        try? FileManager.default.removeItem(at: caches)
        try? FileManager.default.createDirectory(
            at: caches, withIntermediateDirectories: false)
    }

    /// Returns sandbox extension handle >= 0, or negative error:
    /// -255 target missing, -1 app group inaccessible,
    /// -2 symbols unresolved, -3 query creation failed,
    /// -4 symlink failed, -5 query rejected, -6 no token.
    static func run(target: String, group: String) -> Int64 {
        var st = stat()
        if lstat(target, &st) != 0 { return -255 }
        guard let root = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return -1 }
        let caches = root.appendingPathComponent("Library/Caches").path
        guard let mgr = dlopen(
            "/usr/lib/system/libsystem_containermanager.dylib",
            RTLD_NOW | RTLD_LOCAL) else { return -2 }
        defer { dlclose(mgr) }
        func fn<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(mgr, name).map { unsafeBitCast($0, to: type) }
        }
        guard let queryCreate = fn("container_query_create", CreateFn.self),
              let setClass = fn("container_query_set_class", U64Fn.self),
              let setGroups = fn("container_query_set_group_identifiers", ObjFn.self),
              let setFlags = fn("container_query_operation_set_flags", U64Fn.self)
                ?? fn("container_query_set_flags", U64Fn.self),
              let setPart = fn("container_query_operation_set_part", U64Fn.self)
                ?? fn("container_query_set_part", U64Fn.self),
              let getSingle = fn("container_query_get_single_result", GetSingleFn.self),
              let queryFree = fn("container_query_free", FreeFn.self),
              let copyToken = fn("container_copy_sandbox_token", CopyTokenFn.self),
              let consume = dlsym(rtldDefault, "sandbox_extension_consume")
                .map({ unsafeBitCast($0, to: ConsumeFn.self) })
        else { return -2 }
        guard let query = queryCreate() else { return -3 }
        defer { queryFree(query) }
        setClass(query, 7)
        let identifier = dlsym(rtldDefault, "xpc_string_create")
            .map { unsafeBitCast($0, to: XPCStringFn.self) }?(group)
        setGroups(query, identifier)
        setPart(query, 3)
        setFlags(query, 0x0000008000000000)
        let files = FileManager.default
        try? files.removeItem(atPath: caches)
        guard (try? files.createSymbolicLink(
            atPath: caches, withDestinationPath: target)) != nil
        else { return -4 }
        guard let result = getSingle(query) else {
            cleanSymlink(group)
            return -5
        }
        guard let token = copyToken(result) else {
            cleanSymlink(group)
            return -6
        }
        let handle = consume(token)
        free(token)
        cleanSymlink(group)
        return handle
    }

    static func release(_ handle: Int64) {
        guard handle >= 0,
              let raw = dlsym(rtldDefault, "sandbox_extension_release")
        else { return }
        unsafeBitCast(raw, to: ReleaseFn.self)(handle)
    }
}

struct IntelligenceCapability: Identifiable {
    let id: String
    let title: String
    let key: String
    var extraKeys: [String] = []
}

@MainActor
final class GestaltTweaker: ObservableObject {
    static let appGroup = "group.com.dev.pamplemouche.apps"
    static let gestaltPath =
        "/private/var/containers/Shared/SystemGroup/" +
        "systemgroup.com.apple.mobilegestaltcache/Library/Caches/" +
        "com.apple.MobileGestalt.plist"
    static let artworkKey = "oPeik/9e8lQWMszEjbPzng"
    // Dynamic Island capability flag in CacheExtra. Current
    // iOS 27 tools (GestaltX, mond) write it together with the
    // artwork subtype; subtype alone is the older route.
    static let capabilityKey = "YlEtTtHlNesRBMal1CqRaA"
    // Apple Intelligence: DeviceSupportsGenerativeModelSystems
    // flag + temporary ProductType spoof (iPhone16,2 = 15 Pro).
    // Original ProductType is saved for exact restoration.
    static let aiKey = "A62OafQ85EJAiiqKn4agtg"
    // Siri AI mode preset (GestaltX, iOS 27): SiriMode = 2.
    static let siriModeKey = "SiriMode"
    // RegionCode: Siri AI is DMA-blocked in the EU; GestaltX
    // sets RegionCode to LL (US) to attempt activation.
    static let regionCodeKey = "h63QSdBCiT/z0WU6rdQv6Q"
    static let productTypeKey = "h9jDsbgj7xIVeIQ8S3/X3Q"
    // Hardware identity (GestaltX GestaltKeys, GPL-3.0,
    // verified in source e4dd894): all String values.
    // productType above, hardwareModel = board,
    // cpu = chip id, modelNumber = regulatory model.
    static let hardwareModelKey = "oYicEKzVTz4/CxxE05pEgQ"
    static let cpuKey = "5pYKlGnYYBzGvAlIU8RjEQ"
    static let modelNumberKey = "97JDvERpVwO+GHtthIh7hA"
    static let hardwareIdentityKeys = [
        productTypeKey, hardwareModelKey, cpuKey, modelNumberKey]
    // Device-specific AI spoof: iPhone -> 15 Pro,
    // iPad -> iPad Pro M4 (sneakyf1shy tutorial).
    static var aiSpoofProductType: String {
        UIDevice.current.userInterfaceIdiom == .pad
            ? "iPad16,3" : "iPhone16,2"
    }
    static var aiSpoofLabel: String {
        UIDevice.current.userInterfaceIdiom == .pad
            ? "iPad Pro M4" : "15 Pro"
    }
    // Extra Intelligence capability flags (GestaltX
    // Capabilities.swift, GPL-3.0, cross-checked against
    // MGKeys/Nugget/mond): each is advertised with value 1
    // and needs a restart. Photos Clean Up is NOT covered
    // by the generative-model flag above, which is why it
    // stays missing after a plain AI activation. Image
    // Playground has no known flag in GestaltX.
    static let intelligenceCapabilities:
        [IntelligenceCapability] = [
        .init(id: "photosCleanUp",
              title: "Photos Clean Up (gomme magique)",
              key: "XNCjqOupLM/S8fNyxRNQTA"),
        .init(id: "audioIntelligence",
              title: "Audio Intelligence",
              key: "rb2tKZxlj0Gm2tBmUQSLqQ"),
        .init(id: "personalTranslator",
              title: "Personal Translator",
              key: "M1n2sAqf33NAOgZRGxQYBA"),
        .init(id: "handwritingSynthesis",
              title: "Handwriting Synthesis",
              key: "YgYIIViDt1kgzyIsIV61vA"),
        .init(id: "alwaysListeningSiri",
              title: "Hey Siri toujours à l'écoute",
              key: "TusANsf9Lfe3P/9fIXXSrQ"),
        .init(id: "chargeLimit",
              title: "Limite de charge 80 %",
              key: "37NVydb//GP/GrhuTN+exg"),
        .init(id: "bootChime",
              title: "Son de démarrage / extinction",
              key: "QHxt+hGLaBPbQJbXiUJX3w"),
        .init(id: "actionButton",
              title: "Bouton Action (réglages)",
              key: "cT44WE1EohiwRzhsZ8xEsw"),
        // Always-On Display: two Boolean keys together
        // (GestaltX caution preset). iPhone OLED 60 Hz:
        // burn-in risk. iPad LCD: grey blacks, heavy
        // backlight drain, no burn-in.
        .init(id: "alwaysOnDisplay",
              title: "Always-On Display",
              key: "2OOJf1VhaM7NxfRok3HbWQ",
              extraKeys: ["j8/Omm6s1lsmTDFsXjsBfA"]),
        .init(id: "liquidGlassLowPower",
              title: "Liquid Glass basse consommation",
              key: "SAGvsp6O6kAQ4fEfDJpC4Q"),
        .init(id: "parallaxOff",
              title: "Parallaxe fond d'écran (off)",
              key: "UIParallaxCapability"),
    ]

    @Published var status = "Sonde non lancée."
    @Published var currentSubtype: Int?
    @Published var probeOK = false
    @Published var hasBackup = false
    @Published var diagnostic = ""
    @Published var aiEnabled = false
    @Published var siriAIEnabled = false
    @Published var capabilityEnabled: [String: Bool] = [:]

    var backupURL: URL {
        let docs = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent(
            "Backups/MobileGestalt-original.plist")
    }

    private var savedProductTypeURL: URL {
        backupURL.deletingLastPathComponent()
            .appendingPathComponent("ProductType-original.txt")
    }

    private var savedRegionCodeURL: URL {
        backupURL.deletingLastPathComponent()
            .appendingPathComponent("RegionCode-original.txt")
    }

    /// Original values of the extra capability keys, so
    /// disabling restores exactly what was there (a key
    /// recorded as "__absent__" is removed again).
    private var savedCapabilitiesURL: URL {
        backupURL.deletingLastPathComponent()
            .appendingPathComponent("Capabilities-original.plist")
    }

    init() {
        aiEnabled = FileManager.default.fileExists(
            atPath: savedProductTypeURL.path)
        for capability in Self.intelligenceCapabilities {
            capabilityEnabled[capability.id] =
                UserDefaults.standard.bool(
                    forKey: "capability.\(capability.id)")
        }
        hasBackup = FileManager.default.fileExists(atPath: backupURL.path)
        let groups = signedAppGroups()
        let containers = groups.map { g in
            FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: g)?
                .path ?? "conteneur nil"
        }
        diagnostic = "Bundle: \(Bundle.main.bundleIdentifier ?? "?")\n" +
            "Groupes signés: \(groups.joined(separator: ", "))\n" +
            "Conteneur: \(containers.joined(separator: ", "))\n" +
            "Profil: \(profileSummary())"
    }

    /// Entitlements of the embedded provisioning profile, so a
    /// container-nil can be blamed on profile vs signer exactly.
    func profileSummary() -> String {
        guard let url = Bundle.main.url(
                forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>"),
              let plistData = String(text[start.lowerBound..<end.upperBound])
                .data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(
                from: plistData, format: nil) as? [String: Any],
              let ent = plist["Entitlements"] as? [String: Any]
        else { return "illisible" }
        let appID = ent["application-identifier"] as? String ?? "?"
        let groups = (ent["com.apple.security.application-groups"]
            as? [String])?.joined(separator: ",") ?? "aucun groupe"
        return "\(appID) | \(groups)"
    }

    /// App Groups actually present in the signed entitlements,
    /// read via csops. Signers may rename or re-provision the
    /// group; the exact name does not matter for the escape.
    private func signedAppGroups() -> [String] {
        typealias CsopsFn = @convention(c) (
            pid_t, UInt32, UnsafeMutableRawPointer?, Int) -> Int32
        guard let raw = dlsym(
            UnsafeMutableRawPointer(bitPattern: -2), "csops")
        else { return [Self.appGroup] }
        let csops = unsafeBitCast(raw, to: CsopsFn.self)
        // CS_OPS_ENTITLEMENTS_BLOB = 7
        var size = 0
        _ = csops(getpid(), 7, nil, 0)
        var buffer = [UInt8](repeating: 0, count: 65536)
        let result = buffer.withUnsafeMutableBytes {
            csops(getpid(), 7, $0.baseAddress, $0.count)
        }
        guard result == 0 else { return [Self.appGroup] }
        // Blob: magic(4) + length(4) + XML plist.
        let length = buffer[4..<8].reduce(0) { ($0 << 8) | Int($1) }
        guard length > 8, length <= buffer.count,
              let plist = try? PropertyListSerialization.propertyList(
                from: Data(buffer[8..<length]), format: nil)
                as? [String: Any],
              let groups = plist[
                "com.apple.security.application-groups"] as? [String],
              !groups.isEmpty
        else { return [Self.appGroup] }
        _ = size
        return groups
    }

    private func withAccess<T>(_ body: () throws -> T) rethrows -> T? {
        var lastCode: Int64 = -1
        for group in signedAppGroups() {
            let handle = WorseQuery.run(
                target: Self.gestaltPath, group: group)
            if handle >= 0 {
                defer { WorseQuery.release(handle) }
                return try body()
            }
            lastCode = handle
        }
        status = "Escape refusé (code \(lastCode)). " +
            "Aucun App Group valide dans la signature : " +
            "signe avec SideStore/AltStore/Impactor/iLoader, " +
            "ou un profil explicite avec App Groups."
        return nil
    }

    private func readPlist() -> [String: Any]? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: Self.gestaltPath)),
              let plist = try? PropertyListSerialization.propertyList(
                from: data, format: nil) as? [String: Any]
        else { return nil }
        return plist
    }

    private func subtype(of plist: [String: Any]) -> Int? {
        let extra = plist["CacheExtra"] as? [String: Any]
        let artwork = extra?[Self.artworkKey] as? [String: Any]
        return artwork?["ArtworkDeviceSubType"] as? Int
    }

    /// Read-only probe: escape + read + report current subtype.
    func probe() {
        let result: Int?? = withAccess {
            guard let plist = readPlist() else { return nil }
            return subtype(of: plist)
        }
        if let outer = result {
            probeOK = true
            currentSubtype = outer ?? nil
            status = "Sonde verte : MobileGestalt lu. " +
                "Subtype actuel : \(currentSubtype.map(String.init) ?? "absent")."
        }
    }

    private func writeInPlace(_ data: Data) -> Bool {
        let fd = open(Self.gestaltPath, O_WRONLY)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard ftruncate(fd, 0) == 0 else { return false }
        let written = data.withUnsafeBytes { buffer in
            write(fd, buffer.baseAddress, data.count)
        }
        guard written == data.count else { return false }
        return fsync(fd) == 0
    }

    private func makeBackupIfNeeded() -> Bool {
        if hasBackup { return true }
        guard let raw = try? Data(
            contentsOf: URL(fileURLWithPath: Self.gestaltPath))
        else { return false }
        try? FileManager.default.createDirectory(
            at: backupURL.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        guard (try? raw.write(to: backupURL)) != nil else { return false }
        hasBackup = true
        return true
    }

    /// Apply a Dynamic Island subtype preset (2736 = iPhone Air
    /// layout, island lowered under the notch; 2556 = 14 Pro).
    func apply(subtype value: Int) {
        let done: Bool? = withAccess {
            guard makeBackupIfNeeded() else {
                status = "Backup impossible, écriture annulée."
                return false
            }
            guard var plist = readPlist(),
                  var extra = plist["CacheExtra"] as? [String: Any],
                  var artwork = extra[Self.artworkKey] as? [String: Any]
            else {
                status = "Structure MobileGestalt inattendue, annulé."
                return false
            }
            artwork["ArtworkDeviceSubType"] = value
            extra[Self.artworkKey] = artwork
            extra[Self.capabilityKey] = true
            plist["CacheExtra"] = extra
            guard let data = try? PropertyListSerialization.data(
                fromPropertyList: plist, format: .binary, options: 0),
                  writeInPlace(data),
                  let check = readPlist(),
                  subtype(of: check) == value,
                  (check["CacheExtra"] as? [String: Any])?[
                      Self.capabilityKey] as? Bool == true
            else {
                status = "Écriture ou vérification échouée. " +
                    "Restaure le backup avant de redémarrer."
                return false
            }
            currentSubtype = value
            status = "Subtype \(value) + capability écrits et vérifiés. " +
                "Redémarre l'iPhone pour appliquer."
            return true
        }
        _ = done
    }

    func setAppleIntelligence(_ enabled: Bool) {
        let done: Bool? = withAccess {
            guard makeBackupIfNeeded() else {
                status = "Backup impossible, écriture annulée."
                return false
            }
            guard var plist = readPlist(),
                  var extra = plist["CacheExtra"] as? [String: Any]
            else {
                status = "Structure MobileGestalt inattendue, annulé."
                return false
            }
            if enabled {
                if let original = extra[Self.productTypeKey] as? String,
                   !FileManager.default.fileExists(
                       atPath: savedProductTypeURL.path) {
                    try? original.write(
                        to: savedProductTypeURL,
                        atomically: true, encoding: .utf8)
                }
                if let region = extra[Self.regionCodeKey] as? String,
                   !FileManager.default.fileExists(
                       atPath: savedRegionCodeURL.path) {
                    try? region.write(
                        to: savedRegionCodeURL,
                        atomically: true, encoding: .utf8)
                }
                extra[Self.aiKey] = 1
                extra[Self.siriModeKey] = 2
                extra[Self.regionCodeKey] = "LL"
                extra[Self.productTypeKey] = Self.aiSpoofProductType
            } else {
                extra.removeValue(forKey: Self.aiKey)
                extra.removeValue(forKey: Self.siriModeKey)
                if let region = try? String(
                    contentsOf: savedRegionCodeURL, encoding: .utf8) {
                    extra[Self.regionCodeKey] =
                        region.trimmingCharacters(
                            in: .whitespacesAndNewlines)
                }
                if let original = try? String(
                    contentsOf: savedProductTypeURL, encoding: .utf8) {
                    extra[Self.productTypeKey] =
                        original.trimmingCharacters(
                            in: .whitespacesAndNewlines)
                }
            }
            plist["CacheExtra"] = extra
            guard let data = try? PropertyListSerialization.data(
                fromPropertyList: plist, format: .binary, options: 0),
                  writeInPlace(data),
                  let check = readPlist(),
                  let checkExtra = check["CacheExtra"] as? [String: Any],
                  enabled
                    ? (checkExtra[Self.aiKey] as? Int == 1 &&
                       checkExtra[Self.productTypeKey] as? String ==
                           Self.aiSpoofProductType)
                    : (checkExtra[Self.aiKey] == nil)
            else {
                status = "Écriture Apple Intelligence échouée. " +
                    "Restaure le backup avant de redémarrer."
                return false
            }
            if !enabled {
                try? FileManager.default.removeItem(
                    at: savedProductTypeURL)
                try? FileManager.default.removeItem(
                    at: savedRegionCodeURL)
            }
            aiEnabled = enabled
            status = enabled
                ? "Apple Intelligence activée (spoof " +
                  "\(Self.aiSpoofLabel)). Redémarre l'appareil."
                : "Apple Intelligence désactivée, ProductType " +
                  "restauré. Redémarre l'appareil."
            return true
        }
        _ = done
    }

    /// Siri AI only: SiriMode + RegionCode LL, no model
    /// spoof (models already downloaded, Face ID untouched).
    func setSiriAI(_ enabled: Bool) {
        let done: Bool? = withAccess {
            guard makeBackupIfNeeded() else {
                status = "Backup impossible, écriture annulée."
                return false
            }
            guard var plist = readPlist(),
                  var extra = plist["CacheExtra"] as? [String: Any]
            else {
                status = "Structure MobileGestalt inattendue, annulé."
                return false
            }
            if enabled {
                if let region = extra[Self.regionCodeKey] as? String,
                   region != "LL",
                   !FileManager.default.fileExists(
                       atPath: savedRegionCodeURL.path) {
                    try? region.write(
                        to: savedRegionCodeURL,
                        atomically: true, encoding: .utf8)
                }
                extra[Self.aiKey] = 1
                extra[Self.siriModeKey] = 2
                extra[Self.regionCodeKey] = "LL"
            } else {
                extra.removeValue(forKey: Self.siriModeKey)
                if let region = try? String(
                    contentsOf: savedRegionCodeURL, encoding: .utf8) {
                    extra[Self.regionCodeKey] =
                        region.trimmingCharacters(
                            in: .whitespacesAndNewlines)
                }
            }
            plist["CacheExtra"] = extra
            guard let data = try? PropertyListSerialization.data(
                fromPropertyList: plist, format: .binary, options: 0),
                  writeInPlace(data),
                  let check = readPlist(),
                  let checkExtra = check["CacheExtra"] as? [String: Any],
                  enabled
                    ? (checkExtra[Self.siriModeKey] as? Int == 2 &&
                       checkExtra[Self.regionCodeKey] as? String == "LL")
                    : (checkExtra[Self.siriModeKey] == nil)
            else {
                status = "Écriture Siri AI échouée. " +
                    "Restaure le backup avant de redémarrer."
                return false
            }
            siriAIEnabled = enabled
            status = enabled
                ? "Siri AI activé (SiriMode 2, région LL). " +
                  "Redémarre l'iPhone."
                : "Siri AI désactivé, région restaurée. " +
                  "Redémarre l'iPhone."
            return true
        }
        _ = done
    }

    /// One extra Intelligence capability flag (Photos
    /// Clean Up & co.): value 1 to advertise, exact
    /// original restored on disable, restart required.
    /// Hardware/region/model downloads still decide
    /// whether the feature really appears.
    func setCapability(id: String, title: String,
                       key: String, enabled: Bool,
                       extraKeys: [String] = []) {
        let allKeys = [key] + extraKeys
        let done: Bool? = withAccess {
            guard makeBackupIfNeeded() else {
                status = "Backup impossible, écriture annulée."
                return false
            }
            guard var plist = readPlist(),
                  var extra = plist["CacheExtra"] as? [String: Any]
            else {
                status = "Structure MobileGestalt inattendue, annulé."
                return false
            }
            var saved = (NSDictionary(
                contentsOf: savedCapabilitiesURL)
                as? [String: Any]) ?? [:]
            for k in allKeys {
                if enabled {
                    if saved[k] == nil {
                        saved[k] = extra[k] ?? "__absent__"
                    }
                    // Boolean, not Int 1: plist type matters.
                    // Parallax is the exception: 0 disables it.
                    if k == "UIParallaxCapability" {
                        extra[k] = 0
                    } else {
                        extra[k] = true
                    }
                } else if let original = saved[k] {
                    if (original as? String) == "__absent__" {
                        extra.removeValue(forKey: k)
                    } else {
                        extra[k] = original
                    }
                } else {
                    extra.removeValue(forKey: k)
                }
            }
            (saved as NSDictionary).write(
                to: savedCapabilitiesURL, atomically: true)
            plist["CacheExtra"] = extra
            guard let data = try? PropertyListSerialization.data(
                fromPropertyList: plist, format: .binary, options: 0),
                  writeInPlace(data),
                  let check = readPlist(),
                  let checkExtra = check["CacheExtra"] as? [String: Any],
                  allKeys.allSatisfy({ k in
                      if !enabled { return true }
                      if k == "UIParallaxCapability" {
                          return checkExtra[k] as? Int == 0
                      }
                      return checkExtra[k] as? Bool == true
                  })
            else {
                status = "Écriture \(title) échouée. " +
                    "Restaure le backup avant de redémarrer."
                return false
            }
            capabilityEnabled[id] = enabled
            UserDefaults.standard.set(
                enabled, forKey: "capability.\(id)")
            status = enabled
                ? "\(title) activé. Redémarre l'iPhone, " +
                  "le modèle peut devoir se télécharger."
                : "\(title) désactivé, valeur d'origine " +
                  "restaurée. Redémarre l'iPhone."
            return true
        }
        _ = done
    }

    /// Step 2 of the community procedure: once models are
    /// downloaded, restore the real ProductType (repairs
    /// Face ID) while keeping the AI flag and SiriMode.
    func finalizeAppleIntelligence() {
        let done: Bool? = withAccess {
            guard makeBackupIfNeeded() else {
                status = "Backup impossible, écriture annulée."
                return false
            }
            guard var plist = readPlist(),
                  var extra = plist["CacheExtra"] as? [String: Any],
                  let original = try? String(
                      contentsOf: savedProductTypeURL,
                      encoding: .utf8)
            else {
                status = "Modèle d'origine introuvable, annulé."
                return false
            }
            let restored = original.trimmingCharacters(
                in: .whitespacesAndNewlines)
            extra[Self.aiKey] = 1
            extra[Self.siriModeKey] = 2
            extra[Self.productTypeKey] = restored
            plist["CacheExtra"] = extra
            guard let data = try? PropertyListSerialization.data(
                fromPropertyList: plist, format: .binary, options: 0),
                  writeInPlace(data),
                  let check = readPlist(),
                  let checkExtra = check["CacheExtra"] as? [String: Any],
                  checkExtra[Self.aiKey] as? Int == 1,
                  checkExtra[Self.siriModeKey] as? Int == 2,
                  checkExtra[Self.productTypeKey] as? String == restored
            else {
                status = "Finalisation AI échouée. " +
                    "Restaure le backup avant de redémarrer."
                return false
            }
            status = "Modèle \(restored) restauré, AI gardée. " +
                "Redémarre l'iPhone, Face ID doit revenir."
            return true
        }
        _ = done
    }


    private func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0,
              size > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0
        else { return nil }
        let value = String(cString: buffer)
        return value.isEmpty ? nil : value
    }

    /// GestaltX Restore Hardware Identity: restore only
    /// product/board/CPU/regulatory model from the original
    /// same-device backup, preserving AI, SiriMode,
    /// RegionCode, island subtype and toggles. Values are
    /// never guessed; any mismatch rejects with no write.
    func restoreHardwareIdentity() {
        let done: Bool? = withAccess {
            guard let raw = try? Data(contentsOf: backupURL),
                  let backup = try? PropertyListSerialization
                      .propertyList(from: raw, format: nil)
                      as? [String: Any],
                  let backupExtra = backup["CacheExtra"]
                      as? [String: Any],
                  var plist = readPlist(),
                  var extra = plist["CacheExtra"] as? [String: Any]
            else {
                status = "Backup d'origine illisible, annulé."
                return false
            }
            // Same-device / same-cache verification.
            guard let backupUUID = backup["CacheUUID"] as? String,
                  let liveUUID = plist["CacheUUID"] as? String,
                  backupUUID.caseInsensitiveCompare(liveUUID)
                      == .orderedSame,
                  let backupCache = backup["CacheData"] as? Data,
                  backupCache == plist["CacheData"] as? Data
            else {
                status = "Backup refusé : CacheUUID/CacheData " +
                    "différents de cet appareil. Aucune écriture."
                return false
            }
            switch (backup["CacheVersion"], plist["CacheVersion"]) {
            case (nil, nil): break
            case (let b?, let l?)
                where String(describing: b) == String(describing: l):
                break
            default:
                status = "Backup refusé : version de cache " +
                    "différente. Aucune écriture."
                return false
            }
            // Same-device identifiers must match exactly,
            // field by field (GestaltX preservesDeviceIdentity).
            let deviceIdentityKeys = [
                "UniqueDeviceID", "re6Zb+zwFKJNlkQTUeT+/w",
                "SerialNumber", "VasUgeSzVyHdB27g2XpN0g",
                "UniqueChipID", "TF31PAB6aO8KAbPyNKSxKA",
            ]
            for key in deviceIdentityKeys {
                switch (backupExtra[key], extra[key]) {
                case (nil, nil):
                    continue
                case (let before?, let after?)
                    where (before as? NSObject) ==
                        (after as? NSObject):
                    continue
                default:
                    status = "Backup refusé : identifiants " +
                        "d'appareil différents. Aucune écriture."
                    return false
                }
            }
            // Kernel-reported physical identity, spoof-proof.
            guard let physicalProduct = sysctlString("hw.machine"),
                  let physicalBoard = sysctlString("hw.model"),
                  backupExtra[Self.productTypeKey] as? String
                      == physicalProduct,
                  (backupExtra[Self.hardwareModelKey] as? String)?
                      .lowercased() == physicalBoard.lowercased()
            else {
                status = "Backup refusé : produit/board du backup " +
                    "ne correspondent pas au matériel réel. " +
                    "Aucune écriture."
                return false
            }
            // CPU cross-check (GestaltX table, iPhone 11-15).
            let expectedCPU: String?
            switch physicalProduct {
            case "iPhone12,1", "iPhone12,3", "iPhone12,5",
                 "iPhone12,8": expectedCPU = "t8030"
            case "iPhone13,1", "iPhone13,2", "iPhone13,3",
                 "iPhone13,4": expectedCPU = "t8101"
            case "iPhone14,2", "iPhone14,3", "iPhone14,4",
                 "iPhone14,5", "iPhone14,6", "iPhone14,7",
                 "iPhone14,8": expectedCPU = "t8110"
            case "iPhone15,2", "iPhone15,3", "iPhone15,4",
                 "iPhone15,5": expectedCPU = "t8120"
            default: expectedCPU = nil
            }
            guard let expectedCPU,
                  backupExtra[Self.cpuKey] as? String == expectedCPU,
                  Self.hardwareIdentityKeys.allSatisfy({
                      (backupExtra[$0] as? String)?.isEmpty == false
                  })
            else {
                status = "Backup refusé : CPU/modèle réglementaire " +
                    "non vérifiables. Aucune écriture."
                return false
            }
            // GestaltX creates a backup before writing: keep
            // the exact pre-restore live plist (AI, island and
            // toggles included) so a failed verification can
            // roll back to this state, not to the original.
            let preRestoreURL = backupURL
                .deletingLastPathComponent()
                .appendingPathComponent(
                    "MobileGestalt-before-identity-restore.plist")
            guard let liveRaw = try? Data(
                      contentsOf: URL(
                          fileURLWithPath: Self.gestaltPath)),
                  (try? liveRaw.write(to: preRestoreURL)) != nil
            else {
                status = "Backup pré-restauration impossible, " +
                    "aucune écriture."
                return false
            }
            for key in Self.hardwareIdentityKeys {
                extra[key] = backupExtra[key]
            }
            plist["CacheExtra"] = extra
            guard let data = try? PropertyListSerialization.data(
                fromPropertyList: plist, format: .binary, options: 0),
                  writeInPlace(data),
                  let check = readPlist(),
                  let checkExtra = check["CacheExtra"] as? [String: Any],
                  Self.hardwareIdentityKeys.allSatisfy({
                      checkExtra[$0] as? String ==
                          backupExtra[$0] as? String
                  })
            else {
                status = "Restauration identité échouée. " +
                    "Restaure le backup avant de redémarrer."
                return false
            }
            status = "Identité matérielle d'origine restaurée " +
                "(\(physicalProduct)), AI/Siri/région/île gardées. " +
                "Redémarre complètement, puis teste Face ID, " +
                "dictée et Siri voix."
            return true
        }
        _ = done
    }

    /// Import an exported backup after validating it really is
    /// a MobileGestalt plist carrying an artwork subtype.
    func importBackup(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        guard let raw = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(
                  from: raw, format: nil) as? [String: Any],
              let importedSubtype = subtype(of: plist)
        else {
            status = "Fichier refusé : pas un MobileGestalt valide."
            return
        }
        try? FileManager.default.createDirectory(
            at: backupURL.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        guard (try? raw.write(to: backupURL)) != nil else {
            status = "Import du backup impossible."
            return
        }
        hasBackup = true
        status = "Backup importé (subtype \(importedSubtype)). " +
            "« Restaurer le backup » l'appliquera."
    }

    func restoreBackup() {
        guard let raw = try? Data(contentsOf: backupURL) else {
            status = "Aucun backup trouvé."
            return
        }
        let done: Bool? = withAccess {
            guard writeInPlace(raw),
                  let check = readPlist()
            else {
                status = "Restauration échouée."
                return false
            }
            currentSubtype = subtype(of: check)
            status = "Backup restauré. Redémarre l'iPhone."
            return true
        }
        _ = done
    }
}

struct GestaltTweakerView: View {
    @StateObject private var tweaker = GestaltTweaker()
    @State private var confirmApply = false
    @State private var confirmHardwareRestore = false
    @State private var importingBackup = false
    @State private var pendingSubtype = 2736

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tweaker Dynamic Island")
                .font(.headline)
            Text(tweaker.diagnostic)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.55))
            Text(tweaker.status)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
            HStack {
                Button("Sonde (lecture seule)") { tweaker.probe() }
                    .buttonStyle(.bordered)
                Button("Preset Air (2736)") {
                    pendingSubtype = 2736
                    confirmApply = true
                }
                .buttonStyle(.borderedProminent)
                .disabled(!tweaker.probeOK)
            }
            Text("Forme et emplacement de l'île, par modèle :")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
            LazyVGrid(columns: [GridItem(.flexible()),
                                GridItem(.flexible())], spacing: 8) {
                ForEach([(2556, "14 Pro"), (2796, "14 Pro Max"),
                         (2976, "15 Pro Max"), (2622, "16 Pro"),
                         (2868, "16 Pro Max"), (2736, "Air")],
                        id: \.0) { preset in
                    Button("\(preset.1) (\(preset.0))") {
                        pendingSubtype = preset.0
                        confirmApply = true
                    }
                    .buttonStyle(.bordered)
                    .disabled(!tweaker.probeOK)
                }
            }
            Toggle("Apple Intelligence / Siri AI",
                   isOn: Binding(
                       get: { tweaker.aiEnabled },
                       set: { tweaker.setAppleIntelligence($0) }))
                .disabled(!tweaker.probeOK && !tweaker.aiEnabled)
            Toggle("Siri AI (région LL, sans spoof modèle)",
                   isOn: Binding(
                       get: { tweaker.siriAIEnabled },
                       set: { tweaker.setSiriAI($0) }))
                .disabled(!tweaker.probeOK && !tweaker.siriAIEnabled)
            Text("Capacités Intelligence en plus (redémarrage " +
                 "requis, modèle à télécharger possible) :")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
            ForEach(GestaltTweaker.intelligenceCapabilities) {
                capability in
                Toggle(capability.title,
                       isOn: Binding(
                           get: {
                               tweaker.capabilityEnabled[
                                   capability.id] ?? false
                           },
                           set: {
                               tweaker.setCapability(
                                   id: capability.id,
                                   title: capability.title,
                                   key: capability.key,
                                   enabled: $0,
                                   extraKeys: capability.extraKeys)
                           }))
                    .disabled(!tweaker.probeOK &&
                              !(tweaker.capabilityEnabled[
                                  capability.id] ?? false))
            }
            Text(UIDevice.current.userInterfaceIdiom == .pad
                 ? "AOD iPad LCD : noir gris, rétroéclairage " +
                   "permanent, pas de burn-in. Idéal branché, " +
                   "coque ouverte sur le bureau."
                 : "AOD iPhone OLED 60 Hz : risque de burn-in " +
                   "et batterie. Test court seulement.")
                .font(.caption)
                .foregroundStyle(.orange.opacity(0.9))
            Button("Finaliser : restaurer mon modèle, garder l'AI") {
                tweaker.finalizeAppleIntelligence()
            }
            .buttonStyle(.bordered)
            .disabled(!tweaker.aiEnabled)
            Text("Spoof temporaire \(GestaltTweaker.aiSpoofProductType) : Face ID peut " +
                 "casser pendant le spoof, modèles pas garantis " +
                 "sur A15, région/langue US souvent requis. " +
                 "Redémarrage requis, ne mets pas à jour iOS " +
                 "(27.3 patche worse_query).")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.5))
            Button("Restaurer l'identité matérielle (Face ID / dictée)") {
                confirmHardwareRestore = true
            }
            .buttonStyle(.borderedProminent)
            .disabled(!tweaker.hasBackup)
            Text("Produit + board + CPU + modèle réglementaire " +
                 "depuis ton backup d'origine vérifié, AI/Siri/" +
                 "région/île gardées. Redémarrage complet requis.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.5))
            Button("Restaurer le backup") { tweaker.restoreBackup() }
                .buttonStyle(.bordered)
                .disabled(!tweaker.hasBackup)
            HStack {
                if tweaker.hasBackup {
                    ShareLink(item: tweaker.backupURL) {
                        Label("Exporter le backup",
                              systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                }
                Button("Importer un backup") { importingBackup = true }
                    .buttonStyle(.bordered)
            }
            .fileImporter(isPresented: $importingBackup,
                          allowedContentTypes: [.propertyList, .data]) {
                result in
                if case .success(let url) = result {
                    tweaker.importBackup(from: url)
                }
            }
            Text("Backup automatique avant écriture. " +
                 "Ne mets pas à jour iOS : l'escape est patché en 27.3.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.5))
        }
        .alert("Restaurer l'identité matérielle ?",
               isPresented: $confirmHardwareRestore) {
            Button("Annuler", role: .cancel) {}
            Button("Restaurer", role: .destructive) {
                tweaker.restoreHardwareIdentity()
            }
        } message: {
            Text("Seuls produit, board, CPU et modèle " +
                 "réglementaire du backup d'origine vérifié " +
                 "sont restaurés. AI, Siri, région et île " +
                 "sont gardées. Redémarrage complet ensuite.")
        }
        .alert("Écrire le subtype \(pendingSubtype) ?",
               isPresented: $confirmApply) {
            Button("Annuler", role: .cancel) {}
            Button("Écrire", role: .destructive) {
                tweaker.apply(subtype: pendingSubtype)
            }
        } message: {
            Text("Le MobileGestalt original est sauvegardé avant. " +
                 "Redémarrage requis après écriture.")
        }
    }
}
