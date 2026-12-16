import Foundation
import SwiftUI

// Canvas (status-bar geometry) tweaker: writes canvas_width /
// canvas_height in IOMobileGraphicsFamily preferences via the
// hotd0g sandbox escape (Simon Münch / lostfnm, GPL-3.0,
// https://github.com/lostfnm/hotd0g). The shim files
// Hotd0gShim.h/.m are from that project; this Swift layer is
// original. SPDX-License-Identifier: GPL-3.0-or-later.
//
// Safety: raw backup in Documents/Backups before first write,
// timestamped .bak next to the plist when writable, restore
// button, reboot required after any change.

@MainActor
final class CanvasTweaker: ObservableObject {
    static let plistPath =
        "/private/var/mobile/Library/Preferences/" +
        "com.apple.iokit.IOMobileGraphicsFamily.plist"
    static let libraryPath = "/private/var/mobile/Library"

    @Published var status = "Canvas non lu."
    @Published var currentCanvas: String?
    @Published var hasBackup = false

    private var backupURL: URL {
        let docs = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent(
            "Backups/IOMobileGraphicsFamily-original.plist")
    }

    init() {
        hasBackup = FileManager.default.fileExists(atPath: backupURL.path)
    }

    private func dict(_ value: Any?) -> [AnyHashable: Any] {
        value as? [AnyHashable: Any] ?? [:]
    }

    /// hotd0g grant sequence. First grant targets Library itself
    /// (exploit quirk: first write must land there), then the
    /// Preferences folder holding the graphics plist.
    private func grantAccess() -> Bool {
        let connect = dict(hd_connect())
        guard connect["ok"] as? Bool == true else {
            status = "hotd0g : connexion XPC refusée."
            return false
        }
        // Order matters: hd_grant bootstraps the carrier
        // bookmark hd_fid_grant / hd_photos_grant need.
        let prefs = "/private/var/mobile/Library/Preferences"
        var lastError: Any = "?"
        var anyOK = false
        for path in [prefs, Self.libraryPath] {
            for grant in [dict(hd_grant(path)),
                          dict(hd_fid_grant(path)),
                          dict(hd_photos_grant(path))] {
                if grant["ok"] as? Bool == true { anyOK = true }
                else {
                    lastError = grant["error"] ??
                        grant["detail"] ?? lastError
                }
            }
        }
        // Plist may not exist yet (system default canvas), so
        // success is a granted route or a writable directory.
        if anyOK || FileManager.default.isWritableFile(atPath: prefs) {
            return true
        }
        status = "hotd0g : accès Preferences refusé (\(lastError))."
        return false
    }

    private func readPlist() -> [String: Any]? {
        guard let data = try? Data(
            contentsOf: URL(fileURLWithPath: Self.plistPath)),
              let plist = try? PropertyListSerialization.propertyList(
                from: data, format: nil) as? [String: Any]
        else { return nil }
        return plist
    }

    func probe() {
        guard grantAccess() else { return }
        guard let plist = readPlist() else {
            status = "Accès hotd0g OK, plist absent : " +
                "canvas par défaut du système."
            currentCanvas = "défaut système"
            return
        }
        let w = plist["canvas_width"] as? Int
        let h = plist["canvas_height"] as? Int
        currentCanvas = (w != nil && h != nil) ? "\(w!)×\(h!)" : "défaut système"
        status = "Canvas actuel : \(currentCanvas!)."
    }

    private func makeBackups() -> Bool {
        // Absent plist = system default; back up an empty dict
        // so restore returns to default geometry.
        let raw = (try? Data(
            contentsOf: URL(fileURLWithPath: Self.plistPath))) ??
            (try? PropertyListSerialization.data(
                fromPropertyList: [String: Any](),
                format: .binary, options: 0)) ?? Data()
        if !hasBackup {
            try? FileManager.default.createDirectory(
                at: backupURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            guard (try? raw.write(to: backupURL)) != nil
            else { return false }
            hasBackup = true
        }
        // Timestamped .bak next to the original, best effort.
        let stamp = Int(Date().timeIntervalSince1970)
        try? raw.write(to: URL(fileURLWithPath:
            Self.plistPath + ".\(stamp).bak"))
        return true
    }

    private func writePlist(_ plist: [String: Any]) -> Bool {
        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: plist, format: .binary, options: 0)
        else { return false }
        let fd = open(Self.plistPath, O_WRONLY | O_CREAT, 0o644)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard ftruncate(fd, 0) == 0 else { return false }
        let written = data.withUnsafeBytes { buffer in
            write(fd, buffer.baseAddress, data.count)
        }
        return written == data.count && fsync(fd) == 0
    }

