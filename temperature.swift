import Foundation
import IOKit

/// Température du processeur, lue dans la puce SMC. Lecture seule, sans mot de passe.
final class Temperature: @unchecked Sendable {
    static let shared = Temperature()
    private var conn: io_connect_t = 0
    private var capteurs: [String] = []

    private init() {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard s != 0 else { return }
        IOServiceOpen(s, mach_task_self_, 0, &conn)
        IOObjectRelease(s)
        capteurs = choisir()
    }

    /// Apple Silicon : moyenne des capteurs des cœurs (« Tp.. » et « Te.. »).
    /// Intel : le premier capteur du processeur qui répond, sinon la moyenne des cœurs (« TC0C », « TC1C »…).
    private func choisir() -> [String] {
        let toutes = cles()
        let puce = toutes.filter { $0.hasPrefix("Tp") || $0.hasPrefix("Te") }.filter { lire($0) != nil }
        // Sur certaines puces, « ..b » et « ..z » répètent « ..a » et « ..x » avec une marge fixe en plus.
        let marges = ["b": "a", "z": "x"]
        let utiles = puce.filter { c in marges[String(c.last!)].map { !puce.contains(c.dropLast() + $0) } ?? true }
        if !utiles.isEmpty { return utiles }
        if let c = ["TC0F", "TC0E", "TC0D", "TC0P"].first(where: { lire($0) != nil }) { return [c] }
        return toutes.filter { $0.range(of: "^TC[0-9]+[Cc]$", options: .regularExpression) != nil && lire($0) != nil }
    }

    /// En degrés Celsius, ou nil si ce Mac ne donne pas de mesure.
    func processeur() -> Double? {
        let v = capteurs.compactMap(lire)
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    /// Une valeur hors de cette plage vient d'un capteur éteint ou absent.
    private func lire(_ cle: String) -> Double? {
        valeur(cle).flatMap { (10...125).contains($0) ? $0 : nil }
    }

    // Structure de 80 octets : clé@0, taille@28, type@32, résultat@40, commande@42, indice@44, données@48.
    private func appel(_ entree: [UInt8]) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: 80), taille = 80
        guard conn != 0, IOConnectCallStructMethod(conn, 2, entree, 80, &out, &taille) == KERN_SUCCESS,
              out[40] == 0 else { return nil }
        return out
    }

    private func donnees(_ cle: String) -> (type: String, octets: [UInt8])? {
        var q = [UInt8](repeating: 0, count: 80)
        for (i, c) in cle.utf8.reversed().enumerated() where i < 4 { q[i] = c }
        q[42] = 9 // infos de la clé
        guard let meta = appel(q) else { return nil }
        q[28] = meta[28]
        q[42] = 5 // lecture
        guard let r = appel(q) else { return nil }
        return (String(decoding: meta[32..<36].reversed(), as: UTF8.self), Array(r[48..<52]))
    }

    private func valeur(_ cle: String) -> Double? {
        guard let (type, o) = donnees(cle) else { return nil }
        return Self.decoder(type, o)
    }

    /// « flt » : Mac récents. « sp78 » : la plupart des Mac Intel, en 1/256 de degré, octet fort d'abord.
    static func decoder(_ type: String, _ o: [UInt8]) -> Double? {
        switch type {
        case "flt ":
            let v = Double(o.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
            return v.isFinite ? v : nil
        case "sp78": return Double(Int16(bitPattern: UInt16(o[0]) << 8 | UInt16(o[1]))) / 256
        default: return nil
        }
    }

    private func cles() -> [String] {
        guard let n = donnees("#KEY")?.octets else { return [] }
        let total = min(n.reduce(0) { $0 << 8 | Int($1) }, 10_000)
        return (0..<total).compactMap { i in
            var q = [UInt8](repeating: 0, count: 80)
            q[42] = 8 // clé par numéro
            withUnsafeBytes(of: UInt32(i).littleEndian) { for (j, b) in $0.enumerated() { q[44 + j] = b } }
            return appel(q).map { String(decoding: $0[0..<4].reversed(), as: UTF8.self) }
        }
    }
}
