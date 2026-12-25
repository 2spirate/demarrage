import AppKit

enum Genre: Int, CaseIterable {
    case application, serviceUtilisateur, serviceSysteme, reste

    var titre: String {
        switch self {
        case .application: "Applications"
        case .serviceUtilisateur: "Services de ta session"
        case .serviceSysteme: "Services du système (mot de passe demandé)"
        case .reste: "Restes sans effet"
        }
    }
}

struct Element: Identifiable {
    /// Comment l'élément s'active : la liste « Ouvrir avec la session » ou launchd.
    enum Mecanisme { case ouverture(chemin: String, masque: Bool), launchd(domaine: String, label: String), aucun }

    let id: String
    let genre: Genre
    let nom: String
    let detail: String
    let quand: String
    let alerte: String?
    let fichier: String      // ce que montre « Afficher dans le Finder »
    let icone: String?       // chemin d'une app dont on prend l'icône
    let mecanisme: Mecanisme
    var actif: Bool
    var enCours: Bool
    var pid: Int32? = nil    // processus principal, pour un service

    var seLanceSeul: Bool { quand.hasPrefix("Au dém") || quand.hasPrefix("À l'ouv") }
}

struct Erreur: LocalizedError {
    let errorDescription: String?
    init(_ texte: String) { errorDescription = texte }
}

@discardableResult
func lancer(_ programme: String, _ arguments: [String]) -> (code: Int32, sortie: String) {
    let p = Process(), tube = Pipe()
    p.executableURL = URL(fileURLWithPath: programme)
    p.arguments = arguments
    p.standardOutput = tube
    p.standardError = tube
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, error.localizedDescription) }
    let donnees = tube.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: donnees, as: UTF8.self))
}

// MARK: - Services launchd

enum Launchd {
    static let session = "gui/\(getuid())"
    static let systeme = "system"

    /// Réglages explicites : label -> désactivé ?
    static func reglages(_ domaine: String) throws -> [String: Bool] {
        let r = lancer("/bin/launchctl", ["print-disabled", domaine])
        guard r.code == 0 else { throw Erreur("Lecture des services impossible : \(r.sortie)") }
        var resultat: [String: Bool] = [:]
        for ligne in r.sortie.split(separator: "\n") {
            let m = ligne.components(separatedBy: "\" => ")
            guard m.count == 2, let debut = m[0].firstIndex(of: "\"") else { continue }
            resultat[String(m[0][m[0].index(after: debut)...])] = m[1].hasPrefix("disabled") || m[1].hasPrefix("true")
        }
        return resultat
    }

    static func etat(_ domaine: String, _ label: String) -> (charge: Bool, enCours: Bool, pid: Int32?) {
        let r = lancer("/bin/launchctl", ["print", "\(domaine)/\(label)"])
        let pid = r.sortie.split(separator: "\n").first { $0.hasPrefix("\tpid = ") }.flatMap { Int32($0.dropFirst(7)) }
        return (r.code == 0, r.code == 0 && r.sortie.contains("\n\tstate = running"), r.code == 0 ? pid : nil)
    }