    func apply(width: Int, height: Int) {
        guard grantAccess() else { return }
        // First-write quirk: touch Library before Preferences.
        let marker = Self.libraryPath + "/.dynamicpeninsula26-canvas"
        try? Data().write(to: URL(fileURLWithPath: marker))
        guard makeBackups() else {
            status = "Backup canvas impossible, écriture annulée."
            return
        }
        var plist = readPlist() ?? [:]
        plist["canvas_width"] = width
        plist["canvas_height"] = height
        guard writePlist(plist),
              let check = readPlist(),
              check["canvas_width"] as? Int == width,
              check["canvas_height"] as? Int == height
        else {
            status = "Écriture canvas ou vérification échouée. " +
                "Restaure le backup avant de redémarrer."
            return
        }
        currentCanvas = "\(width)×\(height)"
        status = "Canvas \(width)×\(height) écrit et vérifié. " +
            "Redémarre l'iPhone pour appliquer."
    }

    func restore() {
        guard grantAccess() else { return }
        guard let raw = try? Data(contentsOf: backupURL),
              let plist = try? PropertyListSerialization.propertyList(
                from: raw, format: nil) as? [String: Any],
              writePlist(plist)
        else {
            status = "Restauration canvas échouée."
            return
        }
        status = "Canvas d'origine restauré. Redémarre l'iPhone."
        probe()
    }
}

struct CanvasTweakerView: View {
    @StateObject private var canvas = CanvasTweaker()
    @State private var confirmApply = false
    @State private var pending: (Int, Int, String) = (1179, 2556, "14 Pro")

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Canvas (géométrie barre de statut)")
                .font(.headline)
            Text(canvas.status)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
            Button("Lire le canvas actuel") { canvas.probe() }
                .buttonStyle(.bordered)
            LazyVGrid(columns: [GridItem(.flexible()),
                                GridItem(.flexible())], spacing: 8) {
                ForEach([(1170, 2532, "Natif 13"),
                         (1179, 2556, "14 Pro"),
                         (1290, 2796, "14 Pro Max"),
                         (1206, 2622, "16 Pro"),
                         (1320, 2868, "16 Pro Max"),
                         (1260, 2736, "Air")],
                        id: \.0) { preset in
                    Button("\(preset.2) \(preset.0)×\(preset.1)") {
                        pending = preset
                        confirmApply = true
                    }
                    .buttonStyle(.bordered)
                }
            }
            Button("Restaurer le canvas d'origine") { canvas.restore() }
                .buttonStyle(.bordered)
                .disabled(!canvas.hasBackup)
            Text("Style VisibleIsland (référence commu, iPhone 13) : " +
                 "fenêtre île à y=24 pt, bannières à y=40 pt, soit " +
                 "l'île juste sous l'encoche. Appariement conseillé " +
                 "pour approcher ça sans jailbreak : subtype 14 Pro " +
                 "(2556) + canvas 1179×2556. Backup avant écriture, " +
                 "redémarrage requis. Ne mets pas à jour iOS.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.5))
        }
        .alert("Écrire le canvas \(pending.2) ?",
               isPresented: $confirmApply) {
            Button("Annuler", role: .cancel) {}
            Button("Écrire", role: .destructive) {
                canvas.apply(width: pending.0, height: pending.1)
            }
        } message: {
            Text("Le plist graphics original est sauvegardé avant. " +
                 "Redémarrage requis après écriture.")
        }
    }
}
