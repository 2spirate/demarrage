import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class Magasin: ObservableObject {
    @Published var elements: [Element] = []
    @Published var charge = false
    @Published var erreur: String?
    @Published var mesures = Impact.charger()   // y compris celles de la dernière fois
    @Published var enDirect: Set<String> = []
    @Published var temperature: Double?
    @Published var temperatureLue = false

    /// Mémoire totale des éléments activés qui tournent, sans compter deux fois une même app.
    var total: Double {
        var vus = Set<String>()
        return elements.filter { $0.actif && enDirect.contains($0.id) && vus.insert($0.genre == .application ? $0.icone ?? $0.id : $0.id).inserted }
            .reduce(0) { $0 + (mesures[$1.id]?.octets ?? 0) }
    }

    func mesurer() async {
        let liste = elements
        temperature = await Task.detached { Temperature.shared.processeur() }.value
        temperatureLue = true
        let m = await Task.detached { Impact.mesurer(liste) }.value
        mesures.merge(m) { $1 }
        enDirect = Set(m.keys)
        if !m.isEmpty { Impact.garder(mesures) }
    }

    func actualiser() async {
        do {
            let services = try await Task.detached { try Launchd.lister() }.value
            // Les services s'affichent d'abord : la suite peut attendre une autorisation.
            var apps = elements.filter { if case .ouverture = $0.mecanisme { true } else { false } }
            publier(apps + services)
            await Task.yield()
            do { apps = try Ouverture.lister() } catch { signaler(error) }
            publier(apps + services)
        } catch { signaler(error) }
        charge = true
        await mesurer()
    }

    private func publier(_ e: [Element]) {
        elements = e.sorted { ($0.nom.lowercased(), $0.detail) < ($1.nom.lowercased(), $1.detail) }
    }

    func signaler(_ e: Error) {
        if !(e is Script.Annule) { erreur = e.localizedDescription }
    }

    func regler(_ e: Element, _ actif: Bool) {
        var reussi = false
        do {
            switch e.mecanisme {
            case .ouverture(let chemin, let masque): try Ouverture.regler(chemin, masque: masque, actif: actif)
            case .launchd(let domaine, let label): try Launchd.regler(domaine, label, actif: actif)
            case .aucun: return
            }
            reussi = true
        } catch { signaler(error) }
        Task { [reussi] in
            // On relit l'état réel plutôt que de supposer que ça a marché.
            await actualiser()
            if reussi, erreur == nil, let apres = elements.first(where: { $0.id == e.id }), apres.actif != actif {
                erreur = "macOS n'a pas gardé le changement pour \(e.nom)."
            }
        }
    }

    func ajouter() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.allowsMultipleSelection = true
        p.prompt = "Lancer au démarrage"
        guard p.runModal() == .OK else { return }
        for url in p.urls {
            do { try Ouverture.regler(url.path, masque: false, actif: true) } catch { signaler(error) }
        }
        Task { await actualiser() }
    }
}

struct Ligne: View {
    let e: Element
    @ObservedObject var magasin: Magasin

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let i = e.icone, FileManager.default.fileExists(atPath: i) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: i)).resizable()
                } else {
                    Image(systemName: e.genre == .reste ? "questionmark.folder" : "gearshape")
                        .font(.title2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(e.nom).lineLimit(1)
                    if e.enCours {
                        Circle().fill(.green).frame(width: 7, height: 7)
                            .help("En cours d'exécution").accessibilityLabel("En cours d'exécution")
                    }
                    if let a = e.alerte { Text(a).font(.caption).foregroundStyle(.orange) }
                }
                Text(e.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .help(e.detail)
            Spacer()
            if e.genre != .reste { BoutonImpact(e: e, mesure: magasin.mesures[e.id], enDirect: magasin.enDirect.contains(e.id)) }
            Text(e.quand).font(.caption).foregroundStyle(.secondary).frame(width: 130, alignment: .trailing)
            if case .aucun = e.mecanisme {
                Button("Afficher") { afficher() }.controlSize(.small)
            } else {
                Toggle("Lancer \(e.nom)", isOn: Binding(get: { e.actif }, set: { magasin.regler(e, $0) }))
                    .labelsHidden().toggleStyle(.switch)
            }
        }
        .padding(.vertical, 3)
        .contextMenu { Button("Afficher dans le Finder") { afficher() } }
    }

    func afficher() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: e.fichier)])
    }
}

