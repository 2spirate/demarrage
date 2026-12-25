import Foundation

/// Ce que consomme un élément, tous ses processus réunis.
struct Mesure: Codable {
    var octets: Double
    var cpu: Double       // % d'un cœur, en moyenne depuis le lancement
    var processus: Int
    var date: Date
}

enum Niveau: String {
    case faible = "Faible", moyen = "Moyen", eleve = "Élevé"

    /// Repères choisis pour cette app : macOS ne fournit pas de note d'impact.
    init(_ m: Mesure) {
        if m.octets >= 400e6 || m.cpu >= 10 { self = .eleve }
        else if m.octets >= 100e6 || m.cpu >= 2 { self = .moyen }
        else { self = .faible }
    }
}

enum Impact {
    struct Processus { let pid, parent: Int32; let octets, cpu: Double; let chemin: String }

    static func processus() -> [Processus] {
        lancer("/bin/ps", ["-axo", "pid=,ppid=,rss=,time=,etime=,comm="]).sortie.split(separator: "\n").compactMap { ligne in
            let c = ligne.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
            guard c.count == 6, let pid = Int32(c[0]), let parent = Int32(c[1]), let rss = Double(c[2]) else { return nil }
            // L'empreinte est le chiffre du Moniteur d'activité. macOS la refuse pour les
            // processus des autres utilisateurs : on prend alors la mémoire résidente.
            return Processus(pid: pid, parent: parent, octets: empreinte(pid) ?? rss * 1024,
                             cpu: 100 * secondes(c[3]) / max(secondes(c[4]), 1),
                             chemin: c[5].trimmingCharacters(in: .whitespaces))
        }
    }

    static func empreinte(_ pid: Int32) -> Double? {
        var info = rusage_info_v4()
        let code = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return code == 0 ? Double(info.ri_phys_footprint) : nil
    }

    /// Durées de ps : [[jj-]hh:]mm:ss[.cc]
    static func secondes(_ s: Substring) -> Double {
        let jours = s.split(separator: "-")
        let base = jours.count == 2 ? (Double(jours[0]) ?? 0) * 86400 : 0
        return base + jours.last!.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
    }

    static func mesurer(_ elements: [Element]) -> [String: Mesure] {
        let tous = processus()
        var resultat: [String: Mesure] = [:]
        for e in elements {
            var pids = Set<Int32>()
            if e.genre == .application, let app = e.icone {
                pids = Set(tous.filter { $0.chemin.hasPrefix(app + "/") }.map(\.pid))
            } else if let pid = e.pid, tous.contains(where: { $0.pid == pid }) {
                pids = [pid]
            }
            guard !pids.isEmpty else { continue }
            var avant = 0
            while pids.count != avant {     // avec les processus lancés par ceux-là
                avant = pids.count
                for p in tous where pids.contains(p.parent) { pids.insert(p.pid) }
            }
            let siens = tous.filter { pids.contains($0.pid) }
            resultat[e.id] = Mesure(octets: siens.reduce(0) { $0 + $1.octets }, cpu: siens.reduce(0) { $0 + $1.cpu },
                                    processus: siens.count, date: Date())
        }
        return resultat
    }

    // Dernière mesure connue, pour les éléments qui ne tournent pas en ce moment.
    static func charger() -> [String: Mesure] {
        UserDefaults.standard.data(forKey: "mesures").flatMap { try? JSONDecoder().decode([String: Mesure].self, from: $0) } ?? [:]
    }
    static func garder(_ m: [String: Mesure]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(m), forKey: "mesures")
    }

    static func memoire(_ octets: Double) -> String {
        octets >= 1e9 ? String(format: "%.1f Go", octets / 1e9).replacingOccurrences(of: ".", with: ",")
                      : "\(Int((octets / 1e6).rounded())) Mo"
    }
    static func pourcent(_ v: Double) -> String {
        v < 0.1 ? "moins de 0,1 %" : String(format: "%.1f %%", v).replacingOccurrences(of: ".", with: ",")
    }
}