    static func lister() throws -> [Element] {
        let desactives = [session: try reglages(session), systeme: try reglages(systeme)]
        var elements: [Element] = []
        var vus = Set<String>()

        func ajouter(_ e: Element) { if vus.insert(e.id).inserted { elements.append(e) } }

        for (dossier, domaine) in [(NSHomeDirectory() + "/Library/LaunchAgents", session),
                                   ("/Library/LaunchAgents", session),
                                   ("/Library/LaunchDaemons", systeme)] {
            for nom in contenu(dossier) where nom.hasSuffix(".plist") {
                ajouter(depuisPlist("\(dossier)/\(nom)", domaine, app: nil, desactives[domaine]!))
            }
        }

        // Services et assistants livrés à l'intérieur des apps. Ils ne comptent
        // que si l'app les a enregistrés : chargés, ou explicitement désactivés.
        for app in applications() {
            let base = app + "/Contents/Library"
            for (dossier, domaine) in [("LaunchAgents", session), ("LaunchDaemons", systeme)] {
                for nom in contenu("\(base)/\(dossier)") where nom.hasSuffix(".plist") {
                    let e = depuisPlist("\(base)/\(dossier)/\(nom)", domaine, app: app, desactives[domaine]!)
                    guard case .launchd(_, let label) = e.mecanisme else { continue }
                    if !e.actif || etat(domaine, label).charge { ajouter(e) }
                }
            }
            for nom in contenu("\(base)/LoginItems") where nom.hasSuffix(".app") {
                let chemin = "\(base)/LoginItems/\(nom)"
                guard let label = Bundle(path: chemin)?.bundleIdentifier else { continue }
                let actif = !(desactives[session]![label] ?? false)
                let e = etat(session, label)
                guard !actif || e.charge else { continue }
                ajouter(Element(id: "\(session)/\(label)", genre: .application, nom: nomApp(app), detail: label,
                                quand: "À l'ouverture de session", alerte: nil, fichier: chemin, icone: app,
                                mecanisme: .launchd(domaine: session, label: label), actif: actif, enCours: e.enCours))
            }
        }
        return elements
    }

    static func depuisPlist(_ chemin: String, _ domaine: String, app: String?, _ desactives: [String: Bool]) -> Element {
        let plist = NSDictionary(contentsOfFile: chemin) as? [String: Any] ?? [:]
        let fichier = (chemin as NSString).lastPathComponent
        guard let label = plist["Label"] as? String else {
            let lien = (try? FileManager.default.destinationOfSymbolicLink(atPath: chemin)) != nil
            let casse = lien && !FileManager.default.fileExists(atPath: chemin)
            return Element(id: chemin, genre: .reste, nom: (fichier as NSString).deletingPathExtension, detail: chemin,
                           quand: casse ? "L'app d'origine n'est plus là" : "Fichier vide ou illisible",
                           alerte: nil, fichier: chemin, icone: nil, mecanisme: .aucun, actif: false, enCours: false)
        }

        var programme = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first
        if let relatif = plist["BundleProgram"] as? String, let app { programme = app + "/" + relatif }
        let proprietaire = app ?? programme.flatMap(appEnglobante)
        let absent = programme.map { $0.hasPrefix("/") && !FileManager.default.fileExists(atPath: $0) } ?? false

        let quand: String
        if plist["RunAtLoad"] as? Bool == true || (plist["KeepAlive"].map { ($0 as? Bool) ?? true } ?? false) {
            quand = domaine == systeme ? "Au démarrage du Mac" : "À l'ouverture de session"
        } else if plist["StartInterval"] != nil || plist["StartCalendarInterval"] != nil {
            quand = "Régulièrement"
        } else {
            quand = "À la demande"
        }

        let etatActuel = etat(domaine, label)
        let desactive = desactives[label] ?? (plist["Disabled"] as? Bool ?? false)
        return Element(id: "\(domaine)/\(label)", genre: domaine == systeme ? .serviceSysteme : .serviceUtilisateur,
                       nom: proprietaire.map(nomApp) ?? label, detail: label, quand: quand,
                       alerte: absent ? "Programme introuvable" : nil, fichier: chemin, icone: proprietaire,
                       mecanisme: .launchd(domaine: domaine, label: label), actif: !desactive,
                       enCours: etatActuel.enCours, pid: etatActuel.pid)
    }