struct BoutonImpact: View {
    let e: Element
    let mesure: Mesure?
    let enDirect: Bool
    @State private var ouvert = false

    var couleur: Color {
        switch mesure.map(Niveau.init) {
        case .faible: .green
        case .moyen: .orange
        case .eleve: .red
        case nil: .secondary
        }
    }

    var body: some View {
        Button { ouvert = true } label: {
            VStack(alignment: .trailing, spacing: 1) {
                Text(mesure.map { "Impact " + Niveau($0).rawValue.lowercased() } ?? (e.alerte == nil ? "Impact inconnu" : "Aucun impact")).foregroundStyle(couleur)
                if let mesure { Text(Impact.memoire(mesure.octets)).foregroundStyle(.secondary) }
            }
            .font(.caption).monospacedDigit().frame(width: 90, alignment: .trailing).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Voir le détail de l'impact")
        .popover(isPresented: $ouvert, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text(e.nom).font(.headline)
                bloc("Au démarrage (estimation)", demarrage)
                bloc("Mémoire", memoire)
                bloc("Ensuite, pendant l'utilisation", ensuite)
            }
            .padding(16).frame(width: 340, alignment: .leading)
        }
    }

    func bloc(_ titre: String, _ texte: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(titre).font(.caption).foregroundStyle(.secondary)
            Text(texte).fixedSize(horizontal: false, vertical: true)
        }
    }

    var demarrage: String {
        if e.alerte != nil { return "Aucun : le programme n'existe plus." }
        if !e.seLanceSeul { return "Presque aucun : il ne se lance pas à ce moment-là, mais plus tard, quand il y en a besoin." }
        guard let mesure else { return "Inconnu tant qu'il n'a pas tourné. " + (e.actif ? "" : "Désactivé, il ne ralentit rien.") }
        let poids = switch Niveau(mesure) {
        case .faible: "Léger : tu ne devrais pas le remarquer."
        case .moyen: "Modéré : il se charge en même temps que le reste."
        case .eleve: "Lourd : il peut ralentir les premiers instants de la session."
        }
        return e.actif ? poids : "Aucun, car désactivé. S'il était activé : " + poids.prefix(1).lowercased() + poids.dropFirst()
    }

    var memoire: String {
        if e.alerte != nil { return "Aucune." }
        guard let mesure else { return "Pas encore mesurée. Lance-le une fois avec Démarrage ouvert." }
        let n = mesure.processus
        return "Environ \(Impact.memoire(mesure.octets)), avec \(n) processus"
            + (enDirect ? ", en ce moment." : ", mesuré le \(mesure.date.formatted(date: .numeric, time: .shortened)).")
    }

    var ensuite: String {
        guard let mesure else { return "Il ne tourne pas : il n'utilise rien en ce moment." }
        let cpu = "\(Impact.pourcent(mesure.cpu)) d'un cœur du processeur, en moyenne depuis son lancement."
        return enDirect ? cpu : "Il ne tourne pas : il n'utilise rien en ce moment. La dernière fois : " + cpu
    }
}

struct Contenu: View {
    @StateObject private var magasin = Magasin()
    @State private var recherche = ""
    @State private var filtre = 0

    var visibles: [Element] {
        magasin.elements.filter {
            (filtre == 0 || $0.genre != .reste && $0.actif == (filtre == 1))
                && (recherche.isEmpty || "\($0.nom) \($0.detail)".localizedCaseInsensitiveContains(recherche))
        }
    }

    var body: some View {
        List {
            ForEach(Genre.allCases, id: \.self) { genre in
                let lignes = visibles.filter { $0.genre == genre }
                if !lignes.isEmpty {
                    Section(genre.titre) { ForEach(lignes) { Ligne(e: $0, magasin: magasin) } }
                }
            }
        }
        .overlay {
            if !magasin.charge && magasin.elements.isEmpty { ProgressView() }
            else if visibles.isEmpty { Text("Aucun élément").foregroundStyle(.secondary) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Text("Effet au prochain démarrage.").fixedSize()
                if magasin.total > 0 {
                    Text("Éléments activés : \(Impact.memoire(magasin.total)) de mémoire").monospacedDigit()
                }
                Spacer()
                if magasin.temperatureLue {
                    Label(magasin.temperature.map { "Processeur : \(Int($0.rounded())) °C" } ?? "Température indisponible",
                          systemImage: "thermometer.medium")
                        .monospacedDigit().fixedSize()
                        .help("Température moyenne du processeur, relue toutes les 5 secondes environ")
                }
                Button("Ouvrir les Réglages Système") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                }
                .help("Un élément bloqué dans les Réglages y reste bloqué, même s'il est activé ici.")
            }
            .font(.callout).foregroundStyle(.secondary).padding(10).background(.bar)
        }
        .searchable(text: $recherche, prompt: "Rechercher")
        .toolbar {
            Picker("Filtre", selection: $filtre) {
                Text("Tous").tag(0); Text("Activés").tag(1); Text("Désactivés").tag(2)
            }.pickerStyle(.segmented)
            Button { magasin.ajouter() } label: { Label("Ajouter une app", systemImage: "plus") }
                .help("Ajouter une app au démarrage")
            Button { Task { await magasin.actualiser() } } label: { Label("Actualiser", systemImage: "arrow.clockwise") }
                .help("Actualiser").keyboardShortcut("r")
        }
        .alert("Problème", isPresented: Binding(get: { magasin.erreur != nil }, set: { if !$0 { magasin.erreur = nil } })) {
            Button("OK") {}
        } message: { Text(magasin.erreur ?? "") }
        .task {
            await magasin.actualiser()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await magasin.mesurer()
            }
        }
        .frame(minWidth: 760, minHeight: 420)
    }
}

struct Demarrage: App {
    var body: some Scene {
        Window("Démarrage", id: "principal") { Contenu() }.defaultSize(width: 860, height: 640)
    }
}

// Mode texte : --temperature, --liste, ou --regler <identifiant affiché par --liste> on|off
@MainActor func modeTexte(_ args: [String]) -> Never {
    if args.contains("--temperature") {
        print(Temperature.shared.processeur().map { "\(Int($0.rounded())) °C" } ?? "Température indisponible")
        exit(0)
    }
    do {
        let tous = try Launchd.lister() + Ouverture.lister()
        if let i = args.firstIndex(of: "--regler") {
            guard args.count > i + 2, ["on", "off"].contains(args[i + 2]),
                  let e = tous.first(where: { $0.id == args[i + 1] }) else { throw Erreur("Élément ou valeur inconnus.") }
            let actif = args[i + 2] == "on"
            switch e.mecanisme {
            case .ouverture(let c, let m): try Ouverture.regler(c, masque: m, actif: actif)
            case .launchd(let d, let l): try Launchd.regler(d, l, actif: actif)
            case .aucun: throw Erreur("Cet élément n'a pas d'interrupteur.")
            }
        } else {
            let mesures = Impact.mesurer(tous)
            for e in tous {
                let m = mesures[e.id].map { "\(Impact.memoire($0.octets)), \(Impact.pourcent($0.cpu)), \($0.processus) processus" } ?? "-"
                print([e.actif ? "on " : "off", e.enCours ? "*" : " ", e.id, e.nom, e.quand, m, e.alerte ?? ""].joined(separator: " | "))
            }
        }
        exit(0)
    } catch {
        print("Erreur : \(error.localizedDescription)")
        exit(1)
    }
}

if CommandLine.arguments.contains(where: { ["--temperature", "--liste", "--regler"].contains($0) }) {
    MainActor.assumeIsolated { modeTexte(CommandLine.arguments) }
}
Demarrage.main()