    @MainActor
    static func regler(_ domaine: String, _ label: String, actif: Bool) throws {
        // Le label finit dans une commande lancée en administrateur : rien d'exotique.
        guard label.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
            throw Erreur("Nom de service inattendu, je n'y touche pas : \(label)")
        }
        let verbe = actif ? "enable" : "disable"
        if domaine == systeme {
            try Script.executer("do shell script \"/bin/launchctl \(verbe) system/\(label)\" with prompt \"Démarrage veut modifier un service du système.\" with administrator privileges")
        } else {
            let r = lancer("/bin/launchctl", [verbe, "\(domaine)/\(label)"])
            guard r.code == 0 else { throw Erreur(r.sortie) }
        }
    }

    // Aides

    static func contenu(_ dossier: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dossier)) ?? []).sorted()
    }

    static func applications() -> [String] {
        ["/Applications", NSHomeDirectory() + "/Applications"].flatMap { racine in
            contenu(racine).flatMap { nom -> [String] in
                let chemin = "\(racine)/\(nom)"
                if nom.hasSuffix(".app") { return [chemin] }
                return contenu(chemin).filter { $0.hasSuffix(".app") }.map { "\(chemin)/\($0)" }
            }
        }
    }

    static func appEnglobante(_ chemin: String) -> String? {
        guard let r = chemin.range(of: ".app/") else { return nil }
        return String(chemin[..<r.lowerBound]) + ".app"
    }

    static func nomApp(_ chemin: String) -> String {
        ((chemin as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}

// MARK: - Apps ouvertes avec la session

@MainActor
enum Script {
    struct Annule: Error {}

    @discardableResult
    static func executer(_ source: String) throws -> String {
        var erreur: NSDictionary?
        let resultat = NSAppleScript(source: source)?.executeAndReturnError(&erreur)
        if let erreur {
            let code = erreur[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -128 { throw Annule() }
            if code == -1743 {
                throw Erreur("Autorise Démarrage à contrôler « System Events » dans Réglages Système > Confidentialité et sécurité > Automatisation, puis actualise.")
            }
            throw Erreur(erreur[NSAppleScript.errorMessage] as? String ?? "Erreur AppleScript \(code)")
        }
        return resultat?.stringValue ?? ""
    }

    static func chaine(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

@MainActor
enum Ouverture {
    /// Apps retirées de la liste par Démarrage, gardées pour pouvoir les remettre : chemin -> masquée.
    static var retirees: [String: Bool] {
        get { UserDefaults.standard.dictionary(forKey: "retirees") as? [String: Bool] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "retirees") }
    }

    static func presentes() throws -> [(chemin: String, masque: Bool)] {
        let texte = try Script.executer("""
        set resultat to ""
        tell application "System Events"
            repeat with i in (get every login item)
                try
                    set resultat to resultat & (path of i) & tab & (hidden of i) & linefeed
                end try
            end repeat
        end tell
        return resultat
        """)
        return texte.split(whereSeparator: \.isNewline).compactMap {
            let c = $0.components(separatedBy: "\t")
            return c.count == 2 && c[0].hasPrefix("/") ? (c[0], c[1] == "true") : nil
        }
    }

    static func lister() throws -> [Element] {
        let actives = try presentes()
        let chemins = Set(actives.map(\.chemin))
        // Remise entre-temps depuis les Réglages : ce n'est plus une app retirée.
        let inactives = retirees.filter { !chemins.contains($0.key) }
        if inactives.count != retirees.count { retirees = inactives }
        let ouvertes = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
        return (actives.map { ($0.chemin, $0.masque, true) } + inactives.map { ($0.key, $0.value, false) }).map { chemin, masque, actif in
            Element(id: "ouverture:" + chemin, genre: .application, nom: Launchd.nomApp(chemin), detail: chemin,
                    quand: "À l'ouverture de session",
                    alerte: FileManager.default.fileExists(atPath: chemin) ? nil : "App introuvable",
                    fichier: chemin, icone: chemin, mecanisme: .ouverture(chemin: chemin, masque: masque),
                    actif: actif, enCours: ouvertes.contains(chemin))
        }
    }

    static func regler(_ chemin: String, masque: Bool, actif: Bool) throws {
        let c = Script.chaine(chemin)
        if actif {
            if try !presentes().contains(where: { $0.chemin == chemin }) {
                try Script.executer("tell application \"System Events\" to make new login item at end with properties {path:\(c), hidden:\(masque)}")
            }
            retirees[chemin] = nil
        } else {
            retirees[chemin] = masque   // noté avant le retrait, pour ne jamais perdre l'app
            try Script.executer("tell application \"System Events\" to delete (every login item whose path is \(c))")
        }
    }
}
